import Foundation
import AppKit
import QuartzCore
import AVFoundation
import CoreImage

public enum WidgetPlaceholderState: Equatable, Sendable {
    case none
    case needsPhotosPermission
    case emptySelection
    case noMediaFound
}

@MainActor
public protocol DesktopWidgetViewDelegate: AnyObject {
    func widgetView(_ view: DesktopWidgetView, hoverChanged isHovered: Bool)
    func widgetView(_ view: DesktopWidgetView, didTriggerSwipe direction: SwipeDirection)
    func widgetViewDidRequestNext(_ view: DesktopWidgetView)
    func widgetViewDidRequestPrevious(_ view: DesktopWidgetView)
    func widgetView(_ view: DesktopWidgetView, didFinishDragTo origin: NSPoint)
    func widgetView(_ view: DesktopWidgetView, didFinishResizeTo frame: NSRect)
    func widgetView(_ view: DesktopWidgetView, didCommitZoom state: ZoomState)
    func widgetViewDidClickMedia(_ view: DesktopWidgetView)
    func widgetViewDidClickPlaceholder(_ view: DesktopWidgetView)
    func widgetViewBuildContextMenu(_ view: DesktopWidgetView) -> NSMenu
}

/// CoreAnimation-backed desktop widget view designed for near-zero idle CPU and GPU usage.
/// Displays a single downsampled CGImage layer at rest and attaches an AVPlayerLayer strictly on demand.
@MainActor
public final class DesktopWidgetView: NSView {
    public weak var delegate: DesktopWidgetViewDelegate?

    private var config: WidgetConfig
    private var currentItem: MediaItem?
    private var hasMultipleItems: Bool = false
    private var isHovered: Bool = false
    private var isVideoPlaying: Bool = false
    private var isDesktopActive: Bool = true
    private var placeholderState: WidgetPlaceholderState = .none

    private var swipeDetector = SwipeDetector()
    private var trackingArea: NSTrackingArea?
    public private(set) var zoomState: ZoomState = .identity
    private var panStartZoomOffset: CGPoint?
    private var globalMagnifyMonitor: Any?
    private var localMagnifyMonitor: Any?
    private var lastMagnifyEventTimestamp: TimeInterval = -1
    private var zoomCommitDebounceTask: Task<Void, Never>?

    private struct ResizeEdges: OptionSet {
        let rawValue: Int
        static let left = ResizeEdges(rawValue: 1 << 0)
        static let right = ResizeEdges(rawValue: 1 << 1)
        static let top = ResizeEdges(rawValue: 1 << 2)
        static let bottom = ResizeEdges(rawValue: 1 << 3)
    }

    // Drag & manual resize tracking
    private var dragStartMouseLocation: NSPoint?
    private var dragStartWindowFrame: NSRect?
    private var activeResizeEdges: ResizeEdges = []
    private var didDrag: Bool = false

    // Subtle bottom-right corner resize grip (shown on hover when in Custom resizable mode)
    private let resizeGripView = NSImageView()
    // Subtle top-right pin badge (shown on hover when current photo is pinned)
    private let pinBadgeView = NSImageView()

    // CoreAnimation layers
    private let cardLayer = CALayer()
    private let mediaContainerLayer = CALayer()
    private let imageLayer = CALayer()
    private let videoContainerLayer = CALayer()
    private let dimOverlayLayer = CALayer()
    private let borderLayer = CALayer()

    private var activePlayerLayer: AVPlayerLayer?
    private var activePlayerToken: UUID?
    private var readyForDisplayObservation: NSKeyValueObservation?

    // Lightweight AppKit overlays
    private let badgeContainer = NSVisualEffectView()
    private let badgeIcon = NSImageView()
    private let badgeLabel = NSTextField(labelWithString: "")

    private let dateContainer = NSVisualEffectView()
    private let dateLabel = NSTextField(labelWithString: "")

    private let prevButton = NSButton()
    private let nextButton = NSButton()

    private let placeholderOverlay = NSView()
    private let placeholderIcon = NSImageView()
    private let placeholderTitle = NSTextField(labelWithString: "")
    private let placeholderSubtitle = NSTextField(labelWithString: "")

    public init(frame frameRect: NSRect, config: WidgetConfig) {
        self.config = config
        super.init(frame: frameRect)
        self.wantsLayer = true
        self.allowedTouchTypes = [.indirect]
        self.layerContentsRedrawPolicy = .onSetNeedsDisplay
        setupLayers()
        setupOverlays()
        applyConfig(config)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not implemented")
    }

