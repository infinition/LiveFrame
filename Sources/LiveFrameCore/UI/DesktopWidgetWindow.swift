import Foundation
import AppKit

/// Borderless, non-activating desktop-level panel that sits on the macOS Desktop
/// alongside native WidgetKit widgets without stealing focus or appearing in Cmd+Tab.
public final class DesktopWidgetWindow: NSPanel {
    public init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        // Sit directly above desktop icons/wallpaper, strictly behind all regular app windows.
        let desktopIconLevel = Int(CGWindowLevelForKey(.desktopIconWindow))
        self.level = NSWindow.Level(rawValue: desktopIconLevel + 1)

        self.isFloatingPanel = false
        self.becomesKeyOnlyIfNeeded = true
        self.hidesOnDeactivate = false
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = true
        self.isMovable = false // Handled smoothly in DesktopWidgetView for lock + magnetic snap
        self.acceptsMouseMovedEvents = true
        self.ignoresMouseEvents = false
        self.isReleasedWhenClosed = false
        self.animationBehavior = .none

        self.collectionBehavior = [
            .canJoinAllSpaces,
            .stationary,
            .ignoresCycle,
            .fullScreenAuxiliary
        ]
    }

    // Allowing key status on a .nonactivatingPanel with becomesKeyOnlyIfNeeded = true
    // lets macOS WindowServer route trackpad .magnify (pinch-to-zoom) gestures to the widget
    // without stealing focus from the user's active application.
    public override var canBecomeKey: Bool { true }
    public override var canBecomeMain: Bool { false }

    public func applySpaceBehavior(_ behavior: SpaceBehavior) {
        switch behavior {
        case .allSpaces:
            self.collectionBehavior = [
                .canJoinAllSpaces,
                .stationary,
                .ignoresCycle,
                .fullScreenAuxiliary
            ]
        case .assignedSpaceOnly:
            // Omitting .canJoinAllSpaces pins the widget strictly to its current virtual desktop (Space)
            self.collectionBehavior = [
                .stationary,
                .ignoresCycle,
                .fullScreenAuxiliary
            ]
        }
    }

    /// Computes a resized frame whose bottom edge (`minY`) and chosen bottom corner (`minX` or `maxX`)
    /// remain fixed across portrait/landscape photo transitions.
    public static func anchoredFrame(
        from oldFrame: NSRect,
        newSize: CGSize,
        anchor: AdaptiveAnchorCorner,
        screen: NSScreen?
    ) -> NSRect {
        let originX: CGFloat
        switch anchor {
        case .bottomLeft:
            originX = oldFrame.minX
        case .bottomRight:
            originX = oldFrame.maxX - newSize.width
        }
        let originY = oldFrame.minY
        let clampedOrigin = clampOrigin(NSPoint(x: originX, y: originY), size: newSize, screen: screen)
        return NSRect(origin: clampedOrigin, size: newSize)
    }

    public func applyFrameSize(
        _ newSize: CGSize,
        anchor: AdaptiveAnchorCorner? = nil,
        animated: Bool = false
    ) {
        let oldFrame = self.frame
        let targetFrame: NSRect
        if let anchor {
            targetFrame = Self.anchoredFrame(
                from: oldFrame,
                newSize: newSize,
                anchor: anchor,
                screen: self.screen ?? NSScreen.main
            )
        } else {
            let newOrigin = NSPoint(x: oldFrame.origin.x, y: oldFrame.maxY - newSize.height)
            let clampedOrigin = Self.clampOrigin(newOrigin, size: newSize, screen: self.screen ?? NSScreen.main)
            targetFrame = NSRect(origin: clampedOrigin, size: newSize)
        }

        if abs(oldFrame.width - targetFrame.width) < 0.5 && abs(oldFrame.height - targetFrame.height) < 0.5
            && abs(oldFrame.origin.x - targetFrame.origin.x) < 0.5 && abs(oldFrame.origin.y - targetFrame.origin.y) < 0.5 {
            return
        }
        if animated {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.24
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                self.animator().setFrame(targetFrame, display: true)
            }, completionHandler: { [weak self] in
                Task { @MainActor [weak self] in
                    self?.invalidateShadow()
                }
            })
        } else {
            self.setFrame(targetFrame, display: true, animate: false)
            self.invalidateShadow()
        }
    }

    public func applyWidgetSize(_ size: WidgetSize, keepTopLeft: Bool = true) {
        applyFrameSize(size.dimensions, anchor: nil, animated: false)
    }

    public static func clampOrigin(_ origin: NSPoint, size: NSSize, screen: NSScreen?) -> NSPoint {
        guard let screen else { return origin }
        let visible = screen.visibleFrame.insetBy(dx: 12, dy: 12)
        let minX = visible.minX
        let maxX = max(minX, visible.maxX - size.width)
        let minY = visible.minY
        let maxY = max(minY, visible.maxY - size.height)
        return NSPoint(
            x: min(max(origin.x, minX), maxX),
            y: min(max(origin.y, minY), maxY)
        )
    }

    public static func snappedOrigin(_ origin: NSPoint, size: NSSize, screen: NSScreen?, gridStep: CGFloat = 16) -> NSPoint {
        guard let screen else { return origin }
        let visible = screen.visibleFrame.insetBy(dx: 16, dy: 16)
        var x = origin.x
        var y = origin.y

        // Magnetic snap to edges within 20pt
        let edgeSnap: CGFloat = 20
        if abs(x - visible.minX) < edgeSnap { x = visible.minX }
        else if abs((x + size.width) - visible.maxX) < edgeSnap { x = visible.maxX - size.width }
        else { x = visible.minX + ((x - visible.minX) / gridStep).rounded() * gridStep }

        if abs(y - visible.minY) < edgeSnap { y = visible.minY }
        else if abs((y + size.height) - visible.maxY) < edgeSnap { y = visible.maxY - size.height }
        else { y = visible.maxY - size.height - (((visible.maxY - size.height) - y) / gridStep).rounded() * gridStep }

        return clampOrigin(NSPoint(x: x, y: y), size: size, screen: screen)
    }

    public static func defaultOrigin(for size: WidgetSize, index: Int, screen: NSScreen? = NSScreen.main) -> NSPoint {
        let dims = size.dimensions
        guard let screen else { return NSPoint(x: 40, y: 40) }
        let visible = screen.visibleFrame
        let offset = CGFloat(index % 4) * 28.0
        let x = visible.maxX - dims.width - 28.0 - offset
        let y = visible.maxY - dims.height - 28.0 - offset
        return clampOrigin(NSPoint(x: x, y: y), size: dims, screen: screen)
    }

    // MARK: - Multi-Monitor Display Identity Helpers

    public static func displayID(for screen: NSScreen) -> UInt32? {
        guard let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return nil
        }
        return num.uint32Value
    }

    public static func screen(forDisplayID id: UInt32?) -> NSScreen? {
        guard let id else { return nil }
        return NSScreen.screens.first { displayID(for: $0) == id }
    }

    public static func connectedDisplays() -> [(id: UInt32, name: String, screen: NSScreen)] {
        NSScreen.screens.compactMap { scr in
            guard let id = displayID(for: scr) else { return nil }
            return (id: id, name: scr.localizedName, screen: scr)
        }
    }

    public static func relativeOrigin(of origin: NSPoint, on screen: NSScreen) -> WidgetPosition {
        let vis = screen.visibleFrame
        return WidgetPosition(x: Double(origin.x - vis.origin.x), y: Double(origin.y - vis.origin.y))
    }

    public static func absoluteOrigin(from relative: WidgetPosition, on screen: NSScreen, size: NSSize) -> NSPoint {
        let vis = screen.visibleFrame
        let raw = NSPoint(x: vis.origin.x + CGFloat(relative.x), y: vis.origin.y + CGFloat(relative.y))
        return clampOrigin(raw, size: size, screen: screen)
    }
}
