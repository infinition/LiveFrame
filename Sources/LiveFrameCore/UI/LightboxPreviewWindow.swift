import Foundation
import AppKit
import QuartzCore
@preconcurrency import AVFoundation
import Photos

/// Full-height lightbox preview overlay opened on a single click on any desktop widget.
/// Supports smooth slide swipe transitions, trackpad pinch-to-zoom, Live Photo looping, and videos.
/// Dismisses cleanly on click (inside or outside), Escape, or focus loss, releasing all preview resources.
@MainActor
public final class LightboxPreviewController: NSObject {
    public var onRequestNext: (() -> (MediaItem?, CGImage?, Bool))?
    public var onRequestPrevious: (() -> (MediaItem?, CGImage?, Bool))?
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

        loadAndDisplay(
            item: item,
            placeholderImage: placeholderImage,
            config: config,
            screenFrame: screenFrame,
            slideDirection: nil
        )

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.20
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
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
                ctx.duration = 0.15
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
        let result: (MediaItem?, CGImage?, Bool)?
        switch direction {
        case .next:
            result = onRequestNext?()
        case .previous:
            result = onRequestPrevious?()
        }
        guard let (nextItem, cachedThumb, changed) = result, changed, let item = nextItem else { return }
        self.currentItem = item
        stopVideo()
        loadAndDisplay(
            item: item,
            placeholderImage: cachedThumb,
            config: config,
            screenFrame: screenFrame,
            slideDirection: direction
        )
    }

    private func loadAndDisplay(
        item: MediaItem,
        placeholderImage: CGImage?,
        config: WidgetConfig,
        screenFrame: NSRect,
        slideDirection: SwipeDirection?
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
        backdropView?.resetZoom(animated: false)

        if let direction = slideDirection {
            // Animate card size + smooth slide immediately using cached thumbnail if available
            backdropView?.transitionToCard(
                size: initialCardSize,
                image: placeholderImage,
                scale: scale,
                direction: direction
            )
        } else {
            backdropView?.updateCardSize(initialCardSize, animated: false)
            if let placeholderImage {
                backdropView?.setImage(placeholderImage, scale: scale, crossfade: false)
            }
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

            if slideDirection != nil && placeholderImage == nil {
                // No cached placeholder was available: play the smooth slide now as high-res arrives
                self.backdropView?.transitionToCard(
                    size: exactSize,
                    image: highRes,
                    scale: scale,
                    direction: slideDirection!
                )
            } else {
                self.backdropView?.updateCardSize(exactSize, animated: true)
                self.backdropView?.setImage(highRes, scale: scale, crossfade: placeholderImage == nil)
            }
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
    private let mediaZoomLayer = CALayer()
    private let imageLayer = CALayer()
    private let videoLayerHost = CALayer()
    private let borderLayer = CALayer()

    private var activePlayerLayer: AVPlayerLayer?
    private var activePlayerToken: UUID?
    private var readyObs: NSKeyValueObservation?
    private var swipeDetector = SwipeDetector()
    private var zoomState: ZoomState = .identity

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

        dimLayer.backgroundColor = NSColor.black.withAlphaComponent(0.74).cgColor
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

        mediaZoomLayer.masksToBounds = true
        cardMaskLayer.addSublayer(mediaZoomLayer)

        imageLayer.contentsGravity = .resizeAspect
        imageLayer.minificationFilter = .trilinear
        imageLayer.magnificationFilter = .linear
        mediaZoomLayer.addSublayer(imageLayer)

        videoLayerHost.masksToBounds = true
        mediaZoomLayer.addSublayer(videoLayerHost)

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
        mediaZoomLayer.setAffineTransform(.identity)
        mediaZoomLayer.frame = cardMaskLayer.bounds
        imageLayer.frame = mediaZoomLayer.bounds
        videoLayerHost.frame = mediaZoomLayer.bounds
        activePlayerLayer?.frame = videoLayerHost.bounds
        zoomState = ZoomTransformMath.clamped(zoomState, viewSize: cardMaskLayer.bounds.size)
        mediaZoomLayer.setAffineTransform(ZoomTransformMath.affineTransform(for: zoomState))
        borderLayer.frame = cardShadowLayer.bounds
    }

    func updateCardSize(_ newSize: CGSize, animated: Bool) {
        self.cardSize = newSize
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        if animated {
            CATransaction.setAnimationDuration(0.26)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0))
        }
        layoutCardLayers()
        CATransaction.commit()
    }

    /// Smoothly slides the outgoing card away and glides the incoming card into view
    /// with a soft cubic ease-out curve and coordinated frame resize.
    func transitionToCard(size newSize: CGSize, image: CGImage?, scale: CGFloat, direction: SwipeDirection) {
        let timing = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
        let duration: CFTimeInterval = 0.30
        let travelX: CGFloat = (direction == .next) ? 110.0 : -110.0

        // Snapshot outgoing photo into a temporary floating layer that glides out and fades smoothly
        if let root = layer, let prevContents = imageLayer.contents {
            let outgoing = CALayer()
            outgoing.frame = cardShadowLayer.frame
            outgoing.cornerRadius = 18
            outgoing.cornerCurve = .continuous
            outgoing.masksToBounds = true
            outgoing.contents = prevContents
            outgoing.contentsGravity = .resizeAspect
            outgoing.contentsScale = scale
            outgoing.opacity = 1.0
            root.insertSublayer(outgoing, below: cardShadowLayer)

            let outPos = CABasicAnimation(keyPath: "position.x")
            outPos.fromValue = outgoing.position.x
            outPos.toValue = outgoing.position.x - travelX * 1.15
            outPos.duration = duration
            outPos.timingFunction = timing

            let outOpacity = CABasicAnimation(keyPath: "opacity")
            outOpacity.fromValue = 1.0
            outOpacity.toValue = 0.0
            outOpacity.duration = duration * 0.85
            outOpacity.timingFunction = timing

            let outScale = CABasicAnimation(keyPath: "transform.scale")
            outScale.fromValue = 1.0
            outScale.toValue = 0.94
            outScale.duration = duration
            outScale.timingFunction = timing

            let group = CAAnimationGroup()
            group.animations = [outPos, outOpacity, outScale]
            group.duration = duration
            group.fillMode = .forwards
            group.isRemovedOnCompletion = false

            CATransaction.begin()
            CATransaction.setCompletionBlock {
                outgoing.removeFromSuperlayer()
            }
            outgoing.add(group, forKey: "liveframe.lightbox.out")
            CATransaction.commit()
        }

        // Update frame and incoming image immediately, then glide cardShadowLayer smoothly into center
        self.cardSize = newSize
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layoutCardLayers()
        if let image {
            imageLayer.contentsScale = scale
            imageLayer.contents = image
        }
        CATransaction.commit()

        let inPos = CABasicAnimation(keyPath: "position.x")
        inPos.fromValue = cardShadowLayer.position.x + travelX
        inPos.toValue = cardShadowLayer.position.x
        inPos.duration = duration
        inPos.timingFunction = timing

        let inOpacity = CABasicAnimation(keyPath: "opacity")
        inOpacity.fromValue = 0.25
        inOpacity.toValue = 1.0
        inOpacity.duration = duration
        inOpacity.timingFunction = timing

        let inScale = CABasicAnimation(keyPath: "transform.scale")
        inScale.fromValue = 0.96
        inScale.toValue = 1.0
        inScale.duration = duration
        inScale.timingFunction = timing

        let inGroup = CAAnimationGroup()
        inGroup.animations = [inPos, inOpacity, inScale]
        inGroup.duration = duration
        cardShadowLayer.add(inGroup, forKey: "liveframe.lightbox.in")
    }

    func setImage(_ cgImage: CGImage, scale: CGFloat, crossfade: Bool) {
        if crossfade {
            let anim = CATransition()
            anim.type = .fade
            anim.duration = 0.20
            anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            imageLayer.add(anim, forKey: "liveframe.lightbox.fade")
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.contentsScale = scale
        imageLayer.contents = cgImage
        CATransaction.commit()
    }

    func applyZoom(_ newState: ZoomState, animated: Bool) {
        let clamped = ZoomTransformMath.clamped(newState, viewSize: cardMaskLayer.bounds.size)
        self.zoomState = clamped
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        if animated {
            CATransaction.setAnimationDuration(0.20)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        }
        mediaZoomLayer.setAffineTransform(ZoomTransformMath.affineTransform(for: clamped))
        CATransaction.commit()
    }

    func resetZoom(animated: Bool) {
        guard zoomState != .identity else { return }
        applyZoom(.identity, animated: animated)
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

    override func magnify(with event: NSEvent) {
        let localInView = convert(event.locationInWindow, from: nil)
        let localInCard = CGPoint(
            x: localInView.x - cardShadowLayer.frame.origin.x,
            y: localInView.y - cardShadowLayer.frame.origin.y
        )
        let updated = ZoomTransformMath.applyMagnification(
            current: zoomState,
            magnification: event.magnification,
            cursorInView: localInCard,
            viewSize: cardMaskLayer.bounds.size
        )
        if event.phase == .ended || event.phase == .cancelled {
            if updated.scale < ZoomTransformMath.snapToIdentityThreshold {
                applyZoom(.identity, animated: true)
            } else {
                applyZoom(updated, animated: false)
            }
        } else {
            applyZoom(updated, animated: false)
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
