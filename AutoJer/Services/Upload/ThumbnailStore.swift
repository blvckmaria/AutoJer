import SwiftUI
import UIKit
import ImageIO
import AVFoundation

actor ThumbnailStore {
    static let shared = ThumbnailStore()

    private let fileStore: FileStore
    private let memoryCache = NSCache<NSString, UIImage>()
    private var inFlightTasks: [UUID: Task<UIImage?, Never>] = [:]

    init(fileStore: FileStore = .shared) {
        self.fileStore = fileStore
        self.memoryCache.countLimit = 240
    }

    private func cachedDiskURL(for id: UUID) -> URL {
        fileStore.thumbnailsCacheDirectory.appendingPathComponent("\(id.uuidString).jpg", isDirectory: false)
    }

    func thumbnail(for item: UploadItem) async -> UIImage? {
        let cacheKey = item.id.uuidString as NSString
        if let mem = memoryCache.object(forKey: cacheKey) {
            return mem
        }

        let diskURL = cachedDiskURL(for: item.id)
        if FileManager.default.fileExists(atPath: diskURL.path),
           let data = try? Data(contentsOf: diskURL),
           let diskImage = UIImage(data: data) {
            memoryCache.setObject(diskImage, forKey: cacheKey)
            return diskImage
        }

        if let existingTask = inFlightTasks[item.id] {
            return await existingTask.value
        }

        let sourceURL = fileStore.resolveFileURL(relativePath: item.relativePath)
        let kind = item.kind
        let maxPx = Config.thumbnailMaxPixelSize

        let task = Task<UIImage?, Never> {
            guard FileManager.default.fileExists(atPath: sourceURL.path) else {
                return nil
            }
            let generated: UIImage?
            switch kind {
            case .video:
                generated = await Self.generateVideoThumbnail(url: sourceURL, maxPixelSize: maxPx)
            case .raw:
                generated = Self.generateImageIOThumbnail(url: sourceURL, maxPixelSize: maxPx, preferEmbeddedPreview: true)
            case .jpeg, .heif:
                generated = Self.generateImageIOThumbnail(url: sourceURL, maxPixelSize: maxPx, preferEmbeddedPreview: false)
            }

            if let generated {
                fileStore.ensureBaseDirectoriesExist()
                if let jpegData = generated.jpegData(compressionQuality: 0.82) {
                    try? jpegData.write(to: diskURL, options: [.atomic])
                }
            }
            return generated
        }

        inFlightTasks[item.id] = task
        let image = await task.value
        inFlightTasks[item.id] = nil

        if let image {
            memoryCache.setObject(image, forKey: cacheKey)
        }
        return image
    }

    private static func generateImageIOThumbnail(
        url: URL,
        maxPixelSize: Int,
        preferEmbeddedPreview: Bool
    ) -> UIImage? {
        let sourceOpts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOpts as CFDictionary) else {
            return nil
        }

        if preferEmbeddedPreview {
            let fastOpts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
            ]
            if let cgImg = CGImageSourceCreateThumbnailAtIndex(source, 0, fastOpts as CFDictionary),
               max(cgImg.width, cgImg.height) >= 180 {
                return UIImage(cgImage: cgImg)
            }
        }

        let fullOpts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, fullOpts as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }

    private static func generateVideoThumbnail(url: URL, maxPixelSize: Int) async -> UIImage? {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxPixelSize, height: maxPixelSize)

        let oneSecond = CMTime(seconds: 1.0, preferredTimescale: 600)
        if let (cgImage, _) = try? await generator.image(at: oneSecond) {
            return UIImage(cgImage: cgImage)
        }
        if let (fallbackCG, _) = try? await generator.image(at: .zero) {
            return UIImage(cgImage: fallbackCG)
        }
        return nil
    }
}

struct UploadThumbnailView: View {
    let item: UploadItem
    var cornerRadius: CGFloat = 14

    @State private var image: UIImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(AutoJerTheme.track)

            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .transition(.opacity)
            } else {
                Image(systemName: placeholderIcon)
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(AutoJerTheme.text3)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .task(id: item.id) {
            image = await ThumbnailStore.shared.thumbnail(for: item)
        }
    }

    private var placeholderIcon: String {
        switch item.kind {
        case .video: return "video.fill"
        case .raw: return "camera.aperture"
        case .jpeg, .heif: return "photo"
        }
    }
}
