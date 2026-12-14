import Foundation

enum DriveUploadError: LocalizedError, Sendable {
    case localFileMissing(String)
    case accessNotConfigured
    case insufficientPermissions
    case sessionExpired
    case storageQuotaExceeded
    case cellularDisabled
    case missingSessionLocation
    case serverError(statusCode: Int, message: String)
    case networkError(String)

    var errorDescription: String? {
        switch self {
        case .localFileMissing(let name):
            return L.t("Fail setempat tidak dijumpai: \(name)", "Local file not found: \(name)")
        case .accessNotConfigured:
            return L.t("Google Drive API belum dihidupkan", "Google Drive API is not enabled")
        case .insufficientPermissions:
            return L.t("Log masuk semula dan tandakan kotak Drive", "Sign in again and check the Drive box")
        case .sessionExpired:
            return L.t("Sesi tamat", "Session expired")
        case .storageQuotaExceeded:
            return L.t("Storan Google Drive penuh", "Google Drive storage is full")
        case .cellularDisabled:
            return L.t(
                "Menunggu Wi-Fi (data selular dimatikan dalam Tetapan)",
                "Waiting for Wi-Fi (cellular data is turned off in Settings)"
            )
        case .missingSessionLocation:
            return L.t("Google Drive tidak memulangkan URL sesi muat naik.", "Google Drive did not return an upload session URL.")
        case .serverError(let code, let msg):
            return msg.isEmpty
                ? L.t("Ralat Google Drive (\(code))", "Google Drive error (\(code))")
                : msg
        case .networkError(let detail):
            return detail
        }
    }

    var shouldAutoRetry: Bool {
        switch self {
        case .localFileMissing, .accessNotConfigured, .insufficientPermissions, .sessionExpired, .storageQuotaExceeded, .cellularDisabled:
            return false
        case .missingSessionLocation, .serverError, .networkError:
            return true
        }
    }
}

/// Delegate URLSession yang menghalang lencongan pada HTTP 308 dan melaporkan kemajuan bait masa nyata.
private final class DriveSessionTaskDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var progressHandlers: [Int: @Sendable (Int64) -> Void] = [:]

    func registerProgress(for taskID: Int, handler: @escaping @Sendable (Int64) -> Void) {
        lock.lock()
        progressHandlers[taskID] = handler
        lock.unlock()
    }

    func unregisterProgress(for taskID: Int) {
        lock.lock()
        progressHandlers.removeValue(forKey: taskID)
        lock.unlock()
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        // Jawapan 308 Resume Incomplete BUKAN lencongan; jangan ikut Location.
        if response.statusCode == 308 {
            completionHandler(nil)
        } else {
            completionHandler(request)
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didSendBodyData bytesSent: Int64,
        totalBytesSent: Int64,
        totalBytesExpectedToSend: Int64
    ) {
        lock.lock()
        let handler = progressHandlers[task.taskIdentifier]
        lock.unlock()
        handler?(totalBytesSent)
    }
}

