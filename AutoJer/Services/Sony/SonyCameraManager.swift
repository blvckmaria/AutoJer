import Foundation
import ImageCaptureCore
import CoreGraphics

enum SonyConnectionMethod: String, CaseIterable, Identifiable, Sendable {
    case usbC
    case wifi

    var id: String { rawValue }

    var label: String {
        switch self {
        case .usbC: return "USB-C"
        case .wifi: return "Wi-Fi"
        }
    }
}

enum SonyUSBMode: String, Sendable, Equatable {
    case pcRemote
    case storage

    @MainActor
    func label(in settings: AppSettings) -> String {
        switch self {
        case .pcRemote:
            return "PC Remote"
        case .storage:
            return "Mass Storage"
        }
    }
}

enum SonyConnectionState: Equatable, Sendable {
    case searching
    case connecting(name: String)
    case connected(name: String, mode: SonyUSBMode)
    case permissionRequired
    case failed(reason: String)

    @MainActor
    func chipText(in settings: AppSettings) -> String {
        switch self {
        case .searching:
            return settings.tr("Mencari kamera…", "Searching for camera…")
        case .connecting(let name):
            return settings.tr("Menyambung · \(name)", "Connecting · \(name)")
        case .connected(let name, let mode):
            return "\(settings.tr("Dikesan", "Detected")) · \(name) · \(mode.label(in: settings))"
        case .permissionRequired:
            return settings.tr("Perlu kebenaran akses USB", "USB permission required")
        case .failed(let reason):
            return reason.isEmpty ? settings.tr("Gagal menyambung", "Connection failed") : reason
        }
    }

    var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }
}

/// Jambatan delegate Objective-C tanpa pengasingan @MainActor supaya bebas amaran konkurensi dalam Xcode 16+.
private final class SonyCameraDelegateBridge: NSObject, ICDeviceBrowserDelegate, ICCameraDeviceDelegate {
    weak var owner: SonyCameraManager?

    // MARK: - ICDeviceBrowserDelegate
    func deviceBrowser(_ browser: ICDeviceBrowser, didAdd device: ICDevice, moreComing: Bool) {
        guard let camera = device as? ICCameraDevice else { return }
        Task { @MainActor [weak self] in
            self?.owner?.handleDidAddCamera(camera)
        }
    }

    func deviceBrowser(_ browser: ICDeviceBrowser, didRemove device: ICDevice, moreGoing: Bool) {
        Task { @MainActor [weak self] in
            self?.owner?.handleDidRemoveDevice(device)
        }
    }

    // MARK: - ICDeviceDelegate (Required)
    func didRemove(_ device: ICDevice) {
        Task { @MainActor [weak self] in
            self?.owner?.handleDidRemoveDevice(device)
        }
    }

    func device(_ device: ICDevice, didOpenSessionWithError error: (any Error)?) {
        let errDesc = error?.localizedDescription
        guard let camera = device as? ICCameraDevice else { return }
        Task { @MainActor [weak self] in
            self?.owner?.handleDidOpenSession(camera: camera, errorDescription: errDesc)
        }
    }

    func device(_ device: ICDevice, didCloseSessionWithError error: (any Error)?) {
        Task { @MainActor [weak self] in
            self?.owner?.handleDidCloseSession(device: device)
        }
    }

    // MARK: - ICCameraDeviceDelegate (All Required Methods)
    func cameraDevice(_ camera: ICCameraDevice, didAdd items: [ICCameraItem]) {
        Task { @MainActor [weak self] in
            self?.owner?.handleDidAddItems(items, from: camera)
        }
    }

    func cameraDevice(_ camera: ICCameraDevice, didRemove items: [ICCameraItem]) {}

    func cameraDevice(
        _ camera: ICCameraDevice,
        didReceiveThumbnail thumbnail: CGImage?,
        for item: ICCameraItem,
        error: (any Error)?
    ) {}

    func cameraDevice(
        _ camera: ICCameraDevice,
        didReceiveMetadata metadata: [AnyHashable: Any]?,
        for item: ICCameraItem,
        error: (any Error)?
    ) {}

