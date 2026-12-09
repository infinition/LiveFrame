import Foundation
import AppKit
import QuartzCore
@preconcurrency import AVFoundation
import Photos

/// Full-height lightbox preview overlay opened on a single click on any desktop widget.
/// Dismisses cleanly on another click (inside or outside), Escape, or focus loss,
/// and releases all high-resolution bitmaps and AVPlayer resources immediately on close.
@MainActor
public final class LightboxPreviewController: NSObject {
    public var onRequestNext: (() -> (MediaItem?, Bool))?
    public var onRequestPrevious: (() -> (MediaItem?, Bool))?
    public var onDismiss: (() -> Void)?

    private var window: LightboxWindow?
    private var backdropView: LightboxBackdropView?
    private var currentItem: MediaItem?
    private var currentConfig: WidgetConfig?

    private var imageTask: Task<Void, Never>?
    private var videoTask: Task<Void, Never>?
    private var activePlayer: AVQueuePlayer?
    private var activeLooper: AVPlayerLooper?
    private var resignObserver: NSObjectProtocol?
    private var keyMonitor: Any?

    public var isPresented: Bool {
        window != nil
    }

    public func present(
        item: MediaItem,
        placeholderImage: CGImage?,
        config: WidgetConfig,
        on screen: NSScreen?
    ) {
        dismiss(animated: false)

        let targetScreen = screen ?? NSScreen.main ?? NSScreen.screens.first
        guard let screenFrame = targetScreen?.visibleFrame else { return }

        self.currentItem = item
        self.currentConfig = config

        let win = LightboxWindow(contentRect: screenFrame)
        let view = LightboxBackdropView(frame: NSRect(origin: .zero, size: screenFrame.size))
        view.onDismissRequested = { [weak self] in
            self?.dismiss(animated: true)
        }
        view.onNavigate = { [weak self] direction in
            self?.navigate(direction)
        }

        win.contentView = view
        win.alphaValue = 0
        self.window = win
        self.backdropView = view

        installDismissObservers()

        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        loadAndDisplay(item: item, placeholderImage: placeholderImage, config: config, screenFrame: screenFrame)

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            win.animator().alphaValue = 1.0
        }
    }

    public func dismiss(animated: Bool = true) {
        imageTask?.cancel()
        imageTask = nil
        stopVideo()
        removeDismissObservers()

        guard let win = window else { return }
        self.window = nil
        self.backdropView = nil
        self.currentItem = nil

        if animated {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.14
                win.animator().alphaValue = 0
            }, completionHandler: {
                Task { @MainActor in
                    win.orderOut(nil)
                    win.close()
                }
            })
        } else {
            win.orderOut(nil)
            win.close()
        }

        onDismiss?()
    }

    private func navigate(_ direction: SwipeDirection) {
        guard let config = currentConfig, let screenFrame = window?.frame else { return }
        let result: (MediaItem?, Bool)?
        switch direction {
        case .next:
            result = onRequestNext?()
        case .previous:
            result = onRequestPrevious?()
        }
        guard let (nextItem, changed) = result, changed, let item = nextItem else { return }
        self.currentItem = item
        stopVideo()
        loadAndDisplay(item: item, placeholderImage: nil, config: config, screenFrame: screenFrame)
    }

    private func loadAndDisplay(
        item: MediaItem,
        placeholderImage: CGImage?,
        config: WidgetConfig,
        screenFrame: NSRect
    ) {
        imageTask?.cancel()
        stopVideo()

        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        let knownRatio: CGFloat?
        if let px = item.pixelSize, px.height > 0 {
            knownRatio = px.width / px.height
        } else if let ph = placeholderImage, ph.height > 0 {
            knownRatio = CGFloat(ph.width) / CGFloat(ph.height)
        } else {
            knownRatio = nil
        }

        let initialCardSize = Self.computeCardSize(aspectRatio: knownRatio ?? (4.0 / 3.0), containerSize: screenFrame.size)
        backdropView?.updateCardSize(initialCardSize, animated: false)
        if let placeholderImage {
            backdropView?.setImage(placeholderImage, scale: scale)
        }

        let targetPixelSize = CGSize(
            width: initialCardSize.width * scale,
            height: initialCardSize.height * scale
        )

        imageTask = Task { [weak self] in
            let highRes: CGImage?
            switch item.sourceType {
            case .photosAlbum:
                highRes = await PhotoLibraryService.shared.requestThumbnail(
                    assetID: item.id,
                    targetPixelSize: targetPixelSize,
                    contentMode: .aspectFit
                )
            case .localFolder:
                let maxDim = max(targetPixelSize.width, targetPixelSize.height)
                highRes = await FolderMediaService.shared.loadThumbnail(for: item, maxPixelDimension: maxDim)
            }

            guard !Task.isCancelled, let self, self.currentItem?.id == item.id, let highRes else { return }
            let exactRatio = CGFloat(highRes.width) / max(1.0, CGFloat(highRes.height))
            let exactSize = Self.computeCardSize(aspectRatio: exactRatio, containerSize: screenFrame.size)
            self.backdropView?.updateCardSize(exactSize, animated: true)
            self.backdropView?.setImage(highRes, scale: scale)
        }

        // Play Live Photos and videos automatically inside the full-height preview
        if item.kind == .livePhoto || item.kind == .video {
            let shouldLoop = (item.kind == .livePhoto) ? true : config.loopVideosOnHover
            let isMuted = !config.playAudioOnHover
            videoTask = Task { [weak self] in
                guard let wrapped = await PhotoLibraryService.shared.loadPlayableAsset(for: item) else { return }
                guard !Task.isCancelled, let self, self.currentItem?.id == item.id else { return }

                let templateItem = AVPlayerItem(asset: wrapped.asset)
                templateItem.preferredForwardBufferDuration = 2.0

                let queuePlayer = AVQueuePlayer()
                queuePlayer.isMuted = isMuted
                queuePlayer.automaticallyWaitsToMinimizeStalling = false
                queuePlayer.preventsDisplaySleepDuringVideoPlayback = false

                if shouldLoop {
                    let looper = AVPlayerLooper(player: queuePlayer, templateItem: templateItem)
                    self.activeLooper = looper
                } else {
                    queuePlayer.insert(templateItem, after: nil)
                    self.activeLooper = nil
                }

                self.activePlayer = queuePlayer
                self.backdropView?.attachPlayer(queuePlayer, scale: scale)
                queuePlayer.play()
            }
        }
    }

    private func stopVideo() {
        videoTask?.cancel()
        videoTask = nil
        activePlayer?.pause()
        activeLooper?.disableLooping()
        activeLooper = nil
        activePlayer?.removeAllItems()
        activePlayer = nil
        backdropView?.detachPlayer()
    }

    private func installDismissObservers() {
        removeDismissObservers()

        resignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.dismiss(animated: true)
            }
        }

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isPresented else { return event }
            switch event.keyCode {
            case 53, 49: // Escape or Space
                self.dismiss(animated: true)
                return nil
            case 123: // Left arrow
                self.navigate(.previous)
                return nil
            case 124: // Right arrow
                self.navigate(.next)
                return nil
            default:
                return event
            }
        }
    }

    private func removeDismissObservers() {
        if let obs = resignObserver {
            NotificationCenter.default.removeObserver(obs)
            resignObserver = nil
        }
        if let mon = keyMonitor {
            NSEvent.removeMonitor(mon)
            keyMonitor = nil
        }
    }

    /// Computes a card size that fills the full available screen height while respecting the photo's aspect ratio
    /// and staying within the available screen width.
    public static func computeCardSize(aspectRatio: CGFloat, containerSize: CGSize) -> CGSize {
        let safeRatio = max(0.25, min(aspectRatio, 4.0))
        let maxHeight = max(200, containerSize.height - 24)
        let maxWidth = max(200, containerSize.width - 36)

        var h = maxHeight
        var w = h * safeRatio

        if w > maxWidth {
            w = maxWidth
            h = w / safeRatio
        }

        return CGSize(width: w.rounded(), height: h.rounded())
    }
}