    private func setupLayers() {
        guard let root = self.layer else { return }
        root.backgroundColor = NSColor.clear.cgColor
        root.masksToBounds = false

        cardLayer.cornerRadius = config.size.cornerRadius
        cardLayer.cornerCurve = .continuous
        cardLayer.masksToBounds = true
        cardLayer.backgroundColor = NSColor(calibratedWhite: 0.10, alpha: 0.88).cgColor
        root.addSublayer(cardLayer)

        mediaContainerLayer.masksToBounds = true
        cardLayer.addSublayer(mediaContainerLayer)

        imageLayer.contentsGravity = .resizeAspectFill
        imageLayer.masksToBounds = true
        imageLayer.minificationFilter = .trilinear
        imageLayer.magnificationFilter = .linear
        mediaContainerLayer.addSublayer(imageLayer)

        videoContainerLayer.masksToBounds = true
        mediaContainerLayer.addSublayer(videoContainerLayer)

        dimOverlayLayer.backgroundColor = NSColor.black.cgColor
        dimOverlayLayer.opacity = 0
        cardLayer.addSublayer(dimOverlayLayer)

        borderLayer.cornerRadius = config.size.cornerRadius
        borderLayer.cornerCurve = .continuous
        borderLayer.borderWidth = 1.0
        borderLayer.borderColor = NSColor.white.withAlphaComponent(0.22).cgColor
        borderLayer.backgroundColor = NSColor.clear.cgColor
        root.addSublayer(borderLayer)
    }

    private func setupOverlays() {
        // Live / Video frosted glass pill (top-left)
        badgeContainer.material = .hudWindow
        badgeContainer.blendingMode = .withinWindow
        badgeContainer.state = .active
        badgeContainer.wantsLayer = true
        badgeContainer.layer?.cornerRadius = 10
        badgeContainer.layer?.cornerCurve = .continuous
        badgeContainer.layer?.masksToBounds = true
        badgeContainer.layer?.borderWidth = 0.5
        badgeContainer.layer?.borderColor = NSColor.white.withAlphaComponent(0.25).cgColor
        badgeContainer.alphaValue = 0
        badgeContainer.isHidden = true

        badgeIcon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
        badgeIcon.contentTintColor = .white

        badgeLabel.font = NSFont.systemFont(ofSize: 10, weight: .semibold)
        badgeLabel.textColor = .white
        badgeLabel.lineBreakMode = .byTruncatingTail

        let badgeStack = NSStackView(views: [badgeIcon, badgeLabel])
        badgeStack.orientation = .horizontal
        badgeStack.spacing = 4
        badgeStack.alignment = .centerY
        badgeStack.edgeInsets = NSEdgeInsets(top: 3, left: 7, bottom: 3, right: 8)
        badgeStack.translatesAutoresizingMaskIntoConstraints = false
        badgeContainer.addSubview(badgeStack)
        NSLayoutConstraint.activate([
            badgeStack.leadingAnchor.constraint(equalTo: badgeContainer.leadingAnchor),
            badgeStack.trailingAnchor.constraint(equalTo: badgeContainer.trailingAnchor),
            badgeStack.topAnchor.constraint(equalTo: badgeContainer.topAnchor),
            badgeStack.bottomAnchor.constraint(equalTo: badgeContainer.bottomAnchor)
        ])

        badgeContainer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(badgeContainer)
        NSLayoutConstraint.activate([
            badgeContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            badgeContainer.topAnchor.constraint(equalTo: topAnchor, constant: 12)
        ])

        // Date overlay pill (bottom-left)
        dateContainer.material = .hudWindow
        dateContainer.blendingMode = .withinWindow
        dateContainer.state = .active
        dateContainer.wantsLayer = true
        dateContainer.layer?.cornerRadius = 9
        dateContainer.layer?.cornerCurve = .continuous
        dateContainer.layer?.masksToBounds = true
        dateContainer.alphaValue = 0
        dateContainer.isHidden = true

        dateLabel.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        dateLabel.textColor = .white
        dateLabel.translatesAutoresizingMaskIntoConstraints = false
        dateContainer.addSubview(dateLabel)
        NSLayoutConstraint.activate([
            dateLabel.leadingAnchor.constraint(equalTo: dateContainer.leadingAnchor, constant: 8),
            dateLabel.trailingAnchor.constraint(equalTo: dateContainer.trailingAnchor, constant: -8),
            dateLabel.topAnchor.constraint(equalTo: dateContainer.topAnchor, constant: 3),
            dateLabel.bottomAnchor.constraint(equalTo: dateContainer.bottomAnchor, constant: -3)
        ])

        dateContainer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(dateContainer)
        NSLayoutConstraint.activate([
            dateContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            dateContainer.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12)
        ])