    func cameraDevice(_ camera: ICCameraDevice, didRenameItems items: [ICCameraItem]) {}

    func cameraDeviceDidChangeCapability(_ camera: ICCameraDevice) {}

    func cameraDevice(_ camera: ICCameraDevice, didReceivePTPEvent eventData: Data) {
        Task { @MainActor [weak self] in
            self?.owner?.handleDidReceivePTPEvent(eventData, from: camera)
        }
    }

    func deviceDidBecomeReady(withCompleteContentCatalog device: ICCameraDevice) {
        Task { @MainActor [weak self] in
            self?.owner?.handleCatalogReady(camera: device)
        }
    }

    func cameraDeviceDidRemoveAccessRestriction(_ device: ICDevice) {
        guard let camera = device as? ICCameraDevice else { return }
        Task { @MainActor [weak self] in
            self?.owner?.handleAccessRestrictionRemoved(camera: camera)
        }
    }

    func cameraDeviceDidEnableAccessRestriction(_ device: ICDevice) {}
}

@MainActor
final class SonyCameraManager: ObservableObject {
    private static let importedKeysDefaultsKey = "autojer.sony.importedFileKeys"

    @Published var connectionMethod: SonyConnectionMethod = .usbC
    @Published private(set) var state: SonyConnectionState = .searching
    @Published private(set) var isImportingStorageFiles: Bool = false
    @Published private(set) var importedTodayCount: Int = 0

    private let fileStore: FileStore
    private let settings: AppSettings
    private weak var uploadQueue: UploadQueue?

    private let browser = ICDeviceBrowser()
    private let delegateBridge = SonyCameraDelegateBridge()

    private var activeCamera: ICCameraDevice?
    private var activeMode: SonyUSBMode?
    private var handshakeCompleted: Bool = false
    private var ptpTransactionID: UInt32 = 1
    private var ptpChainTail: Task<Void, Never>?
    private var storageDownloadQueue: [ICCameraFile] = []
    private var queuedStorageObjectIDs: Set<ObjectIdentifier> = []
    private var isProcessingStorageQueue: Bool = false

    private var importedKeysOrder: [String]
    private var importedKeysSet: Set<String>

    init(fileStore: FileStore = .shared, settings: AppSettings) {
        self.fileStore = fileStore
        self.settings = settings

        let saved = UserDefaults.standard.stringArray(forKey: Self.importedKeysDefaultsKey) ?? []
        self.importedKeysOrder = saved
        self.importedKeysSet = Set(saved)

        self.delegateBridge.owner = self
        self.browser.delegate = delegateBridge
    }

    func bindUploadQueue(_ queue: UploadQueue) {
        self.uploadQueue = queue
    }

    // MARK: - Lifecycle
    func startBrowsing() {
        if activeCamera == nil {
            state = .searching
        }

        // Minta kebenaran kandungan dan kawalan; teruskan browser.start() walaupun status pelik (quirk iOS 18+)
        browser.requestContentsAuthorization { [weak self] status in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if status == .denied && self.activeCamera == nil {
                    self.state = .permissionRequired
                }
            }
        }

