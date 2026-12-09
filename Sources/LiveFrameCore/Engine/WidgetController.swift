import Foundation
import AppKit
import Combine
@preconcurrency import AVFoundation
import Photos

@MainActor
public protocol WidgetControllerDelegate: AnyObject {
    func widgetController(_ controller: WidgetController, didUpdateConfig config: WidgetConfig)
    func widgetControllerDidRequestEdit(_ controller: WidgetController)
    func widgetControllerDidRequestAddWidget(_ controller: WidgetController)
    func widgetControllerDidRequestRemove(_ controller: WidgetController)
    func widgetControllerDidRequestPhotosPermission(_ controller: WidgetController)
    func widgetControllerResourceStateDidChange(_ controller: WidgetController)
}

@MainActor
public final class WidgetController: NSObject, DesktopWidgetViewDelegate {
    public private(set) var config: WidgetConfig
    public weak var delegate: WidgetControllerDelegate?

    public let window: DesktopWidgetWindow
    public let widgetView: DesktopWidgetView

    private struct MirrorHost {
        let displayID: UInt32
        let window: DesktopWidgetWindow
        let view: DesktopWidgetView
    }

    private var appSettings: AppSettings
    private var folderPlaylist = MediaPlaylist()
    private var photoFetchResult: SendableFetchResult?
    private var photoIndexPlaylist = LazyIndexPlaylist()
    private var pinnedItemCache: MediaItem?
    private var isHiddenForDisconnectedDisplay: Bool = false
    private var mirrors: [MirrorHost] = []
    private weak var hoveredView: DesktopWidgetView?
    private var isHovered: Bool = false
    private var isOccluded: Bool = false

    private var rotationTimer: Timer?
    private var hoverDwellTask: Task<Void, Never>?
    private var imageLoadTask: Task<Void, Never>?
    private var zoomResLoadTask: Task<Void, Never>?
    private var prefetchTask: Task<Void, Never>?
    private var videoLoadTask: Task<Void, Never>?
    private var mediaReloadTask: Task<Void, Never>?

    private var activePlayer: AVQueuePlayer?
    private var activeLooper: AVPlayerLooper?
    private var lightbox: LightboxPreviewController?
    private var occlusionObserver: NSObjectProtocol?
    private var screenChangeObserver: NSObjectProtocol?

    public var hasActiveVideoPlayer: Bool {
        activePlayer != nil
    }

    public var itemCount: Int {
        switch config.sourceType {
        case .photosAlbum:
            return photoIndexPlaylist.count
        case .localFolder:
            return folderPlaylist.count
        }
    }

    private var hiddenSet: Set<String> {
        Set(config.hiddenItemIDs)
    }

    private var currentItem: MediaItem? {
        if let pinnedID = config.pinnedItemID, !hiddenSet.contains(pinnedID) {
            if let cached = pinnedItemCache, cached.id == pinnedID {
                return cached
            }
            switch config.sourceType {
            case .photosAlbum:
                if let resolved = PhotoLibraryService.shared.fetchSingleItem(assetID: pinnedID) {
                    pinnedItemCache = resolved
                    return resolved
                }
            case .localFolder:
                if let found = folderPlaylist.allOrderedItems().first(where: { $0.id == pinnedID }) {
                    pinnedItemCache = found
                    return found
                }
            }
        }
        switch config.sourceType {
        case .photosAlbum:
            guard let idx = photoIndexPlaylist.currentSourceIndex else { return nil }
            return photoFetchResult?.item(at: idx)
        case .localFolder:
            return folderPlaylist.currentItem
        }
    }

    private var nextPreviewItem: MediaItem? {
        switch config.sourceType {
        case .photosAlbum:
            guard let idx = photoIndexPlaylist.nextSourceIndex else { return nil }
            return photoFetchResult?.item(at: idx)
        case .localFolder:
            return folderPlaylist.nextPreviewItem
        }
    }

    private var previousPreviewItem: MediaItem? {
        switch config.sourceType {
        case .photosAlbum:
            guard let idx = photoIndexPlaylist.previousSourceIndex else { return nil }
            return photoFetchResult?.item(at: idx)
        case .localFolder:
            return folderPlaylist.previousPreviewItem
        }
    }

    public init(config: WidgetConfig, index: Int, appSettings: AppSettings) {
        self.config = config
        self.appSettings = appSettings

        let size = config.baseDimensions
        let assignedScreen = DesktopWidgetWindow.screen(forDisplayID: config.displayID)
        let targetScreen = assignedScreen ?? NSScreen.main
        let origin: NSPoint
        if let assigned = assignedScreen, let rel = config.relativePosition {
            origin = DesktopWidgetWindow.absoluteOrigin(from: rel, on: assigned, size: size)
        } else if let saved = config.position {
            origin = DesktopWidgetWindow.clampOrigin(saved.cgPoint, size: size, screen: targetScreen)
        } else {
            origin = DesktopWidgetWindow.defaultOrigin(for: config.size, index: index, screen: targetScreen)
        }

        if config.displayID != nil && assignedScreen == nil && config.hideWhenDisplayDisconnected {
            self.isHiddenForDisconnectedDisplay = true
        }

        let rect = NSRect(origin: origin, size: size)
        self.window = DesktopWidgetWindow(contentRect: rect)
        self.window.applySpaceBehavior(config.spaceBehavior)
        self.widgetView = DesktopWidgetView(frame: NSRect(origin: .zero, size: size), config: config)
        super.init()

        self.widgetView.delegate = self
        self.window.contentView = self.widgetView
        self.widgetView.setDesktopActive(PowerMonitor.shared.isDesktopActive)

        installWindowObservers()
        syncMirrors()
        applyVisibility()
        reloadMedia(preserveCurrent: false)
    }

    private func removeWindowObservers() {
        if let obs = occlusionObserver {
            NotificationCenter.default.removeObserver(obs)
            occlusionObserver = nil
        }
        if let obs = screenChangeObserver {
            NotificationCenter.default.removeObserver(obs)
            screenChangeObserver = nil
        }
    }

