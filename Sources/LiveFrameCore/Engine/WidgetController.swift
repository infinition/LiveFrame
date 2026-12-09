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

    private var appSettings: AppSettings
    private var playlist = MediaPlaylist()
    private var isHovered: Bool = false
    private var isOccluded: Bool = false

    private var rotationTimer: Timer?
    private var hoverDwellTask: Task<Void, Never>?
    private var imageLoadTask: Task<Void, Never>?
    private var prefetchTask: Task<Void, Never>?
    private var videoLoadTask: Task<Void, Never>?

    private var activePlayer: AVQueuePlayer?
    private var activeLooper: AVPlayerLooper?
    private var occlusionObserver: NSObjectProtocol?
    private var screenChangeObserver: NSObjectProtocol?

    public var hasActiveVideoPlayer: Bool {
        activePlayer != nil
    }

    public var itemCount: Int {
        playlist.count
    }

    public init(config: WidgetConfig, index: Int, appSettings: AppSettings) {
        self.config = config
        self.appSettings = appSettings

        let size = config.size.dimensions
        let origin: NSPoint
        if let saved = config.position {
            origin = DesktopWidgetWindow.clampOrigin(saved.cgPoint, size: size, screen: NSScreen.main)
        } else {
            origin = DesktopWidgetWindow.defaultOrigin(for: config.size, index: index, screen: NSScreen.main)
        }

        let rect = NSRect(origin: origin, size: size)
        self.window = DesktopWidgetWindow(contentRect: rect)
        self.widgetView = DesktopWidgetView(frame: NSRect(origin: .zero, size: size), config: config)
        super.init()

        self.widgetView.delegate = self
        self.window.contentView = self.widgetView
        self.widgetView.setDesktopActive(PowerMonitor.shared.isDesktopActive)

        installWindowObservers()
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
                guard let self else { return }
                let clamped = DesktopWidgetWindow.clampOrigin(
                    self.window.frame.origin,
                    size: self.window.frame.size,
                    screen: self.window.screen ?? NSScreen.main
                )
                self.window.setFrameOrigin(clamped)
            }
        }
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
        widgetView.setDesktopActive(PowerMonitor.shared.isDesktopActive)
        if PowerMonitor.shared.isSuspended || !canPlayHoverVideoUnderCurrentPowerPolicy() {
            stopHoverPlayback(animated: false)
        }
        rescheduleRotationTimer()
    }

    public func refreshLocalization() {
        widgetView.refreshLocalizedLabels()
    }

    public func updateConfig(_ newConfig: WidgetConfig) {
        let oldConfig = self.config
        self.config = newConfig

        if oldConfig.size != newConfig.size {
            window.applyWidgetSize(newConfig.size, keepTopLeft: true)
            self.config.position = WidgetPosition(x: window.frame.origin.x, y: window.frame.origin.y)
        }

        widgetView.applyConfig(newConfig)
        applyVisibility()

        if let player = activePlayer {
            player.isMuted = !newConfig.playAudioOnHover
        }

        let sourceChanged = oldConfig.sourceType != newConfig.sourceType
            || oldConfig.albumIdentifier != newConfig.albumIdentifier
            || oldConfig.folderPath != newConfig.folderPath
            || oldConfig.includeVideos != newConfig.includeVideos
            || oldConfig.playbackOrder != newConfig.playbackOrder

        let sizeChanged = oldConfig.size != newConfig.size || oldConfig.fillMode != newConfig.fillMode

        if sourceChanged {
            stopHoverPlayback(animated: false)
            reloadMedia(preserveCurrent: oldConfig.sourceType == newConfig.sourceType
                && oldConfig.albumIdentifier == newConfig.albumIdentifier
                && oldConfig.folderPath == newConfig.folderPath)
        } else if sizeChanged {
            showCurrentItem(transition: .instant, slideDirection: nil)
        }

        if !newConfig.playLivePhotosOnHover && playlist.currentItem?.kind == .livePhoto {
            stopHoverPlayback(animated: true)
        }
        if !newConfig.playVideosOnHover && playlist.currentItem?.kind == .video {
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
        stopHoverPlayback(animated: false)
        imageLoadTask?.cancel()
        prefetchTask?.cancel()
        window.orderOut(nil)
        window.close()
    }

    private func applyVisibility() {
        if config.isVisible {
            window.orderFront(nil)
        } else {
            stopHoverPlayback(animated: false)
            window.orderOut(nil)
        }
        rescheduleRotationTimer()
    }

    // MARK: - Media Loading & Playlist

    public func reloadMedia(preserveCurrent: Bool) {
        let previousID = preserveCurrent ? playlist.currentItem?.id : nil

        switch config.sourceType {
        case .photosAlbum:
            let auth = PhotoLibraryService.shared.currentAuthState()
            guard auth.canReadPhotos else {
                playlist.update(items: [], order: config.playbackOrder)
                widgetView.setPlaceholder(.needsPhotosPermission)
                rescheduleRotationTimer()
                return
            }
            let albumID = config.albumIdentifier
            let includeVideos = config.includeVideos
            let order = config.playbackOrder

            Task.detached(priority: .utility) { [weak self] in
                let items = PhotoLibraryService.shared.fetchItems(
                    albumIdentifier: albumID,
                    includeVideos: includeVideos
                )
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.applyLoadedItems(items, order: order, preserveID: previousID)
                }
            }

        case .localFolder:
            guard let path = config.folderPath, !path.isEmpty else {
                playlist.update(items: [], order: config.playbackOrder)
                widgetView.setPlaceholder(.emptySelection)
                rescheduleRotationTimer()
                return
            }
            let includeVideos = config.includeVideos
            let order = config.playbackOrder

            Task.detached(priority: .utility) { [weak self] in
                let items = FolderMediaService.shared.scanFolder(at: path, includeVideos: includeVideos)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.applyLoadedItems(items, order: order, preserveID: previousID)
                }
            }
        }
    }

    private func applyLoadedItems(_ items: [MediaItem], order: PlaybackOrder, preserveID: String?) {
        playlist.update(items: items, order: order, preserveCurrentID: preserveID)
        if playlist.isEmpty {
            widgetView.setPlaceholder(.noMediaFound)
            rescheduleRotationTimer()
            return
        }
        showCurrentItem(transition: .crossfade, slideDirection: nil)
        rescheduleRotationTimer()
    }

    public func advancePhoto(viaSwipe: Bool = false) {
        guard playlist.count > 1 else { return }
        stopHoverPlayback(animated: false)
        _ = playlist.advance()
        let style: TransitionStyle = viaSwipe ? .slide : config.transitionStyle
        showCurrentItem(transition: style, slideDirection: .next)
        rescheduleRotationTimer()
        if isHovered {
            scheduleHoverPlayback()
        }
    }

    public func previousPhoto(viaSwipe: Bool = false) {
        guard playlist.count > 1 else { return }
        stopHoverPlayback(animated: false)
        _ = playlist.retreat()
        let style: TransitionStyle = viaSwipe ? .slide : config.transitionStyle
        showCurrentItem(transition: style, slideDirection: .previous)
        rescheduleRotationTimer()
        if isHovered {
            scheduleHoverPlayback()
        }
    }

    private func targetPixelSize() -> CGSize {
        let scale = window.backingScaleFactor
        let dims = config.size.dimensions
        return CGSize(width: dims.width * scale, height: dims.height * scale)
    }

    private func showCurrentItem(transition: TransitionStyle, slideDirection: SwipeDirection?) {
        guard let item = playlist.currentItem else { return }
        let pixelSize = targetPixelSize()
        let cacheKey = ThumbnailCache.makeKey(itemID: item.id, pixelSize: pixelSize)
        let hasMultiple = playlist.count > 1

        if let cached = ThumbnailCache.shared.image(forKey: cacheKey) {
            widgetView.displayImage(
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
            guard self.playlist.currentItem?.id == item.id else { return }
            self.widgetView.displayImage(
                image,
                item: item,
                hasMultipleItems: self.playlist.count > 1,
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
        let neighbors = [playlist.nextPreviewItem, playlist.previousPreviewItem].compactMap { $0 }
        guard !neighbors.isEmpty else { return }
        let pixelSize = targetPixelSize()
        let fillMode = config.fillMode

        prefetchTask = Task.detached(priority: .background) {
            for item in neighbors {
                if Task.isCancelled { return }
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
              playlist.count > 1,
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
        if appSettings.respectLowPowerMode && PowerMonitor.shared.isLowPowerMode { return false }
        if appSettings.disableHoverVideoOnBattery && PowerMonitor.shared.isOnBatteryPower { return false }
        return true
    }

    private func shouldPlayCurrentItemOnHover() -> Bool {
        guard let item = playlist.currentItem,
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

        guard shouldPlayCurrentItemOnHover(), let item = playlist.currentItem else { return }

        let delayNs = UInt64(max(0, config.hoverActivationDelayMs)) * 1_000_000
        hoverDwellTask = Task { [weak self] in
            if delayNs > 0 {
                try? await Task.sleep(nanoseconds: delayNs)
            }
            guard !Task.isCancelled, let self, self.isHovered else { return }
            guard self.playlist.currentItem?.id == item.id, self.shouldPlayCurrentItemOnHover() else { return }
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
            guard !Task.isCancelled, let self, self.isHovered, self.playlist.currentItem?.id == item.id else {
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
            self.widgetView.attachVideoPlayer(queuePlayer)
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

        widgetView.detachVideoPlayer(animated: animated)

        if hadPlayer {
            delegate?.widgetControllerResourceStateDidChange(self)
        }
    }

    // MARK: - DesktopWidgetViewDelegate

    public func widgetView(_ view: DesktopWidgetView, hoverChanged hovered: Bool) {
        self.isHovered = hovered
        if hovered {
            // Pause auto-rotation while actively interacting with the widget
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
        config.position = WidgetPosition(x: origin.x, y: origin.y)
        delegate?.widgetController(self, didUpdateConfig: config)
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

        if playlist.count > 1 {
            let nextItem = NSMenuItem(title: l10n.t("context.next_photo"), action: #selector(ctxNext), keyEquivalent: "")
            nextItem.target = self
            menu.addItem(nextItem)

            let prevItem = NSMenuItem(title: l10n.t("context.previous_photo"), action: #selector(ctxPrevious), keyEquivalent: "")
            prevItem.target = self
            menu.addItem(prevItem)

            menu.addItem(.separator())
        }

        // Size submenu (matches macOS Desktop Widget UX)
        let sizeMenuItem = NSMenuItem(title: l10n.t("context.widget_size"), action: nil, keyEquivalent: "")
        let sizeSubmenu = NSMenu()
        for sz in WidgetSize.allCases {
            let item = NSMenuItem(title: l10n.t(sz.localizationKey), action: #selector(ctxSelectSize(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = sz.rawValue
            item.state = (sz == config.size) ? .on : .off
            sizeSubmenu.addItem(item)
        }
        sizeMenuItem.submenu = sizeSubmenu
        menu.addItem(sizeMenuItem)

        let editItem = NSMenuItem(title: l10n.t("context.edit_widget"), action: #selector(ctxEdit), keyEquivalent: "")
        editItem.target = self
        menu.addItem(editItem)

        let lockItem = NSMenuItem(title: l10n.t("context.lock_position"), action: #selector(ctxToggleLock), keyEquivalent: "")
        lockItem.target = self
        lockItem.state = config.isPositionLocked ? .on : .off
        menu.addItem(lockItem)

        if let current = playlist.currentItem {
            if current.sourceType == .localFolder, let url = current.fileURL {
                let revealItem = NSMenuItem(title: l10n.t("context.reveal_media"), action: #selector(ctxRevealInFinder(_:)), keyEquivalent: "")
                revealItem.target = self
                revealItem.representedObject = url
                menu.addItem(revealItem)
            } else if current.sourceType == .photosAlbum {
                let photosItem = NSMenuItem(title: l10n.t("context.open_in_photos"), action: #selector(ctxOpenInPhotos), keyEquivalent: "")
                photosItem.target = self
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

    @objc private func ctxEdit() {
        delegate?.widgetControllerDidRequestEdit(self)
    }

    @objc private func ctxToggleLock() {
        var updated = config
        updated.isPositionLocked.toggle()
        updateConfig(updated)
        delegate?.widgetController(self, didUpdateConfig: config)
    }

    @objc private func ctxRevealInFinder(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @objc private func ctxOpenInPhotos() {
        PhotoLibraryService.shared.openPhotosApp()
    }

    @objc private func ctxAddWidget() {
        delegate?.widgetControllerDidRequestAddWidget(self)
    }

    @objc private func ctxRemoveWidget() {
        delegate?.widgetControllerDidRequestRemove(self)
    }
}