        browser.requestControlAuthorization { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if !self.browser.isBrowsing {
                    self.browser.start()
                }
            }
        }

        if !browser.isBrowsing {
            browser.start()
        }

        // Jika kamera sudah tersenarai dalam browser.devices, sambung terus
        if activeCamera == nil,
           let existing = browser.devices?.compactMap({ $0 as? ICCameraDevice }).first {
            handleDidAddCamera(existing)
        }
    }

    func stopBrowsing() {
        ptpChainTail?.cancel()
        ptpChainTail = nil
        activeCamera?.requestCloseSession()
        activeCamera = nil
        activeMode = nil
        handshakeCompleted = false
        storageDownloadQueue.removeAll()
        queuedStorageObjectIDs.removeAll()
        if browser.isBrowsing {
            browser.stop()
        }
        state = .searching
    }

    func rescanStorageIfConnected() {
        guard let camera = activeCamera, activeMode == .storage else { return }
        scanAndEnqueueTodayFiles(from: camera)
    }

    // MARK: - Delegate Callbacks on MainActor
    fileprivate func handleDidAddCamera(_ camera: ICCameraDevice) {
        guard activeCamera == nil || activeCamera === camera else { return }
        activeCamera = camera
        activeMode = nil
        handshakeCompleted = false
        camera.delegate = delegateBridge

        let displayName = cleanCameraName(camera.name)
        state = .connecting(name: displayName)
        camera.requestOpenSession()
    }

    fileprivate func handleDidRemoveDevice(_ device: ICDevice) {
        guard activeCamera == nil || activeCamera === device else { return }
        ptpChainTail?.cancel()
        ptpChainTail = nil
        activeCamera = nil
        activeMode = nil
        handshakeCompleted = false
        storageDownloadQueue.removeAll()
        queuedStorageObjectIDs.removeAll()
        isProcessingStorageQueue = false
        isImportingStorageFiles = false
        state = .searching
    }

    fileprivate func handleDidCloseSession(device: ICDevice) {
        guard activeCamera === device else { return }
        activeMode = nil
        handshakeCompleted = false
        state = .searching
    }

    fileprivate func handleAccessRestrictionRemoved(camera: ICCameraDevice) {
        guard activeCamera === camera else { return }
        if activeMode == .storage {
            scanAndEnqueueTodayFiles(from: camera)
        }
    }

    fileprivate func handleDidOpenSession(camera: ICCameraDevice, errorDescription: String?) {
        guard activeCamera === camera else { return }
        let name = cleanCameraName(camera.name)

        if let errorDescription, !errorDescription.isEmpty {
            state = .failed(reason: errorDescription)
            return
        }

        // Cuba jabat tangan Sony PC Remote melalui rantaian PTP tersusun
        enqueueSerialPTPOperation { [weak self] in
            guard let self, self.activeCamera === camera else { return }
            let pcRemoteOK = await self.performSonyPCRemoteHandshake(on: camera)
            guard self.activeCamera === camera else { return }

            self.handshakeCompleted = true
            if pcRemoteOK {
                self.activeMode = .pcRemote
                self.state = .connected(name: name, mode: .pcRemote)
                // Periksa jika sudah ada objek tertangguh dalam penimbal 0xFFFFC001
                await self.drainPCRemotePendingObjects(from: camera)
            } else {
                self.activeMode = .storage
                self.state = .connected(name: name, mode: .storage)
                self.scanAndEnqueueTodayFiles(from: camera)
            }
        }
    }

    fileprivate func handleDidAddItems(_ items: [ICCameraItem], from camera: ICCameraDevice) {
        guard activeCamera === camera, handshakeCompleted, activeMode == .storage else { return }
        enqueueEligibleStorageItems(items)
    }

    fileprivate func handleCatalogReady(camera: ICCameraDevice) {
        guard activeCamera === camera, handshakeCompleted, activeMode == .storage else { return }
        scanAndEnqueueTodayFiles(from: camera)
    }

    fileprivate func handleDidReceivePTPEvent(_ eventData: Data, from camera: ICCameraDevice) {
        guard activeCamera === camera, activeMode == .pcRemote else { return }
        guard let eventCode = SonyPTP.parseEventCode(eventData) else { return }

        if eventCode == SonyPTP.eventSonyObjectAdded || eventCode == SonyPTP.eventStandardObjectAdded {
            enqueueSerialPTPOperation { [weak self] in
                guard let self, self.activeCamera === camera else { return }
                await self.drainPCRemotePendingObjects(from: camera)
            }
        }
    }

    // MARK: - Serialized PTP Task Chain
    private func enqueueSerialPTPOperation(_ block: @escaping @MainActor () async -> Void) {
        let previous = ptpChainTail
        let nextTask = Task { @MainActor in
            if let previous {
                _ = await previous.value
            }
            guard !Task.isCancelled else { return }
            await block()
        }
        ptpChainTail = nextTask
    }

    private func nextTransactionID() -> UInt32 {
        let current = ptpTransactionID
        ptpTransactionID &+= 1
        if ptpTransactionID == 0 { ptpTransactionID = 1 }
        return current
    }

    private func sendPTPCommand(
        on camera: ICCameraDevice,
        opcode: UInt16,
        params: [UInt32] = []
    ) async -> (payload: Data, isOK: Bool) {
        let txID = nextTransactionID()
        let commandPacket = SonyPTP.buildCommand(opcode: opcode, transactionID: txID, params: params)

        return await withCheckedContinuation { continuation in
            camera.requestSendPTPCommand(commandPacket, outData: nil) { data, response, error in
                let optData: Data? = data
                let optResp: Data? = response
                if error != nil {
                    continuation.resume(returning: (Data(), false))
                    return
                }
                let ok = SonyPTP.isResponseOK(optResp)
                let stripped = SonyPTP.stripContainerHeaderIfPresent(optData ?? Data(), expectedOpcode: opcode)
                continuation.resume(returning: (stripped, ok))
            }
        }
    }

    /// Jabat tangan Sony PC Remote:
    /// 0x9201 (1,0,0) -> 0x9201 (2,0,0) -> 0x9202 (0xC8) -> 0x9201 (3,0,0)
    private func performSonyPCRemoteHandshake(on camera: ICCameraDevice) async -> Bool {
        let step1 = await sendPTPCommand(on: camera, opcode: SonyPTP.opSDIOConnect, params: [1, 0, 0])
        guard step1.isOK else { return false }

        let step2 = await sendPTPCommand(on: camera, opcode: SonyPTP.opSDIOConnect, params: [2, 0, 0])
        guard step2.isOK else { return false }

        let step3 = await sendPTPCommand(on: camera, opcode: SonyPTP.opSDIOGetExtDeviceInfo, params: [0x0000_00C8])
        guard step3.isOK else { return false }

        let step4 = await sendPTPCommand(on: camera, opcode: SonyPTP.opSDIOConnect, params: [3, 0, 0])
        return step4.isOK
    }

    /// Tarik sehingga 2 fail (RAW + JPEG) dari pemegang 0xFFFFC001 apabila acara 0xC201 diterima.
    private func drainPCRemotePendingObjects(from camera: ICCameraDevice) async {
        for _ in 0..<2 {
            let infoRes = await sendPTPCommand(
                on: camera,
                opcode: SonyPTP.opGetObjectInfo,
                params: [SonyPTP.inMemoryObjectHandle]
            )
            guard infoRes.isOK,
                  let info = SonyPTP.parseObjectInfo(infoRes.payload),
                  info.compressedSize > 0 else {
                break
            }

            let objRes = await sendPTPCommand(
                on: camera,
                opcode: SonyPTP.opGetObject,
                params: [SonyPTP.inMemoryObjectHandle]
            )
            guard objRes.isOK, !objRes.payload.isEmpty else {
                break
            }

            let ext = (info.fileName as NSString).pathExtension
            if settings.sonyFileType.allowsPhotoExtension(ext) {
                if let saved = try? fileStore.saveIncomingData(objRes.payload, preferredFileName: info.fileName) {
                    importedTodayCount += 1
                    _ = uploadQueue?.enqueueFile(at: saved.url, source: .sony)
                }
            }
        }
    }

    // MARK: - Mass Storage / MTP Today Import
    private func scanAndEnqueueTodayFiles(from camera: ICCameraDevice) {
        var collected: [ICCameraItem] = []
        if let media = camera.mediaFiles {
            collected.append(contentsOf: media)
        } else if let contents = camera.contents {
            collected.append(contentsOf: contents)
        }
        enqueueEligibleStorageItems(collected)
    }

    private func enqueueEligibleStorageItems(_ items: [ICCameraItem]) {
        let files = Self.flattenCameraFiles(items)
        let calendar = Calendar.current

        for file in files {
            let objID = ObjectIdentifier(file)
            guard !queuedStorageObjectIDs.contains(objID) else { continue }

            guard let rawName = file.name, !rawName.isEmpty else { continue }
            let fileDate = file.creationDate ?? file.modificationDate ?? Date.distantPast
            guard calendar.isDateInToday(fileDate) else { continue }

            let ext = (rawName as NSString).pathExtension.uppercased()
            let isVideo = (ext == "MP4" || ext == "MTS" || ext == "MOV")
            let isPhoto = (ext == "JPG" || ext == "JPEG" || ext == "ARW")

            if isVideo {
                guard settings.importSonyVideo else { continue }
            } else if isPhoto {
                guard settings.sonyFileType.allowsPhotoExtension(ext) else { continue }
            } else {
                continue
            }

            let dedupKey = Self.makeStorageDedupKey(name: rawName, size: Int64(file.fileSize), date: fileDate)
            guard !importedKeysSet.contains(dedupKey) else { continue }

            queuedStorageObjectIDs.insert(objID)
            storageDownloadQueue.append(file)
        }

        processNextStorageDownloadIfNeeded()
    }

    private func processNextStorageDownloadIfNeeded() {
        guard !isProcessingStorageQueue else { return }
        guard !storageDownloadQueue.isEmpty else {
            isImportingStorageFiles = false
            return
        }

        isProcessingStorageQueue = true
        isImportingStorageFiles = true

        let nextFile = storageDownloadQueue.removeFirst()
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.downloadSingleStorageFile(nextFile)
            self.isProcessingStorageQueue = false
            self.processNextStorageDownloadIfNeeded()
        }
    }

    private func downloadSingleStorageFile(_ file: ICCameraFile) async {
        guard let originalName = file.name, !originalName.isEmpty else { return }
        let fileDate = file.creationDate ?? file.modificationDate ?? Date()
        let dedupKey = Self.makeStorageDedupKey(name: originalName, size: Int64(file.fileSize), date: fileDate)

        guard !importedKeysSet.contains(dedupKey) else { return }
        guard let destinationURL = try? fileStore.uniqueDestinationURL(preferredFileName: originalName, date: Date()) else {
            return
        }

        let directoryURL = destinationURL.deletingLastPathComponent()
        let targetFileName = destinationURL.lastPathComponent

        let savedFileName: String? = await withCheckedContinuation { continuation in
            let options: [ICDownloadOption: Any] = [
                .downloadsDirectoryURL: directoryURL,
                .saveAsFilename: targetFileName,
                .overwrite: true
            ]
            _ = file.requestDownload(options: options) { savedName, error in
                if error != nil {
                    continuation.resume(returning: nil)
                } else {
                    continuation.resume(returning: savedName ?? targetFileName)
                }
            }
        }

        guard let finalName = savedFileName else { return }
        let finalURL = directoryURL.appendingPathComponent(finalName, isDirectory: false)
        guard FileManager.default.fileExists(atPath: finalURL.path) else { return }

        recordImportedStorageKey(dedupKey)
        importedTodayCount += 1
        _ = uploadQueue?.enqueueFile(at: finalURL, source: .sony, captureDate: fileDate)
    }

    private static func flattenCameraFiles(_ items: [ICCameraItem]) -> [ICCameraFile] {
        var result: [ICCameraFile] = []
        for item in items {
            if let file = item as? ICCameraFile {
                result.append(file)
            } else if let folder = item as? ICCameraFolder, let children = folder.contents {
                result.append(contentsOf: flattenCameraFiles(children))
            }
        }
        return result
    }

    /// Kunci dedup: nama|saiz|tarikh
    private static func makeStorageDedupKey(name: String, size: Int64, date: Date) -> String {
        "\(name)|\(size)|\(Int(date.timeIntervalSince1970))"
    }

    private func recordImportedStorageKey(_ key: String) {
        guard !importedKeysSet.contains(key) else { return }
        importedKeysSet.insert(key)
        importedKeysOrder.append(key)

        if importedKeysOrder.count > Config.maxSonyImportedRecords {
            let overflow = importedKeysOrder.count - Config.maxSonyImportedRecords
            let removed = importedKeysOrder.prefix(overflow)
            for oldKey in removed {
                importedKeysSet.remove(oldKey)
            }
            importedKeysOrder.removeFirst(overflow)
        }

        UserDefaults.standard.set(importedKeysOrder, forKey: Self.importedKeysDefaultsKey)
    }

    private func cleanCameraName(_ raw: String?) -> String {
        let trimmed = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Sony α6400" : trimmed
    }
}