    private func installWindowObservers() {
        occlusionObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let visible = self.window.occlusionState.contains(.visible)
                self.isOccluded = !visible
                if self.isOccluded {
                    self.stopHoverPlayback(animated: false)
                }
                self.rescheduleRotationTimer()
            }
        }

        screenChangeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.reconcileDisplayPlacement()
            }
        }
    }

    private func allViews() -> [DesktopWidgetView] {
        [widgetView] + mirrors.map(\.view)
    }

    private func allWindows() -> [DesktopWidgetWindow] {
        [window] + mirrors.map(\.window)
    }

    private func tearDownMirrors() {
        for m in mirrors {
            m.view.detachVideoPlayer(animated: false)
            m.window.orderOut(nil)
            m.window.close()
        }
        mirrors.removeAll()
    }

    private func syncMirrors() {
        guard config.displayScope == .allDisplays else {
            tearDownMirrors()
            return
        }

        let primaryScreen = window.screen ?? NSScreen.main
        let primaryID = primaryScreen.flatMap { DesktopWidgetWindow.displayID(for: $0) }
        let secondaryDisplays = DesktopWidgetWindow.connectedDisplays().filter { $0.id != primaryID }
        let secondaryIDs = Set(secondaryDisplays.map(\.id))

        // Remove mirrors for disconnected displays
        mirrors.removeAll { host in
            if !secondaryIDs.contains(host.displayID) {
                host.view.detachVideoPlayer(animated: false)
                host.window.orderOut(nil)
                host.window.close()
                return true
            }
            return false
        }

        let currentSize = window.frame.size
        let relOrigin: WidgetPosition
        if let rel = config.relativePosition {
            relOrigin = rel
        } else if let primary = primaryScreen {
            relOrigin = DesktopWidgetWindow.relativeOrigin(of: window.frame.origin, on: primary)
        } else {
            relOrigin = WidgetPosition(x: 40, y: 40)
        }

        for display in secondaryDisplays {
            let targetOrigin = DesktopWidgetWindow.absoluteOrigin(from: relOrigin, on: display.screen, size: currentSize)
            if let existing = mirrors.first(where: { $0.displayID == display.id }) {
                existing.window.applySpaceBehavior(config.spaceBehavior)
                existing.window.setFrame(NSRect(origin: targetOrigin, size: currentSize), display: true, animate: false)
                existing.window.invalidateShadow()
                existing.view.applyConfig(config)
            } else {
                let win = DesktopWidgetWindow(contentRect: NSRect(origin: targetOrigin, size: currentSize))
                win.applySpaceBehavior(config.spaceBehavior)
                let view = DesktopWidgetView(frame: NSRect(origin: .zero, size: currentSize), config: config)
                view.delegate = self
                view.setDesktopActive(PowerMonitor.shared.isDesktopActive)
                win.contentView = view
                if let img = widgetView.currentDisplayedImage, let item = currentItem {
                    view.displayImage(img, item: item, hasMultipleItems: itemCount > 1, transition: .instant, slideDirection: nil)
                }
                mirrors.append(MirrorHost(displayID: display.id, window: win, view: view))
            }
        }
    }

    private func reconcileDisplayPlacement() {
        let size = window.frame.size
        if config.displayScope == .singleDisplay, let targetID = config.displayID {
            if let assigned = DesktopWidgetWindow.screen(forDisplayID: targetID) {
                isHiddenForDisconnectedDisplay = false
                let targetOrigin: NSPoint
                if let rel = config.relativePosition {
                    targetOrigin = DesktopWidgetWindow.absoluteOrigin(from: rel, on: assigned, size: size)
                } else {
                    targetOrigin = DesktopWidgetWindow.clampOrigin(window.frame.origin, size: size, screen: assigned)
                }
                window.setFrameOrigin(targetOrigin)
                syncMirrors()
                applyVisibility()
                return
            } else {
                if config.hideWhenDisplayDisconnected {
                    isHiddenForDisconnectedDisplay = true
                    syncMirrors()
                    applyVisibility()
                    return
                }
                isHiddenForDisconnectedDisplay = false
                let fallback = DesktopWidgetWindow.clampOrigin(window.frame.origin, size: size, screen: NSScreen.main)
                window.setFrameOrigin(fallback)
                syncMirrors()
                applyVisibility()
                return
            }
        }

        isHiddenForDisconnectedDisplay = false
        let clamped = DesktopWidgetWindow.clampOrigin(
            window.frame.origin,
            size: size,
            screen: window.screen ?? NSScreen.main
        )
        window.setFrameOrigin(clamped)
        syncMirrors()
        applyVisibility()
    }

    // MARK: - Configuration & State Sync

    public func updateAppSettings(_ newSettings: AppSettings) {
        self.appSettings = newSettings
        if !canPlayHoverVideoUnderCurrentPowerPolicy() {
            stopHoverPlayback(animated: true)
        }
        rescheduleRotationTimer()
    }

    public func handlePowerOrDesktopStateChange() {
        for v in allViews() {
            v.setDesktopActive(PowerMonitor.shared.isDesktopActive)
        }
        if PowerMonitor.shared.isSuspended {
            lightbox?.dismiss(animated: false)
        }
        if PowerMonitor.shared.isSuspended || !canPlayHoverVideoUnderCurrentPowerPolicy() {
            stopHoverPlayback(animated: false)
        }
        rescheduleRotationTimer()
    }

    public func refreshLocalization() {
        for v in allViews() {
            v.refreshLocalizedLabels()
        }
    }

    public func updateConfig(_ newConfig: WidgetConfig) {
        let oldConfig = self.config
        self.config = newConfig

        let frameLayoutChanged = oldConfig.size != newConfig.size
            || oldConfig.customWidth != newConfig.customWidth
            || oldConfig.customHeight != newConfig.customHeight
            || oldConfig.adaptToImageAspectRatio != newConfig.adaptToImageAspectRatio
            || oldConfig.adaptiveAnchorCorner != newConfig.adaptiveAnchorCorner

        if frameLayoutChanged {
            let targetSize = newConfig.resolvedDimensions(forImagePixelSize: currentItem?.pixelSize)
            window.applyFrameSize(
                targetSize,
                anchor: newConfig.adaptToImageAspectRatio ? newConfig.adaptiveAnchorCorner : nil,
                animated: false
            )
            self.config.position = WidgetPosition(x: window.frame.origin.x, y: window.frame.origin.y)
        }

        if oldConfig.spaceBehavior != newConfig.spaceBehavior {
            for win in allWindows() {
                win.applySpaceBehavior(newConfig.spaceBehavior)
            }
        }

        let displayChanged = oldConfig.displayScope != newConfig.displayScope
            || oldConfig.displayID != newConfig.displayID
            || oldConfig.hideWhenDisplayDisconnected != newConfig.hideWhenDisplayDisconnected

        if displayChanged {
            if newConfig.displayScope == .singleDisplay,
               let newDisplayID = newConfig.displayID,
               let targetScreen = DesktopWidgetWindow.screen(forDisplayID: newDisplayID),
               oldConfig.displayID != newConfig.displayID {
                let targetOrigin = DesktopWidgetWindow.defaultOrigin(for: newConfig.size, index: 0, screen: targetScreen)
                window.setFrameOrigin(targetOrigin)
                self.config.position = WidgetPosition(x: targetOrigin.x, y: targetOrigin.y)
                self.config.relativePosition = DesktopWidgetWindow.relativeOrigin(of: targetOrigin, on: targetScreen)
            }
            reconcileDisplayPlacement()
        } else if frameLayoutChanged {
            syncMirrors()
        }

        if oldConfig.pinnedItemID != newConfig.pinnedItemID {
            pinnedItemCache = nil
            if newConfig.pinnedItemID == nil {
                showCurrentItem(transition: .crossfade, slideDirection: nil)
            }
        }

        let hiddenChanged = oldConfig.hiddenItemIDs != newConfig.hiddenItemIDs

        for v in allViews() {
            v.applyConfig(newConfig)
        }
        applyVisibility()

        if let player = activePlayer {
            player.isMuted = !newConfig.playAudioOnHover
        }

        let sourceChanged = oldConfig.sourceType != newConfig.sourceType
            || oldConfig.albumIdentifier != newConfig.albumIdentifier
            || oldConfig.folderPath != newConfig.folderPath
            || oldConfig.includeVideos != newConfig.includeVideos
            || oldConfig.playbackOrder != newConfig.playbackOrder
            || hiddenChanged

        let sizeChanged = frameLayoutChanged || oldConfig.fillMode != newConfig.fillMode

        if sourceChanged {
            stopHoverPlayback(animated: false)
            reloadMedia(preserveCurrent: oldConfig.sourceType == newConfig.sourceType
                && oldConfig.albumIdentifier == newConfig.albumIdentifier
                && oldConfig.folderPath == newConfig.folderPath)
        } else if sizeChanged {
            showCurrentItem(transition: .instant, slideDirection: nil)
        }

        if !newConfig.playLivePhotosOnHover && currentItem?.kind == .livePhoto {
            stopHoverPlayback(animated: true)
        }
        if !newConfig.playVideosOnHover && currentItem?.kind == .video {
            stopHoverPlayback(animated: true)
        }

        rescheduleRotationTimer()
    }

    public func resetPosition(index: Int) {
        let origin = DesktopWidgetWindow.defaultOrigin(for: config.size, index: index, screen: NSScreen.main)
        window.setFrameOrigin(origin)
        config.position = WidgetPosition(x: origin.x, y: origin.y)
        delegate?.widgetController(self, didUpdateConfig: config)
    }

    public func tearDown() {
        removeWindowObservers()
        invalidateRotationTimer()
        lightbox?.dismiss(animated: false)
        lightbox = nil
        stopHoverPlayback(animated: false)
        tearDownMirrors()
        mediaReloadTask?.cancel()
        imageLoadTask?.cancel()
        zoomResLoadTask?.cancel()
        prefetchTask?.cancel()
        window.orderOut(nil)
        window.close()
    }

    private func applyVisibility() {
        let shouldShow = config.isVisible && !isHiddenForDisconnectedDisplay
        if shouldShow {
            for win in allWindows() {
                win.orderFront(nil)
            }
        } else {
            stopHoverPlayback(animated: false)
            for win in allWindows() {
                win.orderOut(nil)
            }
        }
        rescheduleRotationTimer()
    }

    // MARK: - Media Loading & Playlist

    public func reloadMedia(preserveCurrent: Bool) {
        mediaReloadTask?.cancel()

        switch config.sourceType {
        case .photosAlbum:
            let auth = PhotoLibraryService.shared.currentAuthState()
            guard auth.canReadPhotos else {
                photoFetchResult = nil
                photoIndexPlaylist.configure(count: 0, shuffled: false)
                widgetView.setPlaceholder(.needsPhotosPermission)
                rescheduleRotationTimer()
                return
            }
            let albumID = config.albumIdentifier
            let includeVideos = config.includeVideos
            let order = config.playbackOrder
            let previousSourceIndex = preserveCurrent ? photoIndexPlaylist.currentSourceIndex : nil

            mediaReloadTask = Task.detached(priority: .utility) { [weak self] in
                let result = PhotoLibraryService.shared.fetchAssetResult(
                    albumIdentifier: albumID,
                    includeVideos: includeVideos,
                    order: order
                )
                guard !Task.isCancelled else { return }
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.applyLoadedPhotoResult(result, order: order, preserveSourceIndex: previousSourceIndex)
                }
            }

        case .localFolder:
            guard let path = config.folderPath, !path.isEmpty else {
                folderPlaylist.update(items: [], order: config.playbackOrder)
                widgetView.setPlaceholder(.emptySelection)
                rescheduleRotationTimer()
                return
            }
            let includeVideos = config.includeVideos
            let order = config.playbackOrder
            let previousID = preserveCurrent ? folderPlaylist.currentItem?.id : nil

            mediaReloadTask = Task.detached(priority: .utility) { [weak self] in
                let items = FolderMediaService.shared.scanFolder(at: path, includeVideos: includeVideos)
                guard !Task.isCancelled else { return }
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.applyLoadedFolderItems(items, order: order, preserveID: previousID)
                }
            }
        }
    }

    private func applyLoadedPhotoResult(_ result: SendableFetchResult?, order: PlaybackOrder, preserveSourceIndex: Int?) {
        self.photoFetchResult = result
        let total = result?.count ?? 0
        photoIndexPlaylist.configure(
            count: total,
            shuffled: (order == .shuffle),
            preserveSourceIndex: preserveSourceIndex
        )
        if total == 0 {
            widgetView.setPlaceholder(.noMediaFound)
            rescheduleRotationTimer()
            return
        }
        if config.pinnedItemID == nil, !skipHiddenPhoto(forward: true) {
            widgetView.setPlaceholder(.noMediaFound)
            rescheduleRotationTimer()
            return
        }
        showCurrentItem(transition: .crossfade, slideDirection: nil)
        rescheduleRotationTimer()
    }

    private func applyLoadedFolderItems(_ items: [MediaItem], order: PlaybackOrder, preserveID: String?) {
        let excluded = hiddenSet
        let visibleItems = items.filter { !excluded.contains($0.id) }
        folderPlaylist.update(items: visibleItems, order: order, preserveCurrentID: preserveID)
        if folderPlaylist.isEmpty {
            widgetView.setPlaceholder(.noMediaFound)
            rescheduleRotationTimer()
            return
        }
        showCurrentItem(transition: .crossfade, slideDirection: nil)
        rescheduleRotationTimer()
    }

    /// Advances or retreats `photoIndexPlaylist` until it points to a non-hidden asset.
    /// Returns false if every checked asset is hidden.
    private func skipHiddenPhoto(forward: Bool) -> Bool {
        let excluded = hiddenSet
        guard !excluded.isEmpty, let result = photoFetchResult, result.count > 0 else { return true }
        let maxChecks = min(result.count, 500)
        for _ in 0..<maxChecks {
            if let idx = photoIndexPlaylist.currentSourceIndex,
               let item = result.item(at: idx),
               !excluded.contains(item.id) {
                return true
            }
            if forward {
                _ = photoIndexPlaylist.advance()
            } else {
                _ = photoIndexPlaylist.retreat()
            }
        }
        return false
    }

    public func advancePhoto(viaSwipe: Bool = false) {
        guard itemCount > 1 || config.pinnedItemID != nil else { return }
        if config.pinnedItemID != nil {
            config.pinnedItemID = nil
            config.pinnedZoomScale = nil
            config.pinnedZoomOffsetX = nil
            config.pinnedZoomOffsetY = nil
            pinnedItemCache = nil
            delegate?.widgetController(self, didUpdateConfig: config)
        }
        zoomResLoadTask?.cancel()
        for v in allViews() {
            v.resetZoom(animated: false)
        }
        stopHoverPlayback(animated: false)
        switch config.sourceType {
        case .photosAlbum:
            _ = photoIndexPlaylist.advance()
            guard skipHiddenPhoto(forward: true) else {
                widgetView.setPlaceholder(.noMediaFound)
                return
            }
        case .localFolder:
            _ = folderPlaylist.advance()
        }
        let style: TransitionStyle = viaSwipe ? .slide : config.transitionStyle
        showCurrentItem(transition: style, slideDirection: .next)
        rescheduleRotationTimer()
        if isHovered {
            scheduleHoverPlayback()
        }
    }

    public func previousPhoto(viaSwipe: Bool = false) {
        guard itemCount > 1 || config.pinnedItemID != nil else { return }
        if config.pinnedItemID != nil {
            config.pinnedItemID = nil
            config.pinnedZoomScale = nil
            config.pinnedZoomOffsetX = nil
            config.pinnedZoomOffsetY = nil
            pinnedItemCache = nil
            delegate?.widgetController(self, didUpdateConfig: config)
        }
        zoomResLoadTask?.cancel()
        for v in allViews() {
            v.resetZoom(animated: false)
        }
        stopHoverPlayback(animated: false)
        switch config.sourceType {
        case .photosAlbum:
            _ = photoIndexPlaylist.retreat()
            guard skipHiddenPhoto(forward: false) else {
                widgetView.setPlaceholder(.noMediaFound)
                return
            }
        case .localFolder:
            _ = folderPlaylist.retreat()
        }
        let style: TransitionStyle = viaSwipe ? .slide : config.transitionStyle
        showCurrentItem(transition: style, slideDirection: .previous)
        rescheduleRotationTimer()
        if isHovered {
            scheduleHoverPlayback()
        }
    }

    private func targetPixelSize(for item: MediaItem? = nil) -> CGSize {
        let scale = window.backingScaleFactor
        let dims = config.resolvedDimensions(forImagePixelSize: item?.pixelSize)
        return CGSize(width: dims.width * scale, height: dims.height * scale)
    }

    private func adaptWindowFrameIfNeeded(forImagePixelSize imageSize: CGSize?, animated: Bool) {
        guard config.adaptToImageAspectRatio else { return }
        let target = config.resolvedDimensions(forImagePixelSize: imageSize)
        for win in allWindows() {
            win.applyFrameSize(target, anchor: config.adaptiveAnchorCorner, animated: animated)
        }
    }

    private func displayOnAllViews(
        _ image: CGImage,
        item: MediaItem,
        hasMultipleItems: Bool,
        transition: TransitionStyle,
        slideDirection: SwipeDirection?
    ) {
        for v in allViews() {
            v.displayImage(
                image,
                item: item,
                hasMultipleItems: hasMultipleItems,
                transition: transition,
                slideDirection: slideDirection
            )
        }
        // Restore persisted zoom if this is the pinned photo
        if let pinnedID = config.pinnedItemID,
           pinnedID == item.id,
           let savedScale = config.pinnedZoomScale,
           savedScale > 1.01 {
            let restored = ZoomState(
                scale: CGFloat(savedScale),
                offset: CGPoint(
                    x: CGFloat(config.pinnedZoomOffsetX ?? 0),
                    y: CGFloat(config.pinnedZoomOffsetY ?? 0)
                )
            )
            for v in allViews() {
                v.applyZoomState(restored, animated: false)
            }
            if restored.scale > 1.35 {
                requestSharperImageForZoom(item: item, scale: restored.scale)
            }
        }
    }

    private func requestSharperImageForZoom(item: MediaItem, scale: CGFloat) {
        zoomResLoadTask?.cancel()
        let basePixels = targetPixelSize(for: item)
        let multiplier = min(max(scale, 1.0), 3.0)
        let sharpSize = CGSize(
            width: min(basePixels.width * multiplier, 2400),
            height: min(basePixels.height * multiplier, 2400)
        )
        let fillMode = config.fillMode
        let hasMultiple = itemCount > 1

        zoomResLoadTask = Task { [weak self] in
            let sharpImg = await Self.loadImage(for: item, pixelSize: sharpSize, fillMode: fillMode)
            guard !Task.isCancelled, let self, let sharpImg, self.currentItem?.id == item.id else { return }
            guard self.widgetView.zoomState.isZoomed else { return }
            for v in self.allViews() {
                v.displayImage(sharpImg, item: item, hasMultipleItems: hasMultiple, transition: .instant, slideDirection: nil)
            }
        }
    }

    private func showCurrentItem(transition: TransitionStyle, slideDirection: SwipeDirection?) {
        guard let item = currentItem else { return }

        if let knownSize = item.pixelSize {
            adaptWindowFrameIfNeeded(forImagePixelSize: knownSize, animated: transition != .instant)
        }

        let pixelSize = targetPixelSize(for: item)
        let cacheKey = ThumbnailCache.makeKey(itemID: item.id, pixelSize: pixelSize)
        let hasMultiple = itemCount > 1

        if let cached = ThumbnailCache.shared.image(forKey: cacheKey) {
            if item.pixelSize == nil {
                adaptWindowFrameIfNeeded(
                    forImagePixelSize: CGSize(width: cached.width, height: cached.height),
                    animated: transition != .instant
                )
            }
            displayOnAllViews(
                cached,
                item: item,
                hasMultipleItems: hasMultiple,
                transition: transition,
                slideDirection: slideDirection
            )
            prefetchNeighbors()
            return
        }

        imageLoadTask?.cancel()
        let fillMode = config.fillMode
        imageLoadTask = Task { [weak self] in
            let image = await Self.loadImage(for: item, pixelSize: pixelSize, fillMode: fillMode)
            guard !Task.isCancelled, let self, let image else { return }
            ThumbnailCache.shared.insert(image, forKey: cacheKey)
            guard self.currentItem?.id == item.id else { return }
            if item.pixelSize == nil {
                self.adaptWindowFrameIfNeeded(
                    forImagePixelSize: CGSize(width: image.width, height: image.height),
                    animated: transition != .instant
                )
            }
            self.displayOnAllViews(
                image,
                item: item,
                hasMultipleItems: self.itemCount > 1,
                transition: transition,
                slideDirection: slideDirection
            )
            self.prefetchNeighbors()
        }
    }

    /// Prefetches ONLY immediate next and previous thumbnails at exact widget pixel size
    /// so 2-finger swiping is instantaneous without bloating memory.
    private func prefetchNeighbors() {
        prefetchTask?.cancel()
        let neighbors = [nextPreviewItem, previousPreviewItem].compactMap { $0 }
        guard !neighbors.isEmpty else { return }
        let fillMode = config.fillMode
        let scale = window.backingScaleFactor
        let snapshotConfig = config

        prefetchTask = Task.detached(priority: .background) {
            for item in neighbors {
                if Task.isCancelled { return }
                let dims = snapshotConfig.resolvedDimensions(forImagePixelSize: item.pixelSize)
                let pixelSize = CGSize(width: dims.width * scale, height: dims.height * scale)
                let key = ThumbnailCache.makeKey(itemID: item.id, pixelSize: pixelSize)
                if ThumbnailCache.shared.image(forKey: key) != nil { continue }
                if let img = await Self.loadImage(for: item, pixelSize: pixelSize, fillMode: fillMode) {
                    ThumbnailCache.shared.insert(img, forKey: key)
                }
            }
        }
    }

    private static func loadImage(for item: MediaItem, pixelSize: CGSize, fillMode: ContentFillMode) async -> CGImage? {
        switch item.sourceType {
        case .photosAlbum:
            let mode: PHImageContentMode = (fillMode == .fill) ? .aspectFill : .aspectFit
            return await PhotoLibraryService.shared.requestThumbnail(
                assetID: item.id,
                targetPixelSize: pixelSize,
                contentMode: mode
            )
        case .localFolder:
            let maxDim = max(pixelSize.width, pixelSize.height)
            return await FolderMediaService.shared.loadThumbnail(for: item, maxPixelDimension: maxDim)
        }
    }

    // MARK: - Coalesced Low-Energy Rotation Timer

    private func invalidateRotationTimer() {
        rotationTimer?.invalidate()
        rotationTimer = nil
    }

    private func rescheduleRotationTimer() {
        invalidateRotationTimer()

        guard config.isVisible,
              !isHiddenForDisconnectedDisplay,
              config.pinnedItemID == nil,
              itemCount > 1,
              let interval = config.effectiveRotationInterval,
              !isHovered,
              !PowerMonitor.shared.isSuspended else {
            return
        }

        if appSettings.pauseWhenOccluded && isOccluded {
            return
        }

        if appSettings.respectLowPowerMode && PowerMonitor.shared.isLowPowerMode {
            return
        }

        let timer = Timer(timeInterval: interval, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.advancePhoto(viaSwipe: false)
            }
        }
        // Generous tolerance enables macOS timer coalescing and App Nap energy savings.
        timer.tolerance = min(60.0, max(2.0, interval * 0.1))
        RunLoop.main.add(timer, forMode: .common)
        self.rotationTimer = timer
    }

    // MARK: - Strict On-Demand Hover Video & Live Photo Playback

    private func canPlayHoverVideoUnderCurrentPowerPolicy() -> Bool {
        if PowerMonitor.shared.isSuspended { return false }
        if appSettings.disableHoverVideoOnBattery && PowerMonitor.shared.isOnBatteryPower { return false }
        return true
    }

    private func shouldPlayCurrentItemOnHover() -> Bool {
        guard let item = currentItem,
              config.isVisible,
              !isOccluded,
              canPlayHoverVideoUnderCurrentPowerPolicy() else {
            return false
        }
        switch item.kind {
        case .photo:
            return false
        case .livePhoto:
            return config.playLivePhotosOnHover
        case .video:
            return config.playVideosOnHover
        }
    }

    private func scheduleHoverPlayback() {
        hoverDwellTask?.cancel()
        videoLoadTask?.cancel()

        guard shouldPlayCurrentItemOnHover(), let item = currentItem else { return }

        let delayNs = UInt64(max(0, config.hoverActivationDelayMs)) * 1_000_000
        hoverDwellTask = Task { [weak self] in
            if delayNs > 0 {
                try? await Task.sleep(nanoseconds: delayNs)
            }
            guard !Task.isCancelled, let self, self.isHovered else { return }
            guard self.currentItem?.id == item.id, self.shouldPlayCurrentItemOnHover() else { return }
            self.startHoverPlayback(for: item)
        }
    }

    private func startHoverPlayback(for item: MediaItem) {
        videoLoadTask?.cancel()
        let shouldLoop = (item.kind == .livePhoto) ? true : config.loopVideosOnHover
        let isMuted = !config.playAudioOnHover

        videoLoadTask = Task { [weak self] in
            guard let wrapped = await PhotoLibraryService.shared.loadPlayableAsset(for: item) else {
                return
            }
            guard !Task.isCancelled, let self, self.isHovered, self.currentItem?.id == item.id else {
                return
            }

            let templateItem = AVPlayerItem(asset: wrapped.asset)
            templateItem.preferredForwardBufferDuration = 1.5

            let queuePlayer = AVQueuePlayer()
            queuePlayer.isMuted = isMuted
            queuePlayer.automaticallyWaitsToMinimizeStalling = false
            // Never prevent Mac display sleep if cursor happens to rest on a desktop widget.
            queuePlayer.preventsDisplaySleepDuringVideoPlayback = false

            if shouldLoop {
                let looper = AVPlayerLooper(player: queuePlayer, templateItem: templateItem)
                self.activeLooper = looper
            } else {
                queuePlayer.insert(templateItem, after: nil)
                self.activeLooper = nil
            }

            self.activePlayer = queuePlayer
            let targetView = self.hoveredView ?? self.widgetView
            targetView.attachVideoPlayer(queuePlayer)
            queuePlayer.play()
            self.delegate?.widgetControllerResourceStateDidChange(self)
        }
    }

    private func stopHoverPlayback(animated: Bool) {
        hoverDwellTask?.cancel()
        hoverDwellTask = nil
        videoLoadTask?.cancel()
        videoLoadTask = nil

        let hadPlayer = (activePlayer != nil)
        activePlayer?.pause()
        activeLooper?.disableLooping()
        activeLooper = nil
        activePlayer?.removeAllItems()
        activePlayer = nil

        for v in allViews() {
            v.detachVideoPlayer(animated: animated)
        }

        if hadPlayer {
            delegate?.widgetControllerResourceStateDidChange(self)
        }
    }

    // MARK: - DesktopWidgetViewDelegate

    public func widgetView(_ view: DesktopWidgetView, hoverChanged hovered: Bool) {
        self.isHovered = hovered
        self.hoveredView = hovered ? view : nil
        if hovered {
            invalidateRotationTimer()
            scheduleHoverPlayback()
        } else {
            stopHoverPlayback(animated: true)
            rescheduleRotationTimer()
        }
    }

    public func widgetView(_ view: DesktopWidgetView, didTriggerSwipe direction: SwipeDirection) {
        switch direction {
        case .next:
            advancePhoto(viaSwipe: true)
        case .previous:
            previousPhoto(viaSwipe: true)
        }
    }

    public func widgetViewDidRequestNext(_ view: DesktopWidgetView) {
        advancePhoto(viaSwipe: true)
    }

    public func widgetViewDidRequestPrevious(_ view: DesktopWidgetView) {
        previousPhoto(viaSwipe: true)
    }

    public func widgetView(_ view: DesktopWidgetView, didFinishDragTo origin: NSPoint) {
        if let scr = view.window?.screen ?? NSScreen.main {
            let rel = DesktopWidgetWindow.relativeOrigin(of: origin, on: scr)
            config.relativePosition = rel
            if view === widgetView {
                config.position = WidgetPosition(x: origin.x, y: origin.y)
                if config.displayScope == .singleDisplay {
                    config.displayID = DesktopWidgetWindow.displayID(for: scr)
                }
            }
            if config.displayScope == .allDisplays {
                if let primaryScr = window.screen ?? NSScreen.main, view !== widgetView {
                    let syncedOrigin = DesktopWidgetWindow.absoluteOrigin(from: rel, on: primaryScr, size: window.frame.size)
                    window.setFrameOrigin(syncedOrigin)
                    config.position = WidgetPosition(x: syncedOrigin.x, y: syncedOrigin.y)
                }
                syncMirrors()
            }
        }
        delegate?.widgetController(self, didUpdateConfig: config)
    }

    public func widgetView(_ view: DesktopWidgetView, didFinishResizeTo frame: NSRect) {
        config.size = .custom
        config.customWidth = Double(frame.width.rounded())
        config.customHeight = Double(frame.height.rounded())
        if let scr = view.window?.screen ?? NSScreen.main {
            let rel = DesktopWidgetWindow.relativeOrigin(of: frame.origin, on: scr)
            config.relativePosition = rel
            if view === widgetView {
                config.position = WidgetPosition(x: frame.origin.x, y: frame.origin.y)
                if config.displayScope == .singleDisplay {
                    config.displayID = DesktopWidgetWindow.displayID(for: scr)
                }
            } else {
                window.setFrame(NSRect(origin: window.frame.origin, size: frame.size), display: true, animate: false)
                window.invalidateShadow()
            }
            if config.displayScope == .allDisplays {
                syncMirrors()
            }
        }
        delegate?.widgetController(self, didUpdateConfig: config)
        showCurrentItem(transition: .instant, slideDirection: nil)
    }

    public func widgetView(_ view: DesktopWidgetView, didCommitZoom state: ZoomState) {
        for other in allViews() where other !== view {
            other.applyZoomState(state, animated: false)
        }
        if let item = currentItem {
            if state.scale > 1.35 {
                requestSharperImageForZoom(item: item, scale: state.scale)
            } else {
                zoomResLoadTask?.cancel()
            }
            if config.pinnedItemID == item.id {
                if state.isZoomed {
                    config.pinnedZoomScale = Double(state.scale)
                    config.pinnedZoomOffsetX = Double(state.offset.x)
                    config.pinnedZoomOffsetY = Double(state.offset.y)
                } else {
                    config.pinnedZoomScale = nil
                    config.pinnedZoomOffsetX = nil
                    config.pinnedZoomOffsetY = nil
                }
                delegate?.widgetController(self, didUpdateConfig: config)
            }
        }
    }

    public func widgetViewDidClickMedia(_ view: DesktopWidgetView) {
        if let existing = lightbox, existing.isPresented {
            existing.dismiss(animated: true)
            return
        }
        guard let item = currentItem else { return }

        // Pause desktop widget hover video while full-height preview is open (single decoder at a time)
        stopHoverPlayback(animated: false)
        invalidateRotationTimer()

        let preview = LightboxPreviewController()
        preview.onRequestNext = { [weak self] in
            guard let self, self.itemCount > 1 else { return (nil, nil, false) }
            self.advancePhoto(viaSwipe: true)
            let nextItem = self.currentItem
            let cached = nextItem.flatMap { self.cachedImage(for: $0) }
            return (nextItem, cached, true)
        }
        preview.onRequestPrevious = { [weak self] in
            guard let self, self.itemCount > 1 else { return (nil, nil, false) }
            self.previousPhoto(viaSwipe: true)
            let prevItem = self.currentItem
            let cached = prevItem.flatMap { self.cachedImage(for: $0) }
            return (prevItem, cached, true)
        }
        preview.onDismiss = { [weak self] in
            guard let self else { return }
            self.lightbox = nil
            self.rescheduleRotationTimer()
        }

        self.lightbox = preview
        preview.present(
            item: item,
            placeholderImage: view.currentDisplayedImage,
            config: config,
            on: view.window?.screen ?? window.screen ?? NSScreen.main
        )
    }

    private func cachedImage(for item: MediaItem) -> CGImage? {
        let key = ThumbnailCache.makeKey(itemID: item.id, pixelSize: targetPixelSize(for: item))
        return ThumbnailCache.shared.image(forKey: key)
    }

    public func widgetViewDidClickPlaceholder(_ view: DesktopWidgetView) {
        if config.sourceType == .photosAlbum && !PhotoLibraryService.shared.currentAuthState().canReadPhotos {
            delegate?.widgetControllerDidRequestPhotosPermission(self)
        } else {
            delegate?.widgetControllerDidRequestEdit(self)
        }
    }

    public func widgetViewBuildContextMenu(_ view: DesktopWidgetView) -> NSMenu {
        let l10n = L10n.shared
        let menu = NSMenu()

        if itemCount > 1 || currentItem != nil {
            if itemCount > 1 {
                let nextItem = NSMenuItem(title: l10n.t("context.next_photo"), action: #selector(ctxNext), keyEquivalent: "")
                nextItem.target = self
                menu.addItem(nextItem)

                let prevItem = NSMenuItem(title: l10n.t("context.previous_photo"), action: #selector(ctxPrevious), keyEquivalent: "")
                prevItem.target = self
                menu.addItem(prevItem)
            }

            if let current = currentItem {
                let pinItem = NSMenuItem(title: l10n.t("context.pin_photo"), action: #selector(ctxTogglePin), keyEquivalent: "")
                pinItem.target = self
                pinItem.state = (config.pinnedItemID == current.id) ? .on : .off
                menu.addItem(pinItem)

                if widgetView.zoomState.isZoomed {
                    let resetZoomItem = NSMenuItem(title: l10n.t("context.reset_zoom"), action: #selector(ctxResetZoom), keyEquivalent: "")
                    resetZoomItem.target = self
                    menu.addItem(resetZoomItem)
                }

                let hideItem = NSMenuItem(title: l10n.t("context.hide_photo"), action: #selector(ctxHideCurrentPhoto), keyEquivalent: "")
                hideItem.target = self
                menu.addItem(hideItem)
            }

            menu.addItem(.separator())
        }

        // Size submenu (matches macOS Desktop Widget UX + Custom Resizable + Adapt to Photo Format)
        let sizeMenuItem = NSMenuItem(title: l10n.t("context.widget_size"), action: nil, keyEquivalent: "")
        let sizeSubmenu = NSMenu()
        for sz in WidgetSize.allCases {
            let item = NSMenuItem(title: l10n.t(sz.localizationKey), action: #selector(ctxSelectSize(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = sz.rawValue
            item.state = (sz == config.size) ? .on : .off
            sizeSubmenu.addItem(item)
        }
        sizeSubmenu.addItem(.separator())
        let adaptItem = NSMenuItem(title: l10n.t("context.adapt_to_image"), action: #selector(ctxToggleAdapt), keyEquivalent: "")
        adaptItem.target = self
        adaptItem.state = config.adaptToImageAspectRatio ? .on : .off
        sizeSubmenu.addItem(adaptItem)

        if config.adaptToImageAspectRatio {
            let anchorLeft = NSMenuItem(
                title: l10n.t("context.anchor_bottom_left"),
                action: #selector(ctxSelectAnchor(_:)),
                keyEquivalent: ""
            )
            anchorLeft.target = self
            anchorLeft.representedObject = AdaptiveAnchorCorner.bottomLeft.rawValue
            anchorLeft.state = (config.adaptiveAnchorCorner == .bottomLeft) ? .on : .off
            sizeSubmenu.addItem(anchorLeft)

            let anchorRight = NSMenuItem(
                title: l10n.t("context.anchor_bottom_right"),
                action: #selector(ctxSelectAnchor(_:)),
                keyEquivalent: ""
            )
            anchorRight.target = self
            anchorRight.representedObject = AdaptiveAnchorCorner.bottomRight.rawValue
            anchorRight.state = (config.adaptiveAnchorCorner == .bottomRight) ? .on : .off
            sizeSubmenu.addItem(anchorRight)
        }

        sizeMenuItem.submenu = sizeSubmenu
        menu.addItem(sizeMenuItem)

        // Rotation interval submenu right on the widget context menu
        let intervalMenuItem = NSMenuItem(title: l10n.t("context.rotation_interval"), action: nil, keyEquivalent: "")
        let intervalSubmenu = NSMenu()
        for preset in RotationIntervalPreset.allCases where preset != .custom {
            let item = NSMenuItem(
                title: l10n.t(preset.localizationKey),
                action: #selector(ctxSelectInterval(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = preset.rawValue
            item.state = (preset == config.rotationPreset) ? .on : .off
            intervalSubmenu.addItem(item)
        }
        intervalMenuItem.submenu = intervalSubmenu
        menu.addItem(intervalMenuItem)

        let editItem = NSMenuItem(title: l10n.t("context.edit_widget"), action: #selector(ctxEdit), keyEquivalent: "")
        editItem.target = self
        menu.addItem(editItem)

        let arrowsItem = NSMenuItem(title: l10n.t("context.show_arrows"), action: #selector(ctxToggleArrows), keyEquivalent: "")
        arrowsItem.target = self
        arrowsItem.state = config.showHoverArrows ? .on : .off
        menu.addItem(arrowsItem)

        if config.size == .custom {
            let gripItem = NSMenuItem(title: l10n.t("context.show_resize_grip"), action: #selector(ctxToggleResizeGrip), keyEquivalent: "")
            gripItem.target = self
            gripItem.state = config.showResizeGrip ? .on : .off
            menu.addItem(gripItem)
        }

        let lockItem = NSMenuItem(title: l10n.t("context.lock_position"), action: #selector(ctxToggleLock), keyEquivalent: "")
        lockItem.target = self
        lockItem.state = config.isPositionLocked ? .on : .off
        menu.addItem(lockItem)

        if let current = currentItem {
            if current.sourceType == .localFolder, let url = current.fileURL {
                let revealItem = NSMenuItem(title: l10n.t("context.reveal_media"), action: #selector(ctxRevealInFinder(_:)), keyEquivalent: "")
                revealItem.target = self
                revealItem.representedObject = url
                menu.addItem(revealItem)
            } else if current.sourceType == .photosAlbum {
                let photosItem = NSMenuItem(title: l10n.t("context.open_in_photos"), action: #selector(ctxOpenInPhotos(_:)), keyEquivalent: "")
                photosItem.target = self
                photosItem.representedObject = current.id
                menu.addItem(photosItem)
            }
        }

        menu.addItem(.separator())

        let addItem = NSMenuItem(title: l10n.t("context.add_widget"), action: #selector(ctxAddWidget), keyEquivalent: "")
        addItem.target = self
        menu.addItem(addItem)

        let removeItem = NSMenuItem(title: l10n.t("context.remove_widget"), action: #selector(ctxRemoveWidget), keyEquivalent: "")
        removeItem.target = self
        menu.addItem(removeItem)

        return menu
    }

    @objc private func ctxNext() { advancePhoto(viaSwipe: true) }
    @objc private func ctxPrevious() { previousPhoto(viaSwipe: true) }

    @objc private func ctxSelectSize(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let sz = WidgetSize(rawValue: raw) else { return }
        var updated = config
        updated.size = sz
        updateConfig(updated)
        delegate?.widgetController(self, didUpdateConfig: config)
    }

    @objc private func ctxSelectInterval(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let preset = RotationIntervalPreset(rawValue: raw) else { return }
        var updated = config
        updated.rotationPreset = preset
        updateConfig(updated)
        delegate?.widgetController(self, didUpdateConfig: config)
    }

    @objc private func ctxEdit() {
        delegate?.widgetControllerDidRequestEdit(self)
    }

    @objc private func ctxToggleLock() {
        var updated = config
        updated.isPositionLocked.toggle()
        updateConfig(updated)
        delegate?.widgetController(self, didUpdateConfig: config)
    }

    @objc private func ctxToggleAdapt() {
        var updated = config
        updated.adaptToImageAspectRatio.toggle()
        updateConfig(updated)
        delegate?.widgetController(self, didUpdateConfig: config)
    }

    @objc private func ctxSelectAnchor(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let corner = AdaptiveAnchorCorner(rawValue: raw) else { return }
        var updated = config
        updated.adaptiveAnchorCorner = corner
        updateConfig(updated)
        delegate?.widgetController(self, didUpdateConfig: config)
    }

    @objc private func ctxToggleArrows() {
        var updated = config
        updated.showHoverArrows.toggle()
        updateConfig(updated)
        delegate?.widgetController(self, didUpdateConfig: config)
    }

    @objc private func ctxToggleResizeGrip() {
        var updated = config
        updated.showResizeGrip.toggle()
        updateConfig(updated)
        delegate?.widgetController(self, didUpdateConfig: config)
    }

    @objc private func ctxTogglePin() {
        guard let current = currentItem else { return }
        var updated = config
        if updated.pinnedItemID == current.id {
            updated.pinnedItemID = nil
            updated.pinnedZoomScale = nil
            updated.pinnedZoomOffsetX = nil
            updated.pinnedZoomOffsetY = nil
            pinnedItemCache = nil
        } else {
            updated.pinnedItemID = current.id
            pinnedItemCache = current
            let z = widgetView.zoomState
            if z.isZoomed {
                updated.pinnedZoomScale = Double(z.scale)
                updated.pinnedZoomOffsetX = Double(z.offset.x)
                updated.pinnedZoomOffsetY = Double(z.offset.y)
            }
        }
        updateConfig(updated)
        delegate?.widgetController(self, didUpdateConfig: config)
    }

    @objc private func ctxResetZoom() {
        zoomResLoadTask?.cancel()
        for v in allViews() {
            v.resetZoom(animated: true)
        }
        if config.pinnedZoomScale != nil {
            config.pinnedZoomScale = nil
            config.pinnedZoomOffsetX = nil
            config.pinnedZoomOffsetY = nil
            delegate?.widgetController(self, didUpdateConfig: config)
        }
    }

    @objc private func ctxHideCurrentPhoto() {
        guard let current = currentItem else { return }
        var updated = config
        if !updated.hiddenItemIDs.contains(current.id) {
            updated.hiddenItemIDs.append(current.id)
        }
        if updated.pinnedItemID == current.id {
            updated.pinnedItemID = nil
            pinnedItemCache = nil
        }
        self.config = updated
        delegate?.widgetController(self, didUpdateConfig: updated)

        if config.sourceType == .localFolder {
            reloadMedia(preserveCurrent: false)
        } else {
            advancePhoto(viaSwipe: false)
        }
    }

    @objc private func ctxRevealInFinder(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @objc private func ctxOpenInPhotos(_ sender: NSMenuItem) {
        let assetID = sender.representedObject as? String
        PhotoLibraryService.shared.openInPhotos(assetID: assetID)
    }

    @objc private func ctxAddWidget() {
        delegate?.widgetControllerDidRequestAddWidget(self)
    }

    @objc private func ctxRemoveWidget() {
        delegate?.widgetControllerDidRequestRemove(self)
    }
}