actor DriveClient {
    private static let folderCacheDefaultsKey = "autojer.drive.folderIdCache"

    private let auth: GoogleAuth
    private let taskDelegate = DriveSessionTaskDelegate()
    private let wifiOnlySession: URLSession
    private let cellularAllowedSession: URLSession

    private var folderCache: [String: String]
    private var inFlightFolderTasks: [String: Task<String, Error>] = [:]

    init(auth: GoogleAuth) {
        self.auth = auth

        let loaded = UserDefaults.standard.dictionary(forKey: Self.folderCacheDefaultsKey) as? [String: String] ?? [:]
        self.folderCache = loaded

        let wifiConfig = URLSessionConfiguration.ephemeral
        wifiConfig.allowsCellularAccess = false
        wifiConfig.allowsExpensiveNetworkAccess = false
        wifiConfig.waitsForConnectivity = true
        wifiConfig.timeoutIntervalForRequest = 120
        wifiConfig.timeoutIntervalForResource = 3600

        let cellConfig = URLSessionConfiguration.ephemeral
        cellConfig.allowsCellularAccess = true
        cellConfig.allowsExpensiveNetworkAccess = true
        cellConfig.waitsForConnectivity = true
        cellConfig.timeoutIntervalForRequest = 120
        cellConfig.timeoutIntervalForResource = 3600

        self.wifiOnlySession = URLSession(configuration: wifiConfig, delegate: taskDelegate, delegateQueue: nil)
        self.cellularAllowedSession = URLSession(configuration: cellConfig, delegate: taskDelegate, delegateQueue: nil)
    }

    private func urlSession(allowCellular: Bool) -> URLSession {
        allowCellular ? cellularAllowedSession : wifiOnlySession
    }

    func clearFolderCache() {
        folderCache.removeAll()
        inFlightFolderTasks.removeAll()
        UserDefaults.standard.removeObject(forKey: Self.folderCacheDefaultsKey)
    }

    // MARK: - Folder Resolution (Serialized & Deduplicated via Actor)
    func resolveTargetFolderID(
        pathComponents: [String],
        accountKey: String,
        allowCellular: Bool
    ) async throws -> String {
        var currentParentID = "root"
        var accumulatedPath = accountKey

        for rawName in pathComponents {
            let folderName = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !folderName.isEmpty else { continue }
            accumulatedPath += "/\(folderName)"

            if let cachedID = folderCache[accumulatedPath] {
                currentParentID = cachedID
                continue
            }

            if let existingTask = inFlightFolderTasks[accumulatedPath] {
                currentParentID = try await existingTask.value
                continue
            }

            let parentToUse = currentParentID
            let cacheKey = accumulatedPath
            let task = Task<String, Error> {
                try await self.findOrCreateFolder(
                    name: folderName,
                    parentID: parentToUse,
                    allowCellular: allowCellular
                )
            }
            inFlightFolderTasks[cacheKey] = task

            do {
                let resolvedID = try await task.value
                inFlightFolderTasks[cacheKey] = nil
                folderCache[cacheKey] = resolvedID
                UserDefaults.standard.set(folderCache, forKey: Self.folderCacheDefaultsKey)
                currentParentID = resolvedID
            } catch {
                inFlightFolderTasks[cacheKey] = nil
                throw error
            }
        }

        return currentParentID
    }

    private struct FilesListResponse: Decodable {
        struct FileEntry: Decodable {
            let id: String
            let name: String
        }
        let files: [FileEntry]?
    }

    private struct FileCreateResponse: Decodable {
        let id: String
    }

    private func findOrCreateFolder(name: String, parentID: String, allowCellular: Bool) async throws -> String {
        let escapedName = name
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "\\'")

        let query = "name = '\(escapedName)' and mimeType = 'application/vnd.google-apps.folder' and '\(parentID)' in parents and trashed = false"

        var listComps = URLComponents(url: Config.driveFilesEndpoint, resolvingAgainstBaseURL: false)!
        listComps.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "spaces", value: "drive"),
            URLQueryItem(name: "fields", value: "files(id,name)"),
            URLQueryItem(name: "pageSize", value: "1")
        ]

        let (listData, listHTTP) = try await authorizedRequest(
            allowCellular: allowCellular
        ) { token in
            var req = URLRequest(url: listComps.url!)
            req.httpMethod = "GET"
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            return req
        }

        if (200..<300).contains(listHTTP.statusCode),
           let decoded = try? JSONDecoder().decode(FilesListResponse.self, from: listData),
           let existing = decoded.files?.first {
            return existing.id
        }

        if !(200..<300).contains(listHTTP.statusCode) {
            // Jika parentID yang di-cache telah dipadam (404), lontar 404 supaya pemanggil kosongkan cache
            throw Self.translateGoogleError(data: listData, statusCode: listHTTP.statusCode)
        }

        // Cipta folder baharu jika belum wujud
        let payload: [String: Any] = [
            "name": name,
            "mimeType": "application/vnd.google-apps.folder",
            "parents": [parentID]
        ]
        let bodyData = try JSONSerialization.data(withJSONObject: payload)

        var createComps = URLComponents(url: Config.driveFilesEndpoint, resolvingAgainstBaseURL: false)!
        createComps.queryItems = [URLQueryItem(name: "fields", value: "id")]

        let (createData, createHTTP) = try await authorizedRequest(
            allowCellular: allowCellular
        ) { token in
            var req = URLRequest(url: createComps.url!)
            req.httpMethod = "POST"
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            req.setValue("application/json; charset=UTF-8", forHTTPHeaderField: "Content-Type")
            req.httpBody = bodyData
            return req
        }

        guard (200..<300).contains(createHTTP.statusCode),
              let created = try? JSONDecoder().decode(FileCreateResponse.self, from: createData) else {
            throw Self.translateGoogleError(data: createData, statusCode: createHTTP.statusCode)
        }

        return created.id
    }

    // MARK: - Resumable Chunked Upload (8 MiB Chunks)
    func uploadFileResumable(
        fileURL: URL,
        fileName: String,
        mimeType: String,
        expectedSize: Int64,
        existingSessionURL: String?,
        folderComponents: [String],
        allowCellular: Bool,
        onSessionURLUpdated: @Sendable (String?) async -> Void,
        onProgressBytes: @escaping @Sendable (Int64) -> Void
    ) async throws -> String {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            throw DriveUploadError.localFileMissing(fileName)
        }

        let actualSize: Int64 = {
            if let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
               let num = attrs[.size] as? NSNumber {
                return num.int64Value
            }
            return expectedSize
        }()

        let accountEmail = await MainActor.run { auth.userEmail ?? "default" }

        var activeSessionURL: URL?
        var currentOffset: Int64 = 0

        if let savedString = existingSessionURL, let savedURL = URL(string: savedString) {
            let probe = try await probeResumableOffset(
                sessionURL: savedURL,
                totalSize: actualSize,
                allowCellular: allowCellular
            )
            switch probe {
            case .completed(let driveID):
                onProgressBytes(actualSize)
                return driveID
            case .resumeFrom(let nextOffset):
                activeSessionURL = savedURL
                currentOffset = nextOffset
                onProgressBytes(nextOffset)
            case .expired:
                activeSessionURL = nil
                currentOffset = 0
                await onSessionURLUpdated(nil)
            }
        }

        if activeSessionURL == nil {
            let newURL = try await startResumableSessionWith404Retry(
                fileName: fileName,
                mimeType: mimeType,
                totalSize: actualSize,
                folderComponents: folderComponents,
                accountKey: accountEmail,
                allowCellular: allowCellular
            )
            activeSessionURL = newURL
            currentOffset = 0
            await onSessionURLUpdated(newURL.absoluteString)
        }

        guard var sessionURL = activeSessionURL else {
            throw DriveUploadError.missingSessionLocation
        }

        // Kes khas fail 0 bait
        if actualSize == 0 {
            let (data, http) = try await sendChunkRequest(
                sessionURL: sessionURL,
                chunkData: Data(),
                contentRange: "bytes */0",
                baseOffset: 0,
                allowCellular: allowCellular,
                onProgressBytes: onProgressBytes
            )
            if http.statusCode == 200 || http.statusCode == 201 {
                onProgressBytes(0)
                return Self.extractDriveID(from: data) ?? ""
            }
            throw Self.translateGoogleError(data: data, statusCode: http.statusCode)
        }

        while currentOffset < actualSize {
            try Task.checkCancellation()

            let remaining = actualSize - currentOffset
            let bytesToRead = Int(min(Int64(Config.uploadChunkSize), remaining))

            let chunkData: Data = try {
                let handle = try FileHandle(forReadingFrom: fileURL)
                defer { try? handle.close() }
                try handle.seek(toOffset: UInt64(currentOffset))
                return try handle.read(upToCount: bytesToRead) ?? Data()
            }()

            guard !chunkData.isEmpty else {
                throw DriveUploadError.localFileMissing(fileName)
            }

            let endByte = currentOffset + Int64(chunkData.count) - 1
            let contentRange = "bytes \(currentOffset)-\(endByte)/\(actualSize)"

            let (respData, http) = try await sendChunkRequest(
                sessionURL: sessionURL,
                chunkData: chunkData,
                contentRange: contentRange,
                baseOffset: currentOffset,
                allowCellular: allowCellular,
                onProgressBytes: onProgressBytes
            )

            switch http.statusCode {
            case 200, 201:
                onProgressBytes(actualSize)
                return Self.extractDriveID(from: respData) ?? ""

            case 308:
                let rangeHeader = http.value(forHTTPHeaderField: "Range")
                if let confirmedEnd = Self.parseLastReceivedByte(from: rangeHeader) {
                    currentOffset = confirmedEnd + 1
                } else {
                    currentOffset += Int64(chunkData.count)
                }
                onProgressBytes(currentOffset)

            case 404, 410:
                // Sesi luput; mulakan sesi baharu dari bait 0
                await onSessionURLUpdated(nil)
                let freshURL = try await startResumableSessionWith404Retry(
                    fileName: fileName,
                    mimeType: mimeType,
                    totalSize: actualSize,
                    folderComponents: folderComponents,
                    accountKey: accountEmail,
                    allowCellular: allowCellular
                )
                sessionURL = freshURL
                currentOffset = 0
                onProgressBytes(0)
                await onSessionURLUpdated(freshURL.absoluteString)

            case 401:
                // Paksa pembaharuan token kemudian tanya semula ofset pelayan
                _ = try await auth.validAccessToken(forceRefresh: true)
                let probe = try await probeResumableOffset(
                    sessionURL: sessionURL,
                    totalSize: actualSize,
                    allowCellular: allowCellular
                )
                switch probe {
                case .completed(let driveID):
                    onProgressBytes(actualSize)
                    return driveID
                case .resumeFrom(let serverOffset):
                    currentOffset = serverOffset
                    onProgressBytes(serverOffset)
                case .expired:
                    let freshURL = try await startResumableSessionWith404Retry(
                        fileName: fileName,
                        mimeType: mimeType,
                        totalSize: actualSize,
                        folderComponents: folderComponents,
                        accountKey: accountEmail,
                        allowCellular: allowCellular
                    )
                    sessionURL = freshURL
                    currentOffset = 0
                    await onSessionURLUpdated(freshURL.absoluteString)
                }

            default:
                throw Self.translateGoogleError(data: respData, statusCode: http.statusCode)
            }
        }

        return ""
    }

    // MARK: - Resumable Helpers
    private enum ProbeResult {
        case completed(String)
        case resumeFrom(Int64)
        case expired
    }

    private func probeResumableOffset(
        sessionURL: URL,
        totalSize: Int64,
        allowCellular: Bool
    ) async throws -> ProbeResult {
        let (data, http) = try await authorizedRequest(allowCellular: allowCellular) { token in
            var req = URLRequest(url: sessionURL)
            req.httpMethod = "PUT"
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            req.setValue("0", forHTTPHeaderField: "Content-Length")
            req.setValue("bytes */\(totalSize)", forHTTPHeaderField: "Content-Range")
            return req
        }

        switch http.statusCode {
        case 200, 201:
            return .completed(Self.extractDriveID(from: data) ?? "")
        case 308:
            let rangeHeader = http.value(forHTTPHeaderField: "Range")
            if let lastByte = Self.parseLastReceivedByte(from: rangeHeader) {
                return .resumeFrom(min(lastByte + 1, totalSize))
            }
            return .resumeFrom(0)
        case 404, 410:
            return .expired
        default:
            throw Self.translateGoogleError(data: data, statusCode: http.statusCode)
        }
    }

    private func startResumableSessionWith404Retry(
        fileName: String,
        mimeType: String,
        totalSize: Int64,
        folderComponents: [String],
        accountKey: String,
        allowCellular: Bool
    ) async throws -> URL {
        do {
            let folderID = try await resolveTargetFolderID(
                pathComponents: folderComponents,
                accountKey: accountKey,
                allowCellular: allowCellular
            )
            return try await createResumableSession(
                fileName: fileName,
                mimeType: mimeType,
                totalSize: totalSize,
                parentFolderID: folderID,
                allowCellular: allowCellular
            )
        } catch let DriveUploadError.serverError(statusCode, _) where statusCode == 404 {
            // Jika muat naik dapat 404 (folder dipadam di Drive), kosongkan cache folder dan cuba sekali lagi
            clearFolderCache()
            let folderID = try await resolveTargetFolderID(
                pathComponents: folderComponents,
                accountKey: accountKey,
                allowCellular: allowCellular
            )
            return try await createResumableSession(
                fileName: fileName,
                mimeType: mimeType,
                totalSize: totalSize,
                parentFolderID: folderID,
                allowCellular: allowCellular
            )
        }
    }

    private func createResumableSession(
        fileName: String,
        mimeType: String,
        totalSize: Int64,
        parentFolderID: String,
        allowCellular: Bool
    ) async throws -> URL {
        let metadata: [String: Any] = [
            "name": fileName,
            "parents": [parentFolderID]
        ]
        let metadataBytes = try JSONSerialization.data(withJSONObject: metadata)

        let (data, http) = try await authorizedRequest(allowCellular: allowCellular) { token in
            var req = URLRequest(url: Config.driveUploadEndpoint)
            req.httpMethod = "POST"
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            req.setValue("application/json; charset=UTF-8", forHTTPHeaderField: "Content-Type")
            req.setValue(mimeType, forHTTPHeaderField: "X-Upload-Content-Type")
            req.setValue("\(totalSize)", forHTTPHeaderField: "X-Upload-Content-Length")
            req.httpBody = metadataBytes
            return req
        }

        if http.statusCode == 404 {
            throw DriveUploadError.serverError(statusCode: 404, message: "404")
        }

        guard (200..<300).contains(http.statusCode) else {
            throw Self.translateGoogleError(data: data, statusCode: http.statusCode)
        }

        guard let location = http.value(forHTTPHeaderField: "Location"),
              let sessionURL = URL(string: location) else {
            throw DriveUploadError.missingSessionLocation
        }

        return sessionURL
    }

    private func sendChunkRequest(
        sessionURL: URL,
        chunkData: Data,
        contentRange: String,
        baseOffset: Int64,
        allowCellular: Bool,
        onProgressBytes: @escaping @Sendable (Int64) -> Void
    ) async throws -> (Data, HTTPURLResponse) {
        let token = try await auth.validAccessToken(forceRefresh: false)
        var req = URLRequest(url: sessionURL)
        req.httpMethod = "PUT"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("\(chunkData.count)", forHTTPHeaderField: "Content-Length")
        req.setValue(contentRange, forHTTPHeaderField: "Content-Range")

        let session = urlSession(allowCellular: allowCellular)

        do {
            return try await performUploadDataTask(
                session: session,
                request: req,
                bodyData: chunkData,
                allowCellular: allowCellular
            ) { sentInChunk in
                onProgressBytes(baseOffset + sentInChunk)
            }
        } catch let urlErr as URLError {
            throw Self.translateURLError(urlErr, allowCellular: allowCellular)
        }
    }

    private func performUploadDataTask(
        session: URLSession,
        request: URLRequest,
        bodyData: Data,
        allowCellular: Bool,
        onChunkBytesSent: @escaping @Sendable (Int64) -> Void
    ) async throws -> (Data, HTTPURLResponse) {
        final class TaskHolder: @unchecked Sendable {
            let lock = NSLock()
            var task: URLSessionUploadTask?
        }
        let holder = TaskHolder()

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let task = session.uploadTask(with: request, from: bodyData) { [taskDelegate] data, response, error in
                    holder.lock.lock()
                    let id = holder.task?.taskIdentifier
                    holder.lock.unlock()
                    if let id {
                        taskDelegate.unregisterProgress(for: id)
                    }

                    if let error {
                        continuation.resume(throwing: error)
                        return
                    }
                    guard let http = response as? HTTPURLResponse else {
                        continuation.resume(throwing: DriveUploadError.networkError(
                            L.t("Jawapan rangkaian tidak sah.", "Invalid network response.")
                        ))
                        return
                    }
                    continuation.resume(returning: (data ?? Data(), http))
                }
                holder.lock.lock()
                holder.task = task
                holder.lock.unlock()
                taskDelegate.registerProgress(for: task.taskIdentifier, handler: onChunkBytesSent)
                task.resume()
            }
        } onCancel: {
            holder.lock.lock()
            let t = holder.task
            holder.lock.unlock()
            t?.cancel()
        }
    }

    /// Laksanakan permintaan berautorisasi dengan cuba semula automatik sekali apabila menerima HTTP 401.
    private func authorizedRequest(
        allowCellular: Bool,
        build: (String) -> URLRequest
    ) async throws -> (Data, HTTPURLResponse) {
        let session = urlSession(allowCellular: allowCellular)
        let firstToken = try await auth.validAccessToken(forceRefresh: false)

        do {
            let (data, resp) = try await session.data(for: build(firstToken))
            guard let http = resp as? HTTPURLResponse else {
                throw DriveUploadError.networkError(L.t("Jawapan HTTP tidak sah.", "Invalid HTTP response."))
            }

            if http.statusCode == 401 {
                let refreshedToken = try await auth.validAccessToken(forceRefresh: true)
                let (retryData, retryResp) = try await session.data(for: build(refreshedToken))
                guard let retryHTTP = retryResp as? HTTPURLResponse else {
                    throw DriveUploadError.sessionExpired
                }
                if retryHTTP.statusCode == 401 {
                    throw DriveUploadError.sessionExpired
                }
                return (retryData, retryHTTP)
            }

            return (data, http)
        } catch let authErr as GoogleAuthError {
            if case .sessionExpired = authErr {
                throw DriveUploadError.sessionExpired
            }
            throw authErr
        } catch let urlErr as URLError {
            throw Self.translateURLError(urlErr, allowCellular: allowCellular)
        }
    }

    /// Semak sama ada fail di Google Drive telah dipadam (404) atau dibuang ke Tong Sampah (trashed == true).
    func isDriveFileMissingOrTrashed(fileID: String, allowCellular: Bool) async -> Bool {
        guard !fileID.isEmpty else { return false }
        let fileURL = Config.driveFilesEndpoint.appendingPathComponent(fileID)
        var comps = URLComponents(url: fileURL, resolvingAgainstBaseURL: false)
        comps?.queryItems = [URLQueryItem(name: "fields", value: "id,trashed")]
        guard let targetURL = comps?.url else { return false }

        do {
            let (data, http) = try await authorizedRequest(allowCellular: allowCellular) { token in
                var req = URLRequest(url: targetURL)
                req.httpMethod = "GET"
                req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                return req
            }
            if http.statusCode == 404 {
                return true
            }
            if (200..<300).contains(http.statusCode),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let trashed = json["trashed"] as? Bool {
                return trashed
            }
            return false
        } catch {
            return false
        }
    }

    // MARK: - Parsing & Error Translation
    private static func parseLastReceivedByte(from rangeHeader: String?) -> Int64? {
        // Contoh: "bytes=0-8388607"
        guard let rangeHeader else { return nil }
        let parts = rangeHeader.split(separator: "-")
        guard parts.count == 2 else { return nil }
        return Int64(parts[1].trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func extractDriveID(from data: Data) -> String? {
        guard !data.isEmpty,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return json["id"] as? String
    }

    private struct GoogleErrorEnvelope: Decodable {
        struct ErrorBody: Decodable {
            struct ReasonEntry: Decodable {
                let reason: String?
                let message: String?
            }
            let code: Int?
            let message: String?
            let status: String?
            let errors: [ReasonEntry]?
        }
        let error: ErrorBody?
    }

    private static func translateGoogleError(data: Data, statusCode: Int) -> DriveUploadError {
        if statusCode == 401 {
            return .sessionExpired
        }

        let decoded = try? JSONDecoder().decode(GoogleErrorEnvelope.self, from: data)
        let reasons = decoded?.error?.errors?.compactMap { $0.reason } ?? []
        let message = decoded?.error?.message ?? ""

        if reasons.contains("accessNotConfigured") || message.localizedCaseInsensitiveContains("Drive API has not been used") {
            return .accessNotConfigured
        }

        if reasons.contains("insufficientPermissions")
            || reasons.contains("insufficientFilePermissions")
            || reasons.contains("authError")
            || (statusCode == 403 && message.localizedCaseInsensitiveContains("insufficient")) {
            return .insufficientPermissions
        }

        if reasons.contains("storageQuotaExceeded") {
            return .storageQuotaExceeded
        }

        let cleanMessage = message.isEmpty
            ? L.t("Ralat pelayan Google Drive (\(statusCode)).", "Google Drive server error (\(statusCode)).")
            : message
        return .serverError(statusCode: statusCode, message: cleanMessage)
    }

    private static func translateURLError(_ error: URLError, allowCellular: Bool) -> Error {
        if error.code == .cancelled {
            return CancellationError()
        }
        if !allowCellular, error.networkUnavailableReason == .cellular || error.networkUnavailableReason == .expensive {
            return DriveUploadError.cellularDisabled
        }
        if error.code == .notConnectedToInternet || error.code == .networkConnectionLost || error.code == .timedOut {
            return DriveUploadError.networkError(
                L.t("Sambungan internet terputus. Akan menyambung semula secara automatik.", "Internet connection interrupted. Will resume automatically.")
            )
        }
        return DriveUploadError.networkError(error.localizedDescription)
    }
}