        // Subtle hover chevron buttons
        configureNavButton(prevButton, symbolName: "chevron.left", action: #selector(handlePrevClick))
        configureNavButton(nextButton, symbolName: "chevron.right", action: #selector(handleNextClick))
        addSubview(prevButton)
        addSubview(nextButton)

        // Subtle corner resize grip for Custom resizable mode
        resizeGripView.image = NSImage(systemSymbolName: "arrow.up.left.and.arrow.down.right", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold))
        resizeGripView.contentTintColor = NSColor.white.withAlphaComponent(0.9)
        resizeGripView.wantsLayer = true
        resizeGripView.layer?.cornerRadius = 9
        resizeGripView.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.42).cgColor
        resizeGripView.translatesAutoresizingMaskIntoConstraints = false
        resizeGripView.alphaValue = 0
        resizeGripView.isHidden = true
        addSubview(resizeGripView)

        // Subtle top-right pin badge when current photo is pinned
        pinBadgeView.image = NSImage(systemSymbolName: "pin.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold))
        pinBadgeView.contentTintColor = NSColor.systemYellow
        pinBadgeView.wantsLayer = true
        pinBadgeView.layer?.cornerRadius = 10
        pinBadgeView.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.48).cgColor
        pinBadgeView.translatesAutoresizingMaskIntoConstraints = false
        pinBadgeView.alphaValue = 0
        pinBadgeView.isHidden = true
        addSubview(pinBadgeView)

        NSLayoutConstraint.activate([
            prevButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            prevButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            prevButton.widthAnchor.constraint(equalToConstant: 26),
            prevButton.heightAnchor.constraint(equalToConstant: 26),

            nextButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            nextButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            nextButton.widthAnchor.constraint(equalToConstant: 26),
            nextButton.heightAnchor.constraint(equalToConstant: 26),

            resizeGripView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            resizeGripView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            resizeGripView.widthAnchor.constraint(equalToConstant: 20),
            resizeGripView.heightAnchor.constraint(equalToConstant: 20),

            pinBadgeView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            pinBadgeView.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            pinBadgeView.widthAnchor.constraint(equalToConstant: 20),
            pinBadgeView.heightAnchor.constraint(equalToConstant: 20)
        ])

        // Placeholder overlay (when empty or waiting for Photos authorization)
        placeholderOverlay.wantsLayer = true
        placeholderOverlay.translatesAutoresizingMaskIntoConstraints = false
        placeholderOverlay.isHidden = true