private final class LightboxWindow: NSPanel {
    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        self.level = .floating
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        self.isReleasedWhenClosed = false
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
private final class LightboxBackdropView: NSView {
    var onDismissRequested: (() -> Void)?
    var onNavigate: ((SwipeDirection) -> Void)?

    private let dimLayer = CALayer()
    private let cardShadowLayer = CALayer()
    private let cardMaskLayer = CALayer()
    private let imageLayer = CALayer()
    private let videoLayerHost = CALayer()
    private let borderLayer = CALayer()

    private var activePlayerLayer: AVPlayerLayer?
    private var activePlayerToken: UUID?
    private var readyObs: NSKeyValueObservation?
    private var swipeDetector = SwipeDetector()

    private var cardSize: CGSize = CGSize(width: 600, height: 600)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        setupLayers()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not implemented")
    }

    private func setupLayers() {
        guard let root = layer else { return }
        root.backgroundColor = NSColor.clear.cgColor

        dimLayer.backgroundColor = NSColor.black.withAlphaComponent(0.72).cgColor
        root.addSublayer(dimLayer)

        cardShadowLayer.shadowColor = NSColor.black.cgColor
        cardShadowLayer.shadowOpacity = 0.55
        cardShadowLayer.shadowRadius = 28
        cardShadowLayer.shadowOffset = CGSize(width: 0, height: -10)
        cardShadowLayer.backgroundColor = NSColor.clear.cgColor
        root.addSublayer(cardShadowLayer)

        cardMaskLayer.cornerRadius = 18
        cardMaskLayer.cornerCurve = .continuous
        cardMaskLayer.masksToBounds = true
        cardMaskLayer.backgroundColor = NSColor(calibratedWhite: 0.08, alpha: 1.0).cgColor
        cardShadowLayer.addSublayer(cardMaskLayer)

        imageLayer.contentsGravity = .resizeAspect
        imageLayer.minificationFilter = .trilinear
        imageLayer.magnificationFilter = .linear
        cardMaskLayer.addSublayer(imageLayer)

        videoLayerHost.masksToBounds = true
        cardMaskLayer.addSublayer(videoLayerHost)

        borderLayer.cornerRadius = 18
        borderLayer.cornerCurve = .continuous
        borderLayer.borderWidth = 1.0
        borderLayer.borderColor = NSColor.white.withAlphaComponent(0.24).cgColor
        borderLayer.backgroundColor = NSColor.clear.cgColor
        cardShadowLayer.addSublayer(borderLayer)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dimLayer.frame = bounds
        layoutCardLayers()
        CATransaction.commit()
    }

