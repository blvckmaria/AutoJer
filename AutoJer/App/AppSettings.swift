import Foundation
import Combine

enum AppLanguage: String, CaseIterable, Identifiable, Codable, Sendable {
    case bm = "bm"
    case en = "en"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .bm: return "BM"
        case .en: return "EN"
        }
    }

    var localeIdentifier: String {
        switch self {
        case .bm: return "ms_MY"
        case .en: return "en_US"
        }
    }
}

enum DriveSubfolderMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case byDate
    case bySession
    case singleFolder

    var id: String { rawValue }

    func title(in language: AppLanguage) -> String {
        switch self {
        case .byDate:
            return language == .bm ? "Ikut tarikh" : "By date"
        case .bySession:
            return language == .bm ? "Ikut sesi" : "By session"
        case .singleFolder:
            return language == .bm ? "Satu folder" : "Single folder"
        }
    }

    func examplePath(root: String) -> String {
        let cleanRoot = root.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "AutoJer" : root
        switch self {
        case .byDate:
            return "\(cleanRoot)/2026-12-14"
        case .bySession:
            return "\(cleanRoot)/2026-12-14 09.30"
        case .singleFolder:
            return cleanRoot
        }
    }
}

enum SonyFileTypePreference: String, CaseIterable, Identifiable, Codable, Sendable {
    case jpegAndRaw
    case jpegOnly
    case rawOnly

    var id: String { rawValue }

    var label: String {
        switch self {
        case .jpegAndRaw: return "JPEG + RAW"
        case .jpegOnly: return "JPEG"
        case .rawOnly: return "RAW"
        }
    }

    func allowsPhotoExtension(_ ext: String) -> Bool {
        let upper = ext.uppercased()
        switch self {
        case .jpegAndRaw:
            return upper == "JPG" || upper == "JPEG" || upper == "ARW"
        case .jpegOnly:
            return upper == "JPG" || upper == "JPEG"
        case .rawOnly:
            return upper == "ARW"
        }
    }
}

enum DevicePhotoFormat: String, CaseIterable, Identifiable, Codable, Sendable {
    case jpeg
    case heif

    var id: String { rawValue }

    var label: String {
        switch self {
        case .jpeg: return "JPEG"
        case .heif: return "HEIF"
        }
    }

    var fileExtension: String {
        switch self {
        case .jpeg: return "JPG"
        case .heif: return "HEIC"
        }
    }
}

enum RememberedCamera: String, CaseIterable, Identifiable, Codable, Sendable {
    case none
    case sony
    case device

    var id: String { rawValue }

    func title(in language: AppLanguage, deviceName: String) -> String {
        switch self {
        case .none:
            return language == .bm ? "Tiada" : "None"
        case .sony:
            return "Sony"
        case .device:
            return deviceName
        }
    }
}

/// Pembantu terjemahan servis latar yang membaca bahasa terus dari UserDefaults.
enum L {
    static let languageDefaultsKey = "autojer.settings.language"

    static var currentLanguage: AppLanguage {
        let raw = UserDefaults.standard.string(forKey: languageDefaultsKey) ?? AppLanguage.bm.rawValue
        return AppLanguage(rawValue: raw) ?? .bm
    }

    static func t(_ bm: String, _ en: String) -> String {
        currentLanguage == .bm ? bm : en
    }

    static var currentLocale: Locale {
        Locale(identifier: currentLanguage.localeIdentifier)
    }
}

@MainActor
final class AppSettings: ObservableObject {
    private enum Keys {
        static let language = L.languageDefaultsKey
        static let driveRootFolder = "autojer.settings.driveRootFolder"
        static let subfolderMode = "autojer.settings.subfolderMode"
        static let sonyFileType = "autojer.settings.sonyFileType"
        static let importSonyVideo = "autojer.settings.importSonyVideo"
        static let autoUpload = "autojer.settings.autoUpload"
        static let useCellularData = "autojer.settings.useCellularData"
        static let keepLocalCopy = "autojer.settings.keepLocalCopy"
        static let devicePhotoFormat = "autojer.settings.devicePhotoFormat"
        static let rememberedCamera = "autojer.settings.rememberedCamera"
    }

    private let defaults: UserDefaults
    nonisolated(unsafe) private var cachedLanguage: AppLanguage

    @Published var language: AppLanguage {
        didSet {
            cachedLanguage = language
            defaults.set(language.rawValue, forKey: Keys.language)
        }
    }

    @Published var driveRootFolder: String {
        didSet {
            let trimmed = driveRootFolder.trimmingCharacters(in: .whitespacesAndNewlines)
            let normalized = trimmed.isEmpty ? "AutoJer" : trimmed
            if normalized != driveRootFolder {
                driveRootFolder = normalized
            } else {
                defaults.set(normalized, forKey: Keys.driveRootFolder)
            }
        }
    }

