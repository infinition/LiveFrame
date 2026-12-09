import Foundation
import CoreGraphics

private final class CGImageBox: NSObject {
    let image: CGImage
    let byteCost: Int

    init(image: CGImage) {
        self.image = image
        self.byteCost = image.bytesPerRow * image.height
    }
}

/// Strictly bounded in-memory thumbnail cache and LRU temp disk cache for Live Photo videos.
public final class ThumbnailCache: @unchecked Sendable {
    public static let shared = ThumbnailCache()

    private let cache = NSCache<NSString, CGImageBox>()
    private let lock = NSLock()
    private var trackedKeys: Set<String> = []

    public let liveVideoCacheDirectory: URL
    private let maxDiskCacheBytes: Int64

    public init(
        countLimit: Int = 24,
        totalCostLimit: Int = 32 * 1024 * 1024,
        maxDiskCacheBytes: Int64 = 60 * 1024 * 1024,
        customDiskDirectory: URL? = nil
    ) {
        cache.countLimit = countLimit
        cache.totalCostLimit = totalCostLimit
        self.maxDiskCacheBytes = maxDiskCacheBytes

        if let customDiskDirectory {
            self.liveVideoCacheDirectory = customDiskDirectory
        } else {
            self.liveVideoCacheDirectory = FileManager.default.temporaryDirectory
                .appendingPathComponent("LiveFrameLiveVideoCache", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: liveVideoCacheDirectory, withIntermediateDirectories: true)
    }

    public static func makeKey(itemID: String, pixelSize: CGSize) -> String {
        let w = Int(pixelSize.width.rounded())
        let h = Int(pixelSize.height.rounded())
        return "\(itemID)|\(w)x\(h)"
    }

    public func image(forKey key: String) -> CGImage? {
        cache.object(forKey: key as NSString)?.image
    }

    public func insert(_ image: CGImage, forKey key: String) {
        let box = CGImageBox(image: image)
        cache.setObject(box, forKey: key as NSString, cost: box.byteCost)
        lock.lock()
        trackedKeys.insert(key)
        lock.unlock()
    }

    public func removeAllImages() {
        cache.removeAllObjects()
        lock.lock()
        trackedKeys.removeAll()
        lock.unlock()
    }

    public var approxImageCount: Int {
        lock.lock()
        defer { lock.unlock() }
        // Count keys still resident in NSCache
        var alive = 0
        var dead: [String] = []
        for k in trackedKeys {
            if cache.object(forKey: k as NSString) != nil {
                alive += 1
            } else {
                dead.append(k)
            }
        }
        for k in dead {
            trackedKeys.remove(k)
        }
        return alive
    }

    // MARK: - Live Photo Paired Video Temp Disk Cache

    public func cachedVideoURL(forAssetID assetID: String) -> URL {
        let safeName = assetID
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .replacingOccurrences(of: " ", with: "_")
        return liveVideoCacheDirectory.appendingPathComponent("\(safeName).mov")
    }

    public func touchCachedVideo(at url: URL) {
        try? FileManager.default.setAttributes(
            [.modificationDate: Date()],
            ofItemAtPath: url.path
        )
    }

    public func pruneDiskCacheIfNeeded() {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: liveVideoCacheDirectory,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }

        struct Entry {
            let url: URL
            let size: Int64
            let modified: Date
        }

        var entries: [Entry] = []
        var totalSize: Int64 = 0

        for url in urls {
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let sz = Int64(values?.fileSize ?? 0)
            let mod = values?.contentModificationDate ?? .distantPast
            entries.append(Entry(url: url, size: sz, modified: mod))
            totalSize += sz
        }

        guard totalSize > maxDiskCacheBytes else { return }

        entries.sort { $0.modified < $1.modified }
        for entry in entries {
            guard totalSize > maxDiskCacheBytes else { break }
            try? fm.removeItem(at: entry.url)
            totalSize -= entry.size
        }
    }

    public func diskCacheByteSize() -> Int64 {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: liveVideoCacheDirectory,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }
        var total: Int64 = 0
        for url in urls {
            let sz = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            total += Int64(sz)
        }
        return total
    }

    public func clearDiskCache() {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(at: liveVideoCacheDirectory, includingPropertiesForKeys: nil) else {
            return
        }
        for url in urls {
            try? fm.removeItem(at: url)
        }
    }
}
