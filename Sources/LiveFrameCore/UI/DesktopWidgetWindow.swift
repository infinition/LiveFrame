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

    public override var canBecomeKey: Bool { false }
    public override var canBecomeMain: Bool { false }

    public func applyFrameSize(_ newSize: CGSize, anchorCenter: Bool = false, animated: Bool = false) {
        let oldFrame = self.frame
        var newOrigin = oldFrame.origin
        if anchorCenter {
            newOrigin.x = oldFrame.midX - newSize.width / 2.0
            newOrigin.y = oldFrame.midY - newSize.height / 2.0
        } else {
            newOrigin.y = oldFrame.maxY - newSize.height
        }
        let clampedOrigin = Self.clampOrigin(newOrigin, size: newSize, screen: self.screen ?? NSScreen.main)
        let targetFrame = NSRect(origin: clampedOrigin, size: newSize)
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
        applyFrameSize(size.dimensions, anchorCenter: !keepTopLeft, animated: false)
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
}