    @Published var subfolderMode: DriveSubfolderMode {
        didSet { defaults.set(subfolderMode.rawValue, forKey: Keys.subfolderMode) }
    }

    @Published var sonyFileType: SonyFileTypePreference {
        didSet { defaults.set(sonyFileType.rawValue, forKey: Keys.sonyFileType) }
    }

    @Published var importSonyVideo: Bool {
        didSet { defaults.set(importSonyVideo, forKey: Keys.importSonyVideo) }
    }

    @Published var autoUpload: Bool {
        didSet { defaults.set(autoUpload, forKey: Keys.autoUpload) }
    }

    @Published var useCellularData: Bool {
        didSet { defaults.set(useCellularData, forKey: Keys.useCellularData) }
    }

    @Published var keepLocalCopy: Bool {
        didSet { defaults.set(keepLocalCopy, forKey: Keys.keepLocalCopy) }
    }

    @Published var devicePhotoFormat: DevicePhotoFormat {
        didSet { defaults.set(devicePhotoFormat.rawValue, forKey: Keys.devicePhotoFormat) }
    }

    @Published var rememberedCamera: RememberedCamera {
        didSet { defaults.set(rememberedCamera.rawValue, forKey: Keys.rememberedCamera) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        let langRaw = defaults.string(forKey: Keys.language) ?? AppLanguage.bm.rawValue
        let initialLanguage = AppLanguage(rawValue: langRaw) ?? .bm
        self.cachedLanguage = initialLanguage
        self.language = initialLanguage

        let folder = defaults.string(forKey: Keys.driveRootFolder)?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.driveRootFolder = (folder?.isEmpty == false) ? folder! : "AutoJer"

        let subRaw = defaults.string(forKey: Keys.subfolderMode) ?? DriveSubfolderMode.byDate.rawValue
        self.subfolderMode = DriveSubfolderMode(rawValue: subRaw) ?? .byDate

        let sonyRaw = defaults.string(forKey: Keys.sonyFileType) ?? SonyFileTypePreference.jpegAndRaw.rawValue
        self.sonyFileType = SonyFileTypePreference(rawValue: sonyRaw) ?? .jpegAndRaw

        self.importSonyVideo = defaults.object(forKey: Keys.importSonyVideo) as? Bool ?? true
        self.autoUpload = defaults.object(forKey: Keys.autoUpload) as? Bool ?? true
        self.useCellularData = defaults.object(forKey: Keys.useCellularData) as? Bool ?? false
        self.keepLocalCopy = defaults.object(forKey: Keys.keepLocalCopy) as? Bool ?? true

        let fmtRaw = defaults.string(forKey: Keys.devicePhotoFormat) ?? DevicePhotoFormat.jpeg.rawValue
        self.devicePhotoFormat = DevicePhotoFormat(rawValue: fmtRaw) ?? .jpeg

        let remRaw = defaults.string(forKey: Keys.rememberedCamera) ?? RememberedCamera.none.rawValue
        self.rememberedCamera = RememberedCamera(rawValue: remRaw) ?? .none
    }

    /// Terjemahan segera untuk teks UI mengikut pilihan bahasa semasa.
    nonisolated func tr(_ bm: String, _ en: String) -> String {
        cachedLanguage == .bm ? bm : en
    }

    var locale: Locale {
        Locale(identifier: language.localeIdentifier)
    }

    func formattedDate(_ date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.dateStyle = .full
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }

    /// Snapshot nilai Sendable untuk digunakan oleh actor muat naik.
    var uploadSnapshot: UploadSettingsSnapshot {
        UploadSettingsSnapshot(
            driveRootFolder: driveRootFolder,
            subfolderMode: subfolderMode,
            autoUpload: autoUpload,
            useCellularData: useCellularData,
            keepLocalCopy: keepLocalCopy
        )
    }
}

struct UploadSettingsSnapshot: Sendable, Equatable {
    let driveRootFolder: String
    let subfolderMode: DriveSubfolderMode
    let autoUpload: Bool
    let useCellularData: Bool
    let useCellularDataPlaceholder: Bool = false
    let keepLocalCopy: Bool

    init(
        driveRootFolder: String,
        subfolderMode: DriveSubfolderMode,
        autoUpload: Bool,
        useCellularData: Bool,
        keepLocalCopy: Bool
    ) {
        self.driveRootFolder = driveRootFolder
        self.subfolderMode = subfolderMode
        self.autoUpload = autoUpload
        self.useCellularData = useCellularData
        self.keepLocalCopy = keepLocalCopy
    }
}
