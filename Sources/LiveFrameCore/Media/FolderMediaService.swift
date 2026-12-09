import Foundation
import CoreGraphics
import ImageIO
import AVFoundation

public final class FolderMediaService: Sendable {
    public static let shared = FolderMediaService()

    private static let imageExtensions: Set<String> = [
        "jpg", "jpeg", "png", "heic", "heif", "webp", "tif", "tiff", "gif"
    ]
    private static let videoExtensions: Set<String> = [
        "mov", "mp4", "m4v"
    ]

    public init() {}

    public func scanFolder(at path: String, includeVideos: Bool) -> [MediaItem] {
        let folderURL = URL(fileURLWithPath: path, isDirectory: true)
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: folderURL,
            includingPropertiesForKeys: [.creationDateKey, .contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else {
            return []
        }

        // Index .mov files by lowercase stem so paired Live Photos (IMG_1234.HEIC + IMG_1234.MOV) link cleanly.
        var movByStem: [String: URL] = [:]
        var imageFiles: [URL] = []
        var videoFiles: [URL] = []

        for url in urls {
            let isRegular = (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) ?? false
            guard isRegular else { continue }
            let ext = url.pathExtension.lowercased()
            if Self.imageExtensions.contains(ext) {
                imageFiles.append(url)
            } else if Self.videoExtensions.contains(ext) {
                videoFiles.append(url)
                if ext == "mov" {
                    let stem = url.deletingPathExtension().lastPathComponent.lowercased()
                    movByStem[stem] = url
                }
            }
        }

        var pairedMovURLs: Set<URL> = []
        var items: [MediaItem] = []

        for imgURL in imageFiles {
            let stem = imgURL.deletingPathExtension().lastPathComponent.lowercased()
            let values = try? imgURL.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
            let created = values?.creationDate ?? values?.contentModificationDate

            if let pairedMov = movByStem[stem] {
                pairedMovURLs.insert(pairedMov)
                items.append(MediaItem(
                    id: imgURL.path,
                    kind: .livePhoto,
                    creationDate: created,
                    duration: 3.0,
                    sourceType: .localFolder,
                    fileURL: imgURL,
                    pairedVideoURL: pairedMov
                ))
            } else {
                items.append(MediaItem(
                    id: imgURL.path,
                    kind: .photo,
                    creationDate: created,
                    duration: 0,
                    sourceType: .localFolder,
                    fileURL: imgURL,
                    pairedVideoURL: nil
                ))
            }
        }

        if includeVideos {
            for vidURL in videoFiles where !pairedMovURLs.contains(vidURL) {
                let values = try? vidURL.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
                let created = values?.creationDate ?? values?.contentModificationDate
                items.append(MediaItem(
                    id: vidURL.path,
                    kind: .video,
                    creationDate: created,
                    duration: 0,
                    sourceType: .localFolder,
                    fileURL: vidURL,
                    pairedVideoURL: nil
                ))
            }
        }

        return items.sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
    }

    public func loadThumbnail(for item: MediaItem, maxPixelDimension: CGFloat) async -> CGImage? {
        guard let url = item.fileURL else { return nil }
        if item.kind == .video {
            return await loadVideoFirstFrame(url: url, maxPixelDimension: maxPixelDimension)
        } else {
            return loadDownsampledImage(url: url, maxPixelDimension: maxPixelDimension)
        }
    }

    public func loadDownsampledImage(url: URL, maxPixelDimension: CGFloat) -> CGImage? {
        let sourceOptions: [CFString: Any] = [
            kCGImageSourceShouldCache: false
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary) else {
            return nil
        }
        let maxDim = max(64, Int(maxPixelDimension.rounded()))
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxDim
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary)
    }

    public func loadVideoFirstFrame(url: URL, maxPixelDimension: CGFloat) async -> CGImage? {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxPixelDimension, height: maxPixelDimension)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)

        return await withCheckedContinuation { continuation in
            generator.generateCGImageAsynchronously(for: .zero) { cgImage, _, _ in
                continuation.resume(returning: cgImage)
            }
        }
    }
}
