import Foundation
import UIKit
import Combine

@MainActor
final class UploadQueue: ObservableObject {
    @Published private(set) var items: [UploadItem] = []
    @Published var isPaused: Bool = false {
        didSet {
            if isPaused {
                pauseInFlightUploads()
            } else {
                scheduleIfNeeded(allowWhenAutoUploadOff: true)
            }
        }
    }
    @Published private(set) var currentSpeedMBps: Double = 0.0
    @Published private(set) var isSyncingWithDrive: Bool = false

    private let fileStore: FileStore
    private let settings: AppSettings
    private let auth: GoogleAuth
    private let driveClient: DriveClient

    private var activeTasks: [UUID: Task<Void, Never>] = [:]
    private var retryTimers: [UUID: Task<Void, Never>] = [:]
    private var speedTickerTask: Task<Void, Never>?
    private var bytesAccumulatedThisSecond: Int64 = 0
    private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid
    private var sessionFolderStamp: String
    private var manualOverrideActive: Bool = false
    nonisolated(unsafe) private var foregroundObserver: NSObjectProtocol?

    init(
        fileStore: FileStore = .shared,
        settings: AppSettings,
        auth: GoogleAuth,
        driveClient: DriveClient,
        sessionStartDate: Date = Date()
    ) {
        self.fileStore = fileStore
        self.settings = settings
        self.auth = auth
        self.driveClient = driveClient
        self.sessionFolderStamp = FileStore.sessionFolderName(for: sessionStartDate)

        loadPersistedQueue()
        startSpeedTicker()

        foregroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.scheduleIfNeeded()
                _ = await self.syncDeletedFilesWithDrive()
            }
        }
    }

    deinit {
        if let foregroundObserver {
            NotificationCenter.default.removeObserver(foregroundObserver)
        }
    }

    // MARK: - Computed Metrics
    var totalCount: Int { items.count }

    var completedCount: Int {
        items.reduce(0) { $0 + ($1.status == .completed ? 1 : 0) }
    }

    var waitingCount: Int {
        items.reduce(0) { $0 + ($1.status == .waiting ? 1 : 0) }
    }

    var uploadingCount: Int {
        items.reduce(0) { $0 + ($1.status == .uploading ? 1 : 0) }
    }

    var queuedCount: Int {
        waitingCount + uploadingCount
    }

    var failedCount: Int {
        items.reduce(0) { $0 + ($1.status == .failed ? 1 : 0) }
    }

    var activeUploadingItems: [UploadItem] {
        items.filter { $0.status == .uploading }
            .sorted { $0.createdAt < $1.createdAt }
    }

    var waitingItems: [UploadItem] {
        items.filter { $0.status == .waiting }
            .sorted { $0.createdAt < $1.createdAt }
    }

    var failedItems: [UploadItem] {
        items.filter { $0.status == .failed }
    }

    var latestItem: UploadItem? {
        items.first
    }

    var primaryFailureReason: String? {
        items.first(where: { $0.status == .failed && ($0.errorMessage?.isEmpty == false) })?.errorMessage
    }

    func updateSessionStartDate(_ date: Date = Date()) {
        sessionFolderStamp = FileStore.sessionFolderName(for: date)
    }

    // MARK: - Enqueue Incoming File
    @discardableResult
    func enqueueFile(
        at fileURL: URL,
        source: CaptureSource,
        captureDate: Date = Date()
    ) -> UploadItem {
        let relPath = fileStore.relativePathInDocuments(for: fileURL)
        let size = fileStore.fileSize(at: fileURL)
        let item = UploadItem(
            fileName: fileURL.lastPathComponent,
            relativePath: relPath,
            createdAt: captureDate,
            captureSource: source,
            byteSize: size,
            sessionFolderLabel: sessionFolderStamp
        )

        items.insert(item, at: 0)
        persistQueue()

        // Pra-jana lakaran di latar supaya grid memaparkan pratonton serta-merta
        Task {
            _ = await ThumbnailStore.shared.thumbnail(for: item)
        }

        scheduleIfNeeded()
        return item
    }

    // MARK: - Manual Controls
    func togglePause() {
        isPaused.toggle()
    }

    func retryItem(_ id: UUID) {
        retryTimers[id]?.cancel()
        retryTimers[id] = nil

        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].status = .waiting
        items[idx].errorMessage = nil
        items[idx].retryCount = 0
        items[idx].nextRetryAt = nil
        if isPaused {
            isPaused = false
        }
        persistQueue()
        scheduleIfNeeded(allowWhenAutoUploadOff: true)
    }

    func retryAllFailed() {
        var changed = false
        for idx in items.indices where items[idx].status == .failed {
            let id = items[idx].id
            retryTimers[id]?.cancel()
            retryTimers[id] = nil
            items[idx].status = .waiting
            items[idx].errorMessage = nil
            items[idx].retryCount = 0
            items[idx].nextRetryAt = nil
            changed = true
        }
        if isPaused {
            isPaused = false
        }
        if changed {
            persistQueue()
        }
        scheduleIfNeeded(allowWhenAutoUploadOff: true)
    }

    /// Buang satu item daripada senarai AutoJer (dan padam fail setempat jika diminta).
    func removeItem(_ id: UUID, deleteLocalFile: Bool = false) {
        activeTasks[id]?.cancel()
        activeTasks[id] = nil
        retryTimers[id]?.cancel()
        retryTimers[id] = nil

        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        let removed = items.remove(at: idx)
        if deleteLocalFile && !removed.localCopyDeleted {
            fileStore.deleteLocalFileIfPresent(relativePath: removed.relativePath)
        }
        persistQueue()
        scheduleIfNeeded()
        checkQueueIdleState()
    }

    /// Buang semua item yang sudah selesai dimuat naik daripada senarai sesi.
    func clearCompletedItems(deleteLocalFiles: Bool = false) {
        if deleteLocalFiles {
            for item in items where item.status == .completed && !item.localCopyDeleted {
                fileStore.deleteLocalFileIfPresent(relativePath: item.relativePath)
            }
        }
        items.removeAll { $0.status == .completed }
        persistQueue()
    }

    /// Kosongkan keseluruhan senarai sesi dalam AutoJer.
    func clearAllItems(deleteLocalFiles: Bool = false) {
        for task in activeTasks.values {
            task.cancel()
        }
        activeTasks.removeAll()
        for timer in retryTimers.values {
            timer.cancel()
        }
        retryTimers.removeAll()

        if deleteLocalFiles {
            for item in items where !item.localCopyDeleted {
                fileStore.deleteLocalFileIfPresent(relativePath: item.relativePath)
            }
        }
        items.removeAll()
        currentSpeedMBps = 0
        bytesAccumulatedThisSecond = 0
        persistQueue()
        endBackgroundTaskIfNeeded()
    }

    /// Semak semua item berstatus 'completed' di Google Drive; buang daripada senarai jika telah dipadam di Drive.
    @discardableResult
    func syncDeletedFilesWithDrive() async -> Int {
        guard auth.isSignedIn, !isSyncingWithDrive else { return 0 }
        let candidates = items.compactMap { item -> (UUID, String)? in
            guard item.status == .completed, let driveID = item.driveFileID, !driveID.isEmpty else {
                return nil
            }
            return (item.id, driveID)
        }
        guard !candidates.isEmpty else { return 0 }

        isSyncingWithDrive = true
        defer { isSyncingWithDrive = false }

        let allowCellular = settings.useCellularData
        var removedIDs = Set<UUID>()

        for (itemID, driveID) in candidates {
            let isGone = await driveClient.isDriveFileMissingOrTrashed(
                fileID: driveID,
                allowCellular: allowCellular
            )
            if isGone {
                removedIDs.insert(itemID)
            }
        }

        guard !removedIDs.isEmpty else { return 0 }
        items.removeAll { removedIDs.contains($0.id) }
        persistQueue()
        return removedIDs.count
    }

    func handleNetworkOrSettingsChanged() {
        scheduleIfNeeded()
    }

    func handleAuthStateChanged() {
        if auth.isSignedIn {
            // Cuba semula item yang sebelum ini gagal kerana sesi tamat / belum log masuk
            for idx in items.indices where items[idx].status == .failed {
                let id = items[idx].id
                retryTimers[id]?.cancel()
                retryTimers[id] = nil
                items[idx].status = .waiting
                items[idx].errorMessage = nil
                items[idx].retryCount = 0
                items[idx].nextRetryAt = nil
            }
            persistQueue()
            scheduleIfNeeded()
        } else {
            pauseInFlightUploads()
        }
    }

    // MARK: - Scheduler (Max 3 Concurrent, Oldest First)
    func scheduleIfNeeded(allowWhenAutoUploadOff: Bool = false) {
        if allowWhenAutoUploadOff {
            manualOverrideActive = true
        }

        guard !isPaused else { return }
        guard auth.isSignedIn else { return }
        guard settings.autoUpload || manualOverrideActive else { return }

        let availableSlots = Config.maxConcurrentUploads - activeTasks.count
        guard availableSlots > 0 else { return }

        // Pilih fail paling lama dahulu (oldest createdAt first)
        let candidates = items
            .filter { $0.status == .waiting && activeTasks[$0.id] == nil }
            .sorted { $0.createdAt < $1.createdAt }
            .prefix(availableSlots)

        guard !candidates.isEmpty else {
            if activeTasks.isEmpty {
                manualOverrideActive = false
                endBackgroundTaskIfNeeded()
            }
            return
        }

        beginBackgroundTaskIfNeeded()

        for candidate in candidates {
            startUploadTask(for: candidate.id)
        }
    }

    private func startUploadTask(for itemID: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == itemID }) else { return }
        items[idx].status = .uploading
        items[idx].errorMessage = nil
        items[idx].nextRetryAt = nil
        let snapshotItem = items[idx]
        let settingsSnap = settings.uploadSnapshot
        persistQueue()

        let folderComponents = Self.targetFolderComponents(for: snapshotItem, settings: settingsSnap)
        let localURL = fileStore.resolveFileURL(relativePath: snapshotItem.relativePath)

        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let driveID = try await self.driveClient.uploadFileResumable(
                    fileURL: localURL,
                    fileName: snapshotItem.fileName,
                    mimeType: snapshotItem.mimeType,
                    expectedSize: snapshotItem.byteSize,
                    existingSessionURL: snapshotItem.resumableSessionURL,
                    folderComponents: folderComponents,
                    allowCellular: settingsSnap.useCellularData,
                    onSessionURLUpdated: { [weak self] updatedURL in
                        await MainActor.run {
                            self?.updateSessionURL(for: itemID, urlString: updatedURL)
                        }
                    },
                    onProgressBytes: { [weak self] totalUploaded in
                        Task { @MainActor [weak self] in
                            self?.updateUploadedBytes(for: itemID, uploadedBytes: totalUploaded)
                        }
                    }
                )

                await self.finishUploadSuccess(for: itemID, driveFileID: driveID)
            } catch is CancellationError {
                self.resetItemToWaitingOnCancel(itemID: itemID)
            } catch {
                self.handleUploadFailure(for: itemID, error: error)
            }
        }

        activeTasks[itemID] = task
    }

    private static func targetFolderComponents(for item: UploadItem, settings: UploadSettingsSnapshot) -> [String] {
        let root = settings.driveRootFolder.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "AutoJer"
            : settings.driveRootFolder

        switch settings.subfolderMode {
        case .byDate:
            return [root, FileStore.dayFolderName(for: item.createdAt)]
        case .bySession:
            return [root, item.sessionFolderLabel]
        case .singleFolder:
            return [root]
        }
    }

    private func updateSessionURL(for itemID: UUID, urlString: String?) {
        guard let idx = items.firstIndex(where: { $0.id == itemID }) else { return }
        items[idx].resumableSessionURL = urlString
        persistQueue()
    }

    private func updateUploadedBytes(for itemID: UUID, uploadedBytes: Int64) {
        guard let idx = items.firstIndex(where: { $0.id == itemID }) else { return }
        let clamped = min(max(0, uploadedBytes), max(items[idx].byteSize, uploadedBytes))
        let delta = clamped - items[idx].uploadedBytes
        if delta > 0 {
            bytesAccumulatedThisSecond += delta
        }
        items[idx].uploadedBytes = clamped
    }

    private func finishUploadSuccess(for itemID: UUID, driveFileID: String) async {
        activeTasks[itemID] = nil

        guard let idx = items.firstIndex(where: { $0.id == itemID }) else {
            checkQueueIdleState()
            return
        }

        items[idx].status = .completed
        items[idx].uploadedBytes = items[idx].byteSize
        items[idx].driveFileID = driveIDOrNil(driveFileID)
        items[idx].resumableSessionURL = nil
        items[idx].errorMessage = nil
        items[idx].retryCount = 0
        items[idx].nextRetryAt = nil

        let completedSnapshot = items[idx]

        // Pastikan lakaran disimpan dalam Caches sebelum fail setempat dipadam
        _ = await ThumbnailStore.shared.thumbnail(for: completedSnapshot)

        if !settings.keepLocalCopy, let latestIdx = items.firstIndex(where: { $0.id == itemID }) {
            fileStore.deleteLocalFileIfPresent(relativePath: completedSnapshot.relativePath)
            items[latestIdx].localCopyDeleted = true
        }

        persistQueue()
        scheduleIfNeeded()
        checkQueueIdleState()
    }

    private func driveIDOrNil(_ raw: String) -> String? {
        raw.isEmpty ? nil : raw
    }

    private func resetItemToWaitingOnCancel(itemID: UUID) {
        activeTasks[itemID] = nil
        if let idx = items.firstIndex(where: { $0.id == itemID }),
           items[idx].status == .uploading {
            items[idx].status = .waiting
            persistQueue()
        }
        checkQueueIdleState()
    }

    private func handleUploadFailure(for itemID: UUID, error: Error) {
        activeTasks[itemID] = nil

        guard let idx = items.firstIndex(where: { $0.id == itemID }) else {
            checkQueueIdleState()
            return
        }

        let shouldRetry: Bool
        let message: String

        if let driveErr = error as? DriveUploadError {
            shouldRetry = driveErr.shouldAutoRetry
            message = driveErr.localizedDescription
        } else if let authErr = error as? GoogleAuthError {
            shouldRetry = !authErr.isPermanentAuthFailure
            message = authErr.localizedDescription
        } else {
            shouldRetry = true
            message = error.localizedDescription
        }

        items[idx].status = .failed
        items[idx].errorMessage = message

        let attempt = items[idx].retryCount
        if shouldRetry && attempt < Config.retryIntervals.count {
            let delay = Config.retryIntervals[attempt]
            items[idx].retryCount = attempt + 1
            items[idx].nextRetryAt = Date().addingTimeInterval(delay)
            scheduleAutoRetryTimer(for: itemID, delay: delay)
        } else {
            items[idx].nextRetryAt = nil
        }

        persistQueue()
        scheduleIfNeeded()
        checkQueueIdleState()
    }

    private func scheduleAutoRetryTimer(for itemID: UUID, delay: TimeInterval) {
        retryTimers[itemID]?.cancel()
        retryTimers[itemID] = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.retryTimers[itemID] = nil
            guard let idx = self.items.firstIndex(where: { $0.id == itemID }),
                  self.items[idx].status == .failed else { return }
            self.items[idx].status = .waiting
            self.items[idx].nextRetryAt = nil
            self.persistQueue()
            self.scheduleIfNeeded()
        }
    }

    private func pauseInFlightUploads() {
        let tasks = Array(activeTasks.values)
        activeTasks.removeAll()
        for t in tasks {
            t.cancel()
        }
        for idx in items.indices where items[idx].status == .uploading {
            items[idx].status = .waiting
        }
        currentSpeedMBps = 0.0
        bytesAccumulatedThisSecond = 0
        persistQueue()
        endBackgroundTaskIfNeeded()
    }

    private func checkQueueIdleState() {
        if activeTasks.isEmpty {
            currentSpeedMBps = 0.0
            bytesAccumulatedThisSecond = 0
            if waitingCount == 0 {
                manualOverrideActive = false
            }
            endBackgroundTaskIfNeeded()
        }
    }

    // MARK: - Speed Ticker (1s interval)
    private func startSpeedTicker() {
        speedTickerTask?.cancel()
        speedTickerTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled, let self else { break }
                if self.activeTasks.isEmpty {
                    if self.currentSpeedMBps != 0 {
                        self.currentSpeedMBps = 0
                    }
                    self.bytesAccumulatedThisSecond = 0
                } else {
                    let instantMBps = Double(self.bytesAccumulatedThisSecond) / (1024.0 * 1024.0)
                    self.bytesAccumulatedThisSecond = 0
                    if self.currentSpeedMBps == 0 {
                        self.currentSpeedMBps = instantMBps
                    } else {
                        self.currentSpeedMBps = (self.currentSpeedMBps * 0.35) + (instantMBps * 0.65)
                    }
                }
            }
        }
    }

    // MARK: - iOS Background Task Protection
    private func beginBackgroundTaskIfNeeded() {
        guard backgroundTaskID == .invalid else { return }
        backgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: "AutoJerDriveUpload") { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.pauseInFlightUploads()
                self.endBackgroundTaskIfNeeded()
            }
        }
    }

    private func endBackgroundTaskIfNeeded() {
        guard backgroundTaskID != .invalid else { return }
        let id = backgroundTaskID
        backgroundTaskID = .invalid
        UIApplication.shared.endBackgroundTask(id)
    }

    // MARK: - JSON Persistence (Application Support/AutoJer/queue.json)
    private func loadPersistedQueue() {
        let url = fileStore.queueFileURL
        guard FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url) else {
            return
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard var decoded = try? decoder.decode([UploadItem].self, from: data) else {
            return
        }

        // Item yang sedang dimuat naik semasa app ditutup dikembalikan kepada "menunggu"
        var mutated = false
        for idx in decoded.indices {
            if decoded[idx].status == .uploading {
                decoded[idx].status = .waiting
                mutated = true
            }
        }

        // Susun terbaru di atas untuk paparan grid
        decoded.sort { $0.createdAt > $1.createdAt }
        self.items = decoded

        if mutated {
            persistQueue()
        }

        // Sambung semula jadual cuba semula bagi item gagal yang masih dalam tempoh auto-retry
        for item in self.items where item.status == .failed {
            if let retryAt = item.nextRetryAt {
                let remaining = max(1.0, retryAt.timeIntervalSinceNow)
                scheduleAutoRetryTimer(for: item.id, delay: remaining)
            }
        }
    }

    private func persistQueue() {
        fileStore.ensureBaseDirectoriesExist()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(items) else { return }
        try? data.write(to: fileStore.queueFileURL, options: [.atomic])
    }
}
