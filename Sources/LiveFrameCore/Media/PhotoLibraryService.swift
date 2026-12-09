import Foundation
import CoreGraphics
import AppKit
@preconcurrency import Photos
@preconcurrency import AVFoundation

public struct SendableAVAsset: @unchecked Sendable {
    public let asset: AVAsset
    public init(_ asset: AVAsset) {
        self.asset = asset
    }
}

/// Lazy wrapper around PHFetchResult<PHAsset> that faults only the individual assets actually requested,
/// keeping memory and CPU flat even on 100,000+ item Apple Photos libraries.
public final class SendableFetchResult: @unchecked Sendable {
    public let fetchResult: PHFetchResult<PHAsset>

    public init(_ fetchResult: PHFetchResult<PHAsset>) {
        self.fetchResult = fetchResult
    }

    public var count: Int {
        fetchResult.count
    }

    public func item(at index: Int) -> MediaItem? {
        guard index >= 0, index < fetchResult.count else { return nil }
        let asset = fetchResult.object(at: index)
        let kind: MediaKind
        if asset.mediaType == .video {
            kind = .video
        } else if asset.mediaSubtypes.contains(.photoLive) {
            kind = .livePhoto
        } else {
            kind = .photo
        }
        return MediaItem(
            id: asset.localIdentifier,
            kind: kind,
            creationDate: asset.creationDate,
            duration: asset.duration,
            pixelWidth: asset.pixelWidth,
            pixelHeight: asset.pixelHeight,
            sourceType: .photosAlbum
        )
    }
}

public final class PhotoLibraryService: NSObject, @unchecked Sendable, PHPhotoLibraryChangeObserver {
    public static let shared = PhotoLibraryService()

    public static let recentsPseudoID = "__liveframe_recents__"

    private let imageManager = PHCachingImageManager()
    private let resourceManager = PHAssetResourceManager.default()
    private let lock = NSLock()
    private var changeHandlers: [UUID: @Sendable () -> Void] = [:]
    private var isRegisteredObserver = false

    private override init() {
        super.init()
    }

    public func currentAuthState() -> PhotosAuthState {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        return Self.mapStatus(status)
    }

    public func requestAuthorization() async -> PhotosAuthState {
        let status = await withCheckedContinuation { continuation in
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { newStatus in
                continuation.resume(returning: newStatus)
            }
        }
        let mapped = Self.mapStatus(status)
        if mapped.canReadPhotos {
            registerObserverIfNeeded()
        }
        return mapped
    }

    public func registerObserverIfNeeded() {
        lock.lock()
        defer { lock.unlock() }
        guard !isRegisteredObserver else { return }
        if currentAuthState().canReadPhotos {
            PHPhotoLibrary.shared().register(self)
            isRegisteredObserver = true
        }
    }

    @discardableResult
    public func addChangeObserver(_ handler: @escaping @Sendable () -> Void) -> UUID {
        registerObserverIfNeeded()
        let id = UUID()
        lock.lock()
        changeHandlers[id] = handler
        lock.unlock()
        return id
    }

    public func removeChangeObserver(_ id: UUID) {
        lock.lock()
        changeHandlers.removeValue(forKey: id)
        lock.unlock()
    }

    public func photoLibraryDidChange(_ changeInstance: PHChange) {
        lock.lock()
        let handlers = Array(changeHandlers.values)
        lock.unlock()
        for handler in handlers {
            handler()
        }
    }

    // MARK: - Album Listing

    public func fetchAlbums() -> [AlbumSummary] {
        guard currentAuthState().canReadPhotos else { return [] }
        registerObserverIfNeeded()

        var results: [AlbumSummary] = []

        let countOptions = PHFetchOptions()
        countOptions.wantsIncrementalChangeDetails = false

        // 1. Smart albums of interest
        let smartSubtypes: [PHAssetCollectionSubtype] = [
            .smartAlbumUserLibrary,
            .smartAlbumFavorites,
            .smartAlbumLivePhotos,
            .smartAlbumVideos
        ]
        for subtype in smartSubtypes {
            let fetched = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: subtype, options: nil)
            fetched.enumerateObjects { collection, _, _ in
                let count = PHAsset.fetchAssets(in: collection, options: countOptions).count
                let title = collection.localizedTitle ?? ""
                if !title.isEmpty {
                    results.append(AlbumSummary(
                        id: collection.localIdentifier,
                        title: title,
                        category: .smart,
                        estimatedCount: count
                    ))
                }
            }
        }