    private func layoutCardLayers() {
        let origin = CGPoint(
            x: ((bounds.width - cardSize.width) / 2.0).rounded(),
            y: ((bounds.height - cardSize.height) / 2.0).rounded()
        )
        let cardRect = CGRect(origin: origin, size: cardSize)
        cardShadowLayer.frame = cardRect
        cardMaskLayer.frame = cardShadowLayer.bounds
        imageLayer.frame = cardMaskLayer.bounds
        videoLayerHost.frame = cardMaskLayer.bounds
        activePlayerLayer?.frame = videoLayerHost.bounds
        borderLayer.frame = cardShadowLayer.bounds
    }

    func updateCardSize(_ newSize: CGSize, animated: Bool) {
        self.cardSize = newSize
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        if animated {
            CATransaction.setAnimationDuration(0.20)
        }
        layoutCardLayers()
        CATransaction.commit()
    }

    func setImage(_ cgImage: CGImage, scale: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.contentsScale = scale
        imageLayer.contents = cgImage
        CATransaction.commit()
    }

    func attachPlayer(_ player: AVPlayer, scale: CGFloat) {
        detachPlayer()

        let layer = AVPlayerLayer(player: player)
        layer.frame = videoLayerHost.bounds
        layer.contentsScale = scale
        layer.videoGravity = .resizeAspect
        layer.opacity = 0.01
        videoLayerHost.addSublayer(layer)

        let token = UUID()
        self.activePlayerToken = token
        self.activePlayerLayer = layer

        readyObs = layer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] pl, _ in
            guard pl.isReadyForDisplay else { return }
            Task { @MainActor [weak self] in
                self?.revealPlayer(token: token)
            }
        }

        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard let self, self.activePlayerToken == token else { return }
            if self.activePlayerLayer?.opacity ?? 1.0 < 0.99 {
                self.revealPlayer(token: token)
            }
        }
    }

    private func revealPlayer(token: UUID) {
        guard self.activePlayerToken == token, let pl = self.activePlayerLayer else { return }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.18)
        pl.opacity = 1.0
        CATransaction.commit()
    }

    func detachPlayer() {
        readyObs?.invalidate()
        readyObs = nil
        activePlayerToken = nil
        if let pl = activePlayerLayer {
            activePlayerLayer = nil
            pl.player = nil
            pl.removeFromSuperlayer()
        }
    }

    override func mouseUp(with event: NSEvent) {
        onDismissRequested?()
    }

    override func rightMouseDown(with event: NSEvent) {
        onDismissRequested?()
    }

    override func scrollWheel(with event: NSEvent) {
        let sample = SwipeDetector.sample(from: event)
        if let direction = swipeDetector.process(sample) {
            onNavigate?(direction)
        }
    }
}
