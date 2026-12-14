import Foundation

enum Config {
    /// Gantikan dengan iOS OAuth 2.0 Client ID daripada Google Cloud Console.
    /// Contoh: "123456789012-abcdefg.apps.googleusercontent.com"
    static let googleClientID = "340720410237-j3c8cftvmfcclnki9haub3iqpaou7ulh.apps.googleusercontent.com"

    /// Rujukan Bundle ID lalai projek (ditetapkan dalam Xcode Build Settings).
    static let defaultBundleID = "com.autojer.asri"

    static let oauthAuthEndpoint = URL(string: "https://accounts.google.com/o/oauth2/v2/auth")!
    static let oauthTokenEndpoint = URL(string: "https://oauth2.googleapis.com/token")!
    static let oauthRevokeEndpoint = URL(string: "https://oauth2.googleapis.com/revoke")!
    static let driveFilesEndpoint = URL(string: "https://www.googleapis.com/drive/v3/files")!
    static let driveUploadEndpoint = URL(string: "https://www.googleapis.com/upload/drive/v3/files?uploadType=resumable")!

    static let oauthScopes = "openid email https://www.googleapis.com/auth/drive.file"
    static let requiredDriveScopeFragment = "drive.file"

    /// Ketul muat naik resumable: 8 MiB
    static let uploadChunkSize = 8 * 1024 * 1024

    /// Bilangan maksimum muat naik serentak
    static let maxConcurrentUploads = 3

    /// Jadual cuba semula automatik: 5s, 15s, 30s, 1m, 2m, 5m, 10m, 15m
    static let retryIntervals: [TimeInterval] = [5, 15, 30, 60, 120, 300, 600, 900]

    /// Perbaharui token jika baki masa kurang daripada 120 saat
    static let tokenRefreshThreshold: TimeInterval = 120

    /// Had rekod dedup fail Sony Mass Storage dalam UserDefaults
    static let maxSonyImportedRecords = 5_000

    /// Saiz maksimum lakaran dalam Caches/Thumbnails (px)
    static let thumbnailMaxPixelSize = 360

    /// Semak sama ada Client ID sebenar telah dimasukkan
    static var isGoogleClientIDConfigured: Bool {
        let trimmed = googleClientID.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty
            && !trimmed.contains("[GOOGLE_CLIENT_ID]")
            && !trimmed.contains("YOUR_GOOGLE_CLIENT_ID")
            && trimmed.hasSuffix(".apps.googleusercontent.com")
    }

    /// Skema redirect ialah Client ID terbalik: com.googleusercontent.apps.<id>
    static var reversedClientIDScheme: String? {
        let trimmed = googleClientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isGoogleClientIDConfigured else { return nil }
        let parts = trimmed.split(separator: ".").reversed()
        let reversed = parts.joined(separator: ".")
        return reversed.isEmpty ? nil : reversed
    }

    /// URI redirect penuh: com.googleusercontent.apps.<id>:/oauth2redirect
    static var oauthRedirectURI: String? {
        guard let scheme = reversedClientIDScheme else { return nil }
        return "\(scheme):/oauth2redirect"
    }
}