        // 2. User albums
        let userAlbums = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil)
        var userList: [AlbumSummary] = []
        userAlbums.enumerateObjects { collection, _, _ in
            let count = PHAsset.fetchAssets(in: collection, options: countOptions).count
            let title = collection.localizedTitle ?? ""
            if !title.isEmpty {
                userList.append(AlbumSummary(
                    id: collection.localIdentifier,
                    title: title,
                    category: .user,
                    estimatedCount: count
                ))
            }
        }
        userList.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        results.append(contentsOf: userList)

        // 3. Shared albums
        let sharedAlbums = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumCloudShared, options: nil)
        var sharedList: [AlbumSummary] = []
        sharedAlbums.enumerateObjects { collection, _, _ in
            let count = PHAsset.fetchAssets(in: collection, options: countOptions).count
            let title = collection.localizedTitle ?? ""
            if !title.isEmpty {
                sharedList.append(AlbumSummary(
                    id: collection.localIdentifier,
                    title: title,
                    category: .shared,
                    estimatedCount: count
                ))
            }
        }
        sharedList.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        results.append(contentsOf: sharedList)

        return results
    }

    // MARK: - Lazy Media Fetch (O(1) Memory)

    public func fetchAssetResult(
        albumIdentifier: String?,
        includeVideos: Bool,
        order: PlaybackOrder
    ) -> SendableFetchResult? {
        guard currentAuthState().canReadPhotos else { return nil }
        registerObserverIfNeeded()

        let options = PHFetchOptions()
        options.wantsIncrementalChangeDetails = false
        if !includeVideos {
            options.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
        } else {
            options.predicate = NSPredicate(
                format: "mediaType == %d OR mediaType == %d",
                PHAssetMediaType.image.rawValue,
                PHAssetMediaType.video.rawValue
            )
        }

        switch order {
        case .newestFirst:
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        case .oldestFirst:
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        case .albumOrder, .shuffle:
            if albumIdentifier == nil || albumIdentifier == Self.recentsPseudoID {
                options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            }
        }

        if let albumID = albumIdentifier, !albumID.isEmpty, albumID != Self.recentsPseudoID {
            let collections = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [albumID], options: nil)
            guard let collection = collections.firstObject else { return nil }
            return SendableFetchResult(PHAsset.fetchAssets(in: collection, options: options))
        } else {
            return SendableFetchResult(PHAsset.fetchAssets(with: options))
        }
    }

    public func fetchSingleItem(assetID: String) -> MediaItem? {
        guard currentAuthState().canReadPhotos else { return nil }
        let fetchOpts = PHFetchOptions()
        fetchOpts.wantsIncrementalChangeDetails = false
        let result = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: fetchOpts)
        guard let asset = result.firstObject else { return nil }
        let kind: MediaKind
        if asset.mediaType == .video {
            kind = .video
        } else if asset.mediaSubtypes.contains(.photoLive) {
            kind = .livePhoto
        } else {
            kind = .photo
        }
        return MediaItem(
            id: asset.localIdentifier,
            kind: kind,
            creationDate: asset.creationDate,
            duration: asset.duration,
            pixelWidth: asset.pixelWidth,
            pixelHeight: asset.pixelHeight,
            sourceType: .photosAlbum
        )
    }

    // MARK: - Thumbnail Decoding (Exact Target Size)

    public func requestThumbnail(
        assetID: String,
        targetPixelSize: CGSize,
        contentMode: PHImageContentMode = .aspectFill
    ) async -> CGImage? {
        guard currentAuthState().canReadPhotos else { return nil }
        let fetchOpts = PHFetchOptions()
        fetchOpts.wantsIncrementalChangeDetails = false
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: fetchOpts)
        guard let asset = assets.firstObject else { return nil }

        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .exact
        options.isNetworkAccessAllowed = true
        options.isSynchronous = false

        return await withCheckedContinuation { continuation in
            var resumed = false
            self.imageManager.requestImage(
                for: asset,
                targetSize: targetPixelSize,
                contentMode: contentMode,
                options: options
            ) { nsImage, info in
                let isDegraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                let isCancelled = (info?[PHImageCancelledKey] as? Bool) ?? false
                let hasError = info?[PHImageErrorKey] != nil
                if isDegraded && !isCancelled && !hasError {
                    return
                }
                guard !resumed else { return }
                resumed = true
                let cgImage = nsImage?.cgImage(forProposedRect: nil, context: nil, hints: nil)
                continuation.resume(returning: cgImage)
            }
        }
    }

    // MARK: - Live Photo Paired Video & Regular Video Loading (On-Demand Only)

    public func loadPlayableAsset(for item: MediaItem) async -> SendableAVAsset? {
        if item.sourceType == .localFolder {
            if item.kind == .livePhoto, let paired = item.pairedVideoURL {
                return SendableAVAsset(AVURLAsset(url: paired))
            }
            if item.kind == .video, let url = item.fileURL {
                return SendableAVAsset(AVURLAsset(url: url))
            }
            return nil
        }

        guard currentAuthState().canReadPhotos else { return nil }
        let fetchOpts = PHFetchOptions()
        fetchOpts.wantsIncrementalChangeDetails = false
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: [item.id], options: fetchOpts)
        guard let asset = assets.firstObject else { return nil }

        switch item.kind {
        case .photo:
            return nil
        case .video:
            return await requestVideoAVAsset(asset: asset)
        case .livePhoto:
            if let url = await exportOrFetchLivePhotoVideoURL(asset: asset) {
                return SendableAVAsset(AVURLAsset(url: url))
            }
            return nil
        }
    }

    private func requestVideoAVAsset(asset: PHAsset) async -> SendableAVAsset? {
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .automatic

        return await withCheckedContinuation { continuation in
            var resumed = false
            self.imageManager.requestAVAsset(forVideo: asset, options: options) { avAsset, _, _ in
                guard !resumed else { return }
                resumed = true
                continuation.resume(returning: avAsset.map(SendableAVAsset.init))
            }
        }
    }

    private func exportOrFetchLivePhotoVideoURL(asset: PHAsset) async -> URL? {
        let cache = ThumbnailCache.shared
        let destURL = cache.cachedVideoURL(forAssetID: asset.localIdentifier)

        if FileManager.default.fileExists(atPath: destURL.path) {
            cache.touchCachedVideo(at: destURL)
            return destURL
        }

        let resources = PHAssetResource.assetResources(for: asset)
        // Prefer edited paired video if present, otherwise original paired video
        let videoResource = resources.first(where: { $0.type == .fullSizePairedVideo })
            ?? resources.first(where: { $0.type == .pairedVideo })

        guard let resource = videoResource else { return nil }

        let tempURL = destURL.appendingPathExtension("tmp-\(UUID().uuidString)")
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true

        let success: Bool = await withCheckedContinuation { continuation in
            self.resourceManager.writeData(for: resource, toFile: tempURL, options: options) { error in
                continuation.resume(returning: error == nil)
            }
        }

        guard success else {
            try? FileManager.default.removeItem(at: tempURL)
            return nil
        }

        do {
            if FileManager.default.fileExists(atPath: destURL.path) {
                try? FileManager.default.removeItem(at: tempURL)
            } else {
                try FileManager.default.moveItem(at: tempURL, to: destURL)
            }
            cache.pruneDiskCacheIfNeeded()
            return destURL
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
            return nil
        }
    }

    public func openInPhotos(assetID: String?) {
        guard let assetID, !assetID.isEmpty else {
            openPhotosApp()
            return
        }

        // Keep only safe characters expected in PHAsset localIdentifier (UUID/L0/001)
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-/_"))
        let sanitized = assetID.unicodeScalars.filter { allowed.contains($0) }
        let safeID = String(String.UnicodeScalarView(sanitized))

        guard !safeID.isEmpty else {
            openPhotosApp()
            return
        }

        let source = """
        tell application id "com.apple.Photos"
            activate
            spotlight media item id "\(safeID)"
        end tell
        """

        Task.detached(priority: .userInitiated) {
            var errorInfo: NSDictionary?
            let script = NSAppleScript(source: source)
            script?.executeAndReturnError(&errorInfo)
            if errorInfo != nil {
                await MainActor.run {
                    self.openPhotosApp()
                }
            }
        }
    }

    public func openPhotosApp() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Photos") {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    private static func mapStatus(_ status: PHAuthorizationStatus) -> PhotosAuthState {
        switch status {
        case .notDetermined: return .notDetermined
        case .restricted: return .restricted
        case .denied: return .denied
        case .authorized: return .authorized
        case .limited: return .limited
        @unknown default: return .denied
        }
    }
}