        placeholderIcon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 28, weight: .regular)
        placeholderIcon.contentTintColor = NSColor.white.withAlphaComponent(0.75)

        placeholderTitle.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        placeholderTitle.textColor = NSColor.white.withAlphaComponent(0.92)
        placeholderTitle.alignment = .center
        placeholderTitle.maximumNumberOfLines = 2
        placeholderTitle.lineBreakMode = .byWordWrapping

        placeholderSubtitle.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        placeholderSubtitle.textColor = NSColor.white.withAlphaComponent(0.68)
        placeholderSubtitle.alignment = .center
        placeholderSubtitle.maximumNumberOfLines = 3
        placeholderSubtitle.lineBreakMode = .byWordWrapping

        let stack = NSStackView(views: [placeholderIcon, placeholderTitle, placeholderSubtitle])
        stack.orientation = .vertical
        stack.spacing = 6
        stack.alignment = .centerX
        stack.translatesAutoresizingMaskIntoConstraints = false
        placeholderOverlay.addSubview(stack)
        addSubview(placeholderOverlay)

        NSLayoutConstraint.activate([
            placeholderOverlay.leadingAnchor.constraint(equalTo: leadingAnchor),
            placeholderOverlay.trailingAnchor.constraint(equalTo: trailingAnchor),
            placeholderOverlay.topAnchor.constraint(equalTo: topAnchor),
            placeholderOverlay.bottomAnchor.constraint(equalTo: bottomAnchor),

            stack.centerXAnchor.constraint(equalTo: placeholderOverlay.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: placeholderOverlay.centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: placeholderOverlay.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: placeholderOverlay.trailingAnchor, constant: -16)
        ])
    }

    private func configureNavButton(_ button: NSButton, symbolName: String, action: Selector) {
        button.bezelStyle = .regularSquare
        button.isBordered = false
        button.wantsLayer = true
        button.layer?.cornerRadius = 13
        button.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.45).cgColor
        button.layer?.borderWidth = 0.5
        button.layer?.borderColor = NSColor.white.withAlphaComponent(0.25).cgColor
        let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12, weight: .bold))
        button.image = img
        button.contentTintColor = .white
        button.target = self
        button.action = action
        button.translatesAutoresizingMaskIntoConstraints = false
        button.alphaValue = 0
        button.isHidden = true
    }

    @objc private func handlePrevClick() {
        delegate?.widgetViewDidRequestPrevious(self)
    }

    @objc private func handleNextClick() {
        delegate?.widgetViewDidRequestNext(self)
    }

    // MARK: - Layout & Tracking Areas

    public override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        cardLayer.frame = bounds
        mediaContainerLayer.setAffineTransform(.identity)
        mediaContainerLayer.frame = cardLayer.bounds
        imageLayer.frame = mediaContainerLayer.bounds
        videoContainerLayer.frame = mediaContainerLayer.bounds
        activePlayerLayer?.frame = videoContainerLayer.bounds
        zoomState = ZoomTransformMath.clamped(zoomState, viewSize: cardLayer.bounds.size)
        mediaContainerLayer.setAffineTransform(ZoomTransformMath.affineTransform(for: zoomState))
        dimOverlayLayer.frame = cardLayer.bounds
        borderLayer.frame = bounds
        CATransaction.commit()
    }

    public func applyZoomState(_ newState: ZoomState, animated: Bool) {
        let clamped = ZoomTransformMath.clamped(newState, viewSize: cardLayer.bounds.size)
        self.zoomState = clamped
        let transform = ZoomTransformMath.affineTransform(for: clamped)
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        if animated {
            CATransaction.setAnimationDuration(0.20)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        }
        mediaContainerLayer.setAffineTransform(transform)
        CATransaction.commit()
    }

    public func resetZoom(animated: Bool) {
        guard zoomState != .identity else { return }
        applyZoomState(.identity, animated: animated)
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    // MARK: - Public Updates

    public func applyConfig(_ newConfig: WidgetConfig) {
        self.config = newConfig
        self.swipeDetector.invertDirection = newConfig.invertSwipeDirection

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let gravity: CALayerContentsGravity = (newConfig.fillMode == .fill) ? .resizeAspectFill : .resizeAspect
        imageLayer.contentsGravity = gravity
        activePlayerLayer?.videoGravity = (newConfig.fillMode == .fill) ? .resizeAspectFill : .resizeAspect
        cardLayer.cornerRadius = newConfig.size.cornerRadius
        borderLayer.cornerRadius = newConfig.size.cornerRadius
        CATransaction.commit()

        updateTintAppearance(animated: false)
        updateOverlaysVisibility(animated: false)
    }

    public func setDesktopActive(_ active: Bool) {
        guard isDesktopActive != active else { return }
        isDesktopActive = active
        updateTintAppearance(animated: true)
    }

    public func setPlaceholder(_ state: WidgetPlaceholderState) {
        self.placeholderState = state
        let l10n = L10n.shared
        switch state {
        case .none:
            placeholderOverlay.isHidden = true
        case .needsPhotosPermission:
            placeholderOverlay.isHidden = false
            placeholderIcon.image = NSImage(systemSymbolName: "photo.on.rectangle.angled", accessibilityDescription: nil)
            placeholderTitle.stringValue = l10n.t("widget.permission.title")
            placeholderSubtitle.stringValue = l10n.t("widget.permission.subtitle")
            clearImage()
        case .emptySelection:
            placeholderOverlay.isHidden = false
            placeholderIcon.image = NSImage(systemSymbolName: "photo.badge.plus", accessibilityDescription: nil)
            placeholderTitle.stringValue = l10n.t("widget.empty.title")
            placeholderSubtitle.stringValue = l10n.t("widget.empty.subtitle")
            clearImage()
        case .noMediaFound:
            placeholderOverlay.isHidden = false
            placeholderIcon.image = NSImage(systemSymbolName: "photo.stack", accessibilityDescription: nil)
            placeholderTitle.stringValue = l10n.t("widget.no_items.title")
            placeholderSubtitle.stringValue = l10n.t("widget.no_items.subtitle")
            clearImage()
        }
        updateOverlaysVisibility(animated: false)
    }

    public var currentDisplayedImage: CGImage? {
        imageLayer.contents as! CGImage?
    }

    public func clearImage() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.contents = nil
        CATransaction.commit()
    }

    public func displayImage(
        _ cgImage: CGImage,
        item: MediaItem,
        hasMultipleItems: Bool,
        transition: TransitionStyle,
        slideDirection: SwipeDirection? = nil
    ) {
        let isDifferentItem = (self.currentItem?.id != item.id)
        self.currentItem = item
        self.hasMultipleItems = hasMultipleItems
        self.placeholderState = .none
        self.placeholderOverlay.isHidden = true

        if isDifferentItem {
            resetZoom(animated: false)
        }

        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0

        switch transition {
        case .instant:
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            imageLayer.contentsScale = scale
            imageLayer.contents = cgImage
            CATransaction.commit()

        case .crossfade:
            let anim = CATransition()
            anim.type = .fade
            anim.duration = 0.32
            anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            imageLayer.add(anim, forKey: "liveframe.fade")
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            imageLayer.contentsScale = scale
            imageLayer.contents = cgImage
            CATransaction.commit()

        case .slide:
            let anim = CATransition()
            anim.type = .push
            anim.subtype = (slideDirection == .previous) ? .fromLeft : .fromRight
            anim.duration = 0.28
            anim.timingFunction = CAMediaTimingFunction(name: .easeOut)
            imageLayer.add(anim, forKey: "liveframe.slide")
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            imageLayer.contentsScale = scale
            imageLayer.contents = cgImage
            CATransaction.commit()
        }

        refreshItemMetadataLabels()
        updateOverlaysVisibility(animated: true)
    }

    // MARK: - On-Demand Video Layer Attachment

    public func attachVideoPlayer(_ player: AVPlayer) {
        detachVideoPlayer(animated: false)

        let playerLayer = AVPlayerLayer(player: player)
        playerLayer.frame = videoContainerLayer.bounds
        playerLayer.contentsScale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        playerLayer.videoGravity = (config.fillMode == .fill) ? .resizeAspectFill : .resizeAspect
        // Start at 0.01 instead of 0.0 so WindowServer does not cull rendering before isReadyForDisplay fires
        playerLayer.opacity = 0.01
        videoContainerLayer.addSublayer(playerLayer)
        let token = UUID()
        self.activePlayerToken = token
        self.activePlayerLayer = playerLayer
        self.isVideoPlaying = true

        // Fade in cleanly as soon as the first decoded video frame is ready (zero black flash)
        readyForDisplayObservation = playerLayer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] layer, _ in
            guard layer.isReadyForDisplay else { return }
            Task { @MainActor [weak self] in
                self?.revealActivePlayerLayer(token: token)
            }
        }

        // Safety fallback in case KVO is coalesced while frames are already decoding
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard let self, self.activePlayerToken == token else { return }
            if self.activePlayerLayer?.opacity ?? 1.0 < 0.99 {
                self.revealActivePlayerLayer(token: token)
            }
        }
    }

    private func revealActivePlayerLayer(token: UUID) {
        guard self.activePlayerToken == token, let activeLayer = self.activePlayerLayer else { return }
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.18)
        activeLayer.opacity = 1.0
        CATransaction.commit()
        self.updateOverlaysVisibility(animated: true)
    }

    public func detachVideoPlayer(animated: Bool) {
        readyForDisplayObservation?.invalidate()
        readyForDisplayObservation = nil
        activePlayerToken = nil
        isVideoPlaying = false

        guard let layer = activePlayerLayer else { return }
        activePlayerLayer = nil

        if animated {
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.16)
            CATransaction.setCompletionBlock {
                layer.player = nil
                layer.removeFromSuperlayer()
            }
            layer.opacity = 0
            CATransaction.commit()
        } else {
            layer.player = nil
            layer.removeFromSuperlayer()
        }
        updateOverlaysVisibility(animated: animated)
    }

    // MARK: - Overlays & Tinting

    private func refreshItemMetadataLabels() {
        let l10n = L10n.shared
        guard let item = currentItem else {
            badgeContainer.isHidden = true
            dateContainer.isHidden = true
            return
        }

        switch item.kind {
        case .livePhoto:
            badgeIcon.image = NSImage(systemSymbolName: "livephoto", accessibilityDescription: nil)
            badgeLabel.stringValue = l10n.t("widget.badge.live")
        case .video:
            badgeIcon.image = NSImage(systemSymbolName: "play.fill", accessibilityDescription: nil)
            badgeLabel.stringValue = l10n.t("widget.badge.video")
        case .photo:
            badgeLabel.stringValue = ""
        }

        if let date = item.creationDate {
            dateLabel.stringValue = l10n.formatDate(date)
        } else {
            dateLabel.stringValue = ""
        }
    }

    public func refreshLocalizedLabels() {
        refreshItemMetadataLabels()
        if placeholderState != .none {
            setPlaceholder(placeholderState)
        }
    }

    private func updateOverlaysVisibility(animated: Bool) {
        let hasMedia = (currentItem != nil && placeholderState == .none)

        // Badge visibility
        let isDynamicMedia = (currentItem?.kind == .livePhoto || currentItem?.kind == .video)
        let showBadge: Bool
        if !hasMedia || !isDynamicMedia {
            showBadge = false
        } else {
            switch config.badgeVisibility {
            case .never: showBadge = false
            case .onHover: showBadge = isHovered
            case .always: showBadge = true
            }
        }

        // Date overlay visibility
        let hasDate = (currentItem?.creationDate != nil)
        let showDate: Bool
        if !hasMedia || !hasDate {
            showDate = false
        } else {
            switch config.dateOverlayVisibility {
            case .never: showDate = false
            case .onHover: showDate = isHovered
            case .always: showDate = true
            }
        }

        // Hover arrows, manual resize grip & pin indicator
        let showArrows = hasMedia && hasMultipleItems && config.showHoverArrows && isHovered
        let showResizeGrip = (config.size == .custom) && !config.isPositionLocked && config.showResizeGrip && isHovered
        let showPinBadge = hasMedia && (config.pinnedItemID != nil && config.pinnedItemID == currentItem?.id) && isHovered

        // Highlight badge subtly while actively playing Live Photo / video
        badgeIcon.contentTintColor = isVideoPlaying ? NSColor.systemYellow : NSColor.white

        let applyBlock = {
            self.badgeContainer.isHidden = !showBadge && self.badgeContainer.alphaValue == 0
            self.badgeContainer.alphaValue = showBadge ? 1.0 : 0.0

            self.dateContainer.isHidden = !showDate && self.dateContainer.alphaValue == 0
            self.dateContainer.alphaValue = showDate ? 1.0 : 0.0

            self.prevButton.isHidden = !showArrows && self.prevButton.alphaValue == 0
            self.prevButton.alphaValue = showArrows ? 0.92 : 0.0

            self.nextButton.isHidden = !showArrows && self.nextButton.alphaValue == 0
            self.nextButton.alphaValue = showArrows ? 0.92 : 0.0

            self.resizeGripView.isHidden = !showResizeGrip && self.resizeGripView.alphaValue == 0
            self.resizeGripView.alphaValue = showResizeGrip ? 0.88 : 0.0

            self.pinBadgeView.isHidden = !showPinBadge && self.pinBadgeView.alphaValue == 0
            self.pinBadgeView.alphaValue = showPinBadge ? 0.92 : 0.0
        }

        if animated {
            if showBadge { badgeContainer.isHidden = false }
            if showDate { dateContainer.isHidden = false }
            if showArrows {
                prevButton.isHidden = false
                nextButton.isHidden = false
            }
            if showResizeGrip {
                resizeGripView.isHidden = false
            }
            if showPinBadge {
                pinBadgeView.isHidden = false
            }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.18
                applyBlock()
            }, completionHandler: { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if !showBadge { self.badgeContainer.isHidden = true }
                    if !showDate { self.dateContainer.isHidden = true }
                    if !showArrows {
                        self.prevButton.isHidden = true
                        self.nextButton.isHidden = true
                    }
                    if !showResizeGrip {
                        self.resizeGripView.isHidden = true
                    }
                    if !showPinBadge {
                        self.pinBadgeView.isHidden = true
                    }
                }
            })
        } else {
            badgeContainer.isHidden = !showBadge
            badgeContainer.alphaValue = showBadge ? 1.0 : 0.0
            dateContainer.isHidden = !showDate
            dateContainer.alphaValue = showDate ? 1.0 : 0.0
            prevButton.isHidden = !showArrows
            prevButton.alphaValue = showArrows ? 0.92 : 0.0
            nextButton.isHidden = !showArrows
            nextButton.alphaValue = showArrows ? 0.92 : 0.0
            resizeGripView.isHidden = !showResizeGrip
            resizeGripView.alphaValue = showResizeGrip ? 0.88 : 0.0
            pinBadgeView.isHidden = !showPinBadge
            pinBadgeView.alphaValue = showPinBadge ? 0.92 : 0.0
        }
    }

    private func updateTintAppearance(animated: Bool) {
        let shouldApplyInactiveLook = !isDesktopActive && !isHovered

        CATransaction.begin()
        CATransaction.setAnimationDuration(animated ? 0.25 : 0.0)
        switch config.desktopTintMode {
        case .alwaysColor:
            dimOverlayLayer.opacity = 0
            mediaContainerLayer.filters = nil

        case .subtleDim:
            dimOverlayLayer.opacity = shouldApplyInactiveLook ? 0.24 : 0
            mediaContainerLayer.filters = nil

        case .monochromeWhenInactive:
            dimOverlayLayer.opacity = shouldApplyInactiveLook ? 0.14 : 0
            if shouldApplyInactiveLook {
                if let filter = CIFilter(name: "CIColorControls") {
                    filter.setValue(0.0, forKey: kCIInputSaturationKey)
                    filter.setValue(0.95, forKey: kCIInputContrastKey)
                    mediaContainerLayer.filters = [filter]
                }
            } else {
                mediaContainerLayer.filters = nil
            }
        }
        CATransaction.commit()
    }

    // MARK: - Mouse, Hover, Drag, Pinch-to-Zoom & 2-Finger Trackpad Swipe

    public override var acceptsFirstResponder: Bool { true }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.makeFirstResponder(self)
    }

    public override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            removeMagnifyMonitors()
        }
    }

    private func installMagnifyMonitors() {
        guard globalMagnifyMonitor == nil && localMagnifyMonitor == nil else { return }

        globalMagnifyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .magnify) { [weak self] event in
            Task { @MainActor [weak self] in
                self?.handleMagnifyEvent(event)
            }
        }

        localMagnifyMonitor = NSEvent.addLocalMonitorForEvents(matching: .magnify) { [weak self] event in
            guard let self, self.isHovered, self.currentItem != nil, self.placeholderState == .none else {
                return event
            }
            self.handleMagnifyEvent(event)
            return nil
        }
    }

    private func removeMagnifyMonitors() {
        zoomCommitDebounceTask?.cancel()
        zoomCommitDebounceTask = nil
        if let mon = globalMagnifyMonitor {
            NSEvent.removeMonitor(mon)
            globalMagnifyMonitor = nil
        }
        if let mon = localMagnifyMonitor {
            NSEvent.removeMonitor(mon)
            localMagnifyMonitor = nil
        }
    }

    private func handleMagnifyEvent(_ event: NSEvent) {
        guard isHovered, currentItem != nil, placeholderState == .none, let win = window else { return }
        // Deduplicate if both responder chain and event monitor see the exact same NSEvent
        guard event.timestamp != lastMagnifyEventTimestamp else { return }
        lastMagnifyEventTimestamp = event.timestamp

        let screenPoint = NSEvent.mouseLocation
        let winPoint = win.convertPoint(fromScreen: screenPoint)
        let localPoint = convert(winPoint, from: nil)

        let updated = ZoomTransformMath.applyMagnification(
            current: zoomState,
            magnification: event.magnification,
            cursorInView: localPoint,
            viewSize: cardLayer.bounds.size
        )

        if event.phase == .ended || event.phase == .cancelled {
            zoomCommitDebounceTask?.cancel()
            zoomCommitDebounceTask = nil
            commitZoomState(updated)
        } else {
            applyZoomState(updated, animated: false)
            // Fallback debounced commit in case a global monitor omits .ended phase
            zoomCommitDebounceTask?.cancel()
            zoomCommitDebounceTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 200_000_000)
                guard !Task.isCancelled, let self else { return }
                self.commitZoomState(self.zoomState)
            }
        }
    }

    private func commitZoomState(_ state: ZoomState) {
        if state.scale < ZoomTransformMath.snapToIdentityThreshold {
            applyZoomState(.identity, animated: true)
            delegate?.widgetView(self, didCommitZoom: .identity)
        } else {
            applyZoomState(state, animated: false)
            delegate?.widgetView(self, didCommitZoom: state)
        }
    }

    public override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        guard !isHovered else { return }
        isHovered = true
        installMagnifyMonitors()
        updateTintAppearance(animated: true)
        updateOverlaysVisibility(animated: true)
        delegate?.widgetView(self, hoverChanged: true)
    }

    private var canManuallyResize: Bool {
        config.size == .custom && !config.isPositionLocked
    }

    private func hitTestResizeEdges(at localPoint: NSPoint) -> ResizeEdges {
        guard canManuallyResize else { return [] }
        let edgeMargin: CGFloat = 14.0
        let cornerMargin: CGFloat = 24.0
        var edges: ResizeEdges = []

        if localPoint.x <= edgeMargin { edges.insert(.left) }
        else if localPoint.x >= bounds.width - edgeMargin { edges.insert(.right) }

        if localPoint.y <= edgeMargin { edges.insert(.bottom) }
        else if localPoint.y >= bounds.height - edgeMargin { edges.insert(.top) }

        // Generous bottom-right corner grab area matching the grip icon
        if localPoint.x >= bounds.width - cornerMargin && localPoint.y <= cornerMargin {
            edges.insert(.right)
            edges.insert(.bottom)
        }
        return edges
    }

    private func updateCursor(for edges: ResizeEdges) {
        if edges.isEmpty {
            NSCursor.arrow.set()
            return
        }
        let horizontal = edges.contains(.left) || edges.contains(.right)
        let vertical = edges.contains(.top) || edges.contains(.bottom)
        if horizontal && vertical {
            NSCursor.crosshair.set()
        } else if horizontal {
            NSCursor.resizeLeftRight.set()
        } else {
            NSCursor.resizeUpDown.set()
        }
    }

    public override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        guard canManuallyResize else { return }
        let local = convert(event.locationInWindow, from: nil)
        updateCursor(for: hitTestResizeEdges(at: local))
    }

    public override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        guard isHovered else { return }
        isHovered = false
        removeMagnifyMonitors()
        NSCursor.arrow.set()
        swipeDetector.reset()
        updateTintAppearance(animated: true)
        updateOverlaysVisibility(animated: true)
        delegate?.widgetView(self, hoverChanged: false)
    }

    public override func scrollWheel(with event: NSEvent) {
        guard config.enableTwoFingerSwipe, hasMultipleItems else {
            super.scrollWheel(with: event)
            return
        }
        let sample = SwipeDetector.sample(from: event)
        if let direction = swipeDetector.process(sample) {
            delegate?.widgetView(self, didTriggerSwipe: direction)
        }
    }

    public override func magnify(with event: NSEvent) {
        handleMagnifyEvent(event)
    }

    public override func mouseDown(with event: NSEvent) {
        dragStartMouseLocation = NSEvent.mouseLocation
        dragStartWindowFrame = window?.frame
        panStartZoomOffset = zoomState.offset
        let local = convert(event.locationInWindow, from: nil)
        activeResizeEdges = hitTestResizeEdges(at: local)
        didDrag = false
    }

    public override func mouseDragged(with event: NSEvent) {
        guard let startMouse = dragStartMouseLocation,
              let startFrame = dragStartWindowFrame,
              let win = window else {
            return
        }
        let currentMouse = NSEvent.mouseLocation
        let dx = currentMouse.x - startMouse.x
        let dy = currentMouse.y - startMouse.y
        if !didDrag && hypot(dx, dy) < 4.0 {
            return
        }

        // When widget position is locked and zoomed in, dragging pans smoothly inside the zoomed photo.
        if config.isPositionLocked {
            guard zoomState.isZoomed, let startOffset = panStartZoomOffset else { return }
            didDrag = true
            let base = ZoomState(scale: zoomState.scale, offset: startOffset)
            let panned = ZoomTransformMath.applyPan(
                current: base,
                delta: CGPoint(x: dx, y: dy),
                viewSize: cardLayer.bounds.size
            )
            applyZoomState(panned, animated: false)
            return
        }

        didDrag = true

        if !activeResizeEdges.isEmpty {
            let minDim = WidgetConfig.minCustomDimension
            let maxDim = WidgetConfig.maxCustomDimension
            var newFrame = startFrame

            if activeResizeEdges.contains(.right) {
                newFrame.size.width = min(max(startFrame.width + dx, minDim), maxDim)
            } else if activeResizeEdges.contains(.left) {
                let targetW = min(max(startFrame.width - dx, minDim), maxDim)
                newFrame.origin.x = startFrame.maxX - targetW
                newFrame.size.width = targetW
            }

            if activeResizeEdges.contains(.top) {
                newFrame.size.height = min(max(startFrame.height + dy, minDim), maxDim)
            } else if activeResizeEdges.contains(.bottom) {
                let targetH = min(max(startFrame.height - dy, minDim), maxDim)
                newFrame.origin.y = startFrame.maxY - targetH
                newFrame.size.height = targetH
            }

            let clampedOrigin = DesktopWidgetWindow.clampOrigin(
                newFrame.origin,
                size: newFrame.size,
                screen: win.screen ?? NSScreen.main
            )
            newFrame.origin = clampedOrigin
            win.setFrame(newFrame, display: true, animate: false)
            win.invalidateShadow()
            return
        }

        let proposed = NSPoint(x: startFrame.origin.x + dx, y: startFrame.origin.y + dy)
        let clamped = DesktopWidgetWindow.clampOrigin(proposed, size: win.frame.size, screen: win.screen ?? NSScreen.main)
        win.setFrameOrigin(clamped)
    }

    public override func mouseUp(with event: NSEvent) {
        let wasResizing = !activeResizeEdges.isEmpty
        defer {
            dragStartMouseLocation = nil
            dragStartWindowFrame = nil
            panStartZoomOffset = nil
            activeResizeEdges = []
            NSCursor.arrow.set()
        }

        if didDrag, let win = window {
            if config.isPositionLocked && zoomState.isZoomed {
                delegate?.widgetView(self, didCommitZoom: zoomState)
                return
            }
            if wasResizing {
                var rounded = win.frame
                rounded.size.width = rounded.size.width.rounded()
                rounded.size.height = rounded.size.height.rounded()
                win.setFrame(rounded, display: true, animate: false)
                win.invalidateShadow()
                delegate?.widgetView(self, didFinishResizeTo: rounded)
                return
            }

            let finalOrigin: NSPoint
            if config.snapToGrid {
                finalOrigin = DesktopWidgetWindow.snappedOrigin(
                    win.frame.origin,
                    size: win.frame.size,
                    screen: win.screen ?? NSScreen.main
                )
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.14
                    win.animator().setFrameOrigin(finalOrigin)
                }
            } else {
                finalOrigin = win.frame.origin
            }
            delegate?.widgetView(self, didFinishDragTo: finalOrigin)
        } else if placeholderState != .none {
            delegate?.widgetViewDidClickPlaceholder(self)
        } else if currentItem != nil {
            delegate?.widgetViewDidClickMedia(self)
        }
    }

    public override func menu(for event: NSEvent) -> NSMenu? {
        delegate?.widgetViewBuildContextMenu(self)
    }

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }
}
