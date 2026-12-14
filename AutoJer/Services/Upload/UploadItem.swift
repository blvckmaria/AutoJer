import Foundation

enum CaptureSource: String, Codable, Sendable {
    case sony
    case device
}

enum MediaKind: String, Codable, Sendable {
    case jpeg
    case heif
    case raw
    case video

    static func infer(fromFileName fileName: String) -> MediaKind {
        let ext = (fileName as NSString).pathExtension.uppercased()
        switch ext {
        case "HEIC", "HEIF":
            return .heif
        case "ARW", "DNG", "CR2", "CR3", "NEF":
            return .raw
        case "MOV", "MP4", "MTS", "M4V":
            return .video
        default:
            return .jpeg
        }
    }
}

enum UploadStatus: String, Codable, Sendable {
    case waiting
    case uploading
    case completed
    case failed

    @MainActor
    func label(in settings: AppSettings) -> String {
        switch self {
        case .waiting:
            return settings.tr("Menunggu", "Waiting")
        case .uploading:
            return settings.tr("Memuat naik", "Uploading")
        case .completed:
            return settings.tr("Siap", "Uploaded")
        case .failed:
            return settings.tr("Gagal", "Failed")
        }
    }
}

enum SessionMediaFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case jpeg
    case raw
    case video

    var id: String { rawValue }

    @MainActor
    func label(in settings: AppSettings) -> String {
        switch self {
        case .all:
            return settings.tr("Semua", "All")
        case .jpeg:
            return "JPEG"
        case .raw:
            return "RAW"
        case .video:
            return "Video"
        }
    }

    func matches(_ item: UploadItem) -> Bool {
        switch self {
        case .all:
            return true
        case .jpeg:
            return item.kind == .jpeg || item.kind == .heif
        case .raw:
            return item.kind == .raw
        case .video:
            return item.kind == .video
        }
    }
}

struct UploadItem: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let fileName: String
    let relativePath: String
    let createdAt: Date
    let captureSource: CaptureSource
    let kind: MediaKind
    var byteSize: Int64
    var uploadedBytes: Int64
    var status: UploadStatus
    var resumableSessionURL: String?
    let sessionFolderLabel: String
    var driveFileID: String?
    var errorMessage: String?
    var retryCount: Int
    var nextRetryAt: Date?
    var localCopyDeleted: Bool

    init(
        id: UUID = UUID(),
        fileName: String,
        relativePath: String,
        createdAt: Date = Date(),
        captureSource: CaptureSource,
        kind: MediaKind? = nil,
        byteSize: Int64,
        sessionFolderLabel: String
    ) {
        self.id = id
        self.fileName = fileName
        self.relativePath = relativePath
        self.createdAt = createdAt
        self.captureSource = captureSource
        self.kind = kind ?? MediaKind.infer(fromFileName: fileName)
        self.byteSize = byteSize
        self.uploadedBytes = 0
        self.status = .waiting
        self.resumableSessionURL = nil
        self.sessionFolderLabel = sessionFolderLabel
        self.driveFileID = nil
        self.errorMessage = nil
        self.retryCount = 0
        self.nextRetryAt = nil
        self.localCopyDeleted = false
    }

    var progress: Double {
        if status == .completed { return 1.0 }
        guard byteSize > 0 else { return 0.0 }
        return min(max(Double(uploadedBytes) / Double(byteSize), 0.0), 1.0)
    }

    var badgeLabel: String {
        let ext = (fileName as NSString).pathExtension.uppercased()
        switch kind {
        case .jpeg: return "JPG"
        case .heif: return "HEIC"
        case .raw: return "RAW"
        case .video:
            return ext.isEmpty ? "VID" : ext
        }
    }

    var mimeType: String {
        let ext = (fileName as NSString).pathExtension.uppercased()
        switch ext {
        case "JPG", "JPEG":
            return "image/jpeg"
        case "HEIC", "HEIF":
            return "image/heic"
        case "ARW":
            return "image/x-sony-arw"
        case "MOV":
            return "video/quicktime"
        case "MP4", "M4V":
            return "video/mp4"
        case "MTS":
            return "video/mp2t"
        default:
            return "application/octet-stream"
        }
    }

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: byteSize, countStyle: .file)
    }
}
