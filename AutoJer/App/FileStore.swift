import Foundation

final class FileStore: @unchecked Sendable {
    static let shared = FileStore()

    private static let photoCounterKey = "autojer.filestore.photoSequence"
    private static let videoCounterKey = "autojer.filestore.videoSequence"

    private let counterLock = NSLock()

    init() {
        ensureBaseDirectoriesExist()
    }

    var documentsDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    var autoJerRootDirectory: URL {
        documentsDirectory.appendingPathComponent("AutoJer", isDirectory: true)
    }

    var applicationSupportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("AutoJer", isDirectory: true)
    }

    var queueFileURL: URL {
        applicationSupportDirectory.appendingPathComponent("queue.json", isDirectory: false)
    }

    var thumbnailsCacheDirectory: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return caches.appendingPathComponent("Thumbnails", isDirectory: true)
    }

    func ensureBaseDirectoriesExist() {
        let fm = FileManager.default
        for dir in [autoJerRootDirectory, applicationSupportDirectory, thumbnailsCacheDirectory] {
            if !fm.fileExists(atPath: dir.path) {
                try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            }
        }
        let infoFile = autoJerRootDirectory.appendingPathComponent("BACA_SAYA.txt", isDirectory: false)
        if !fm.fileExists(atPath: infoFile.path) {
            let note = "Folder ini menyimpan salinan setempat gambar dan video AutoJer mengikut tarikh (yyyy-MM-dd).\n"
            try? note.data(using: .utf8)?.write(to: infoFile, options: [.atomic])
        }
    }

    /// Format tarikh folder yang selamat merentas kalendar & tetapan jam 12/24: yyyy-MM-dd
    static func dayFolderName(for date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    /// Format nama folder sesi: yyyy-MM-dd HH.mm
    static func sessionFolderName(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd HH.mm"
        return formatter.string(from: date)
    }

    /// Direktori Documents/AutoJer/<yyyy-MM-dd>/
    func dayDirectory(for date: Date = Date()) throws -> URL {
        let folderName = Self.dayFolderName(for: date)
        let dir = autoJerRootDirectory.appendingPathComponent(folderName, isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    /// Tukar URL mutlak di bawah Documents/ kepada laluan relatif yang kekal sah antara kemas kini app.
    func relativePathInDocuments(for fileURL: URL) -> String {
        let docsPath = documentsDirectory.standardizedFileURL.path
        let targetPath = fileURL.standardizedFileURL.path
        if targetPath.hasPrefix(docsPath + "/") {
            return String(targetPath.dropFirst(docsPath.count + 1))
        }
        return "AutoJer/\(Self.dayFolderName())/\(fileURL.lastPathComponent)"
    }

    /// Bina semula URL penuh daripada laluan relatif di bawah Documents/.
    func resolveFileURL(relativePath: String) -> URL {
        documentsDirectory.appendingPathComponent(relativePath, isDirectory: false)
    }

    /// Jana URL sasaran tanpa pertembungan nama supaya tiada fail sedia ada ditindih.
    func uniqueDestinationURL(preferredFileName: String, date: Date = Date()) throws -> URL {
        let dir = try dayDirectory(for: date)
        let sanitized = sanitizeFileName(preferredFileName)
        let nsName = sanitized as NSString
        let ext = nsName.pathExtension
        let stem = nsName.deletingPathExtension

        var candidate = dir.appendingPathComponent(sanitized, isDirectory: false)
        var suffix = 1
        while FileManager.default.fileExists(atPath: candidate.path) {
            let nextName = ext.isEmpty ? "\(stem)_\(suffix)" : "\(stem)_\(suffix).\(ext)"
            candidate = dir.appendingPathComponent(nextName, isDirectory: false)
            suffix += 1
        }
        return candidate
    }

    /// Simpan Data terus secara atomik ke Documents/AutoJer/<yyyy-MM-dd>/ dan pulangkan URL + saiz.
    func saveIncomingData(_ data: Data, preferredFileName: String, date: Date = Date()) throws -> (url: URL, relativePath: String, byteSize: Int64) {
        let destination = try uniqueDestinationURL(preferredFileName: preferredFileName, date: date)
        try data.write(to: destination, options: [.atomic])
        let rel = relativePathInDocuments(for: destination)
        return (destination, rel, Int64(data.count))
    }

    /// Sediakan URL foto kamera peranti seterusnya: IMG_0001.JPG atau IMG_0001.HEIC
    func nextDevicePhotoDestination(format: DevicePhotoFormat, date: Date = Date()) throws -> URL {
        counterLock.lock()
        defer { counterLock.unlock() }

        let dir = try dayDirectory(for: date)
        var seq = UserDefaults.standard.integer(forKey: Self.photoCounterKey)
        repeat {
            seq += 1
            let name = String(format: "IMG_%04d.%@", seq, format.fileExtension)
            let url = dir.appendingPathComponent(name, isDirectory: false)
            if !FileManager.default.fileExists(atPath: url.path) {
                UserDefaults.standard.set(seq, forKey: Self.photoCounterKey)
                return url
            }
        } while true
    }

    /// Sediakan URL video kamera peranti seterusnya: VID_0001.MOV
    func nextDeviceVideoDestination(date: Date = Date()) throws -> URL {
        counterLock.lock()
        defer { counterLock.unlock() }

        let dir = try dayDirectory(for: date)
        var seq = UserDefaults.standard.integer(forKey: Self.videoCounterKey)
        repeat {
            seq += 1
            let name = String(format: "VID_%04d.MOV", seq)
            let url = dir.appendingPathComponent(name, isDirectory: false)
            if !FileManager.default.fileExists(atPath: url.path) {
                UserDefaults.standard.set(seq, forKey: Self.videoCounterKey)
                return url
            }
        } while true
    }

    func fileSize(at url: URL) -> Int64 {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? NSNumber else {
            return 0
        }
        return size.int64Value
    }

    func deleteLocalFileIfPresent(relativePath: String) {
        let url = resolveFileURL(relativePath: relativePath)
        if FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func sanitizeFileName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let invalid = CharacterSet(charactersIn: "/:\\?%*|\"<>")
        let cleaned = trimmed.components(separatedBy: invalid).joined(separator: "_")
        return cleaned.isEmpty ? "FILE_\(Int(Date().timeIntervalSince1970)).DAT" : cleaned
    }
}
