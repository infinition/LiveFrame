import Foundation
import CoreGraphics

public struct ZoomState: Equatable, Sendable {
    public var scale: CGFloat
    public var offset: CGPoint

    public static let identity = ZoomState(scale: 1.0, offset: .zero)

    public init(scale: CGFloat = 1.0, offset: CGPoint = .zero) {
        self.scale = scale
        self.offset = offset
    }

    public var isZoomed: Bool {
        scale > 1.01
    }
}

/// Pure cursor-anchored zoom and clamped pan math for GPU CALayer transforms.
/// Guarantees zoomed content never separates from the widget frame edges.
public enum ZoomTransformMath {
    public static let minScale: CGFloat = 1.0
    public static let maxScale: CGFloat = 4.0
    public static let snapToIdentityThreshold: CGFloat = 1.05

    public static func applyMagnification(
        current: ZoomState,
        magnification: CGFloat,
        cursorInView: CGPoint,
        viewSize: CGSize
    ) -> ZoomState {
        guard viewSize.width > 0, viewSize.height > 0 else { return .identity }
        let factor = max(0.5, 1.0 + magnification)
        let newScale = min(max(current.scale * factor, minScale), maxScale)
        if newScale <= minScale + 0.0001 {
            return .identity
        }

        let center = CGPoint(x: viewSize.width / 2.0, y: viewSize.height / 2.0)
        let cursorFromCenter = CGPoint(x: cursorInView.x - center.x, y: cursorInView.y - center.y)
        let ratio = newScale / max(current.scale, minScale)

        let rawOffsetX = cursorFromCenter.x - (cursorFromCenter.x - current.offset.x) * ratio
        let rawOffsetY = cursorFromCenter.y - (cursorFromCenter.y - current.offset.y) * ratio

        return ZoomState(
            scale: newScale,
            offset: clampOffset(CGPoint(x: rawOffsetX, y: rawOffsetY), scale: newScale, viewSize: viewSize)
        )
    }

    public static func applyPan(
        current: ZoomState,
        delta: CGPoint,
        viewSize: CGSize
    ) -> ZoomState {
        guard current.isZoomed else { return .identity }
        let proposed = CGPoint(x: current.offset.x + delta.x, y: current.offset.y + delta.y)
        return ZoomState(
            scale: current.scale,
            offset: clampOffset(proposed, scale: current.scale, viewSize: viewSize)
        )
    }

    public static func clamped(_ state: ZoomState, viewSize: CGSize) -> ZoomState {
        let s = min(max(state.scale, minScale), maxScale)
        if s <= minScale + 0.0001 {
            return .identity
        }
        return ZoomState(scale: s, offset: clampOffset(state.offset, scale: s, viewSize: viewSize))
    }

    public static func clampOffset(_ offset: CGPoint, scale: CGFloat, viewSize: CGSize) -> CGPoint {
        let maxX = max(0, (viewSize.width * (scale - 1.0)) / 2.0)
        let maxY = max(0, (viewSize.height * (scale - 1.0)) / 2.0)
        return CGPoint(
            x: min(max(offset.x, -maxX), maxX),
            y: min(max(offset.y, -maxY), maxY)
        )
    }

    public static func affineTransform(for state: ZoomState) -> CGAffineTransform {
        guard state.isZoomed else { return .identity }
        return CGAffineTransform(translationX: state.offset.x, y: state.offset.y)
            .scaledBy(x: state.scale, y: state.scale)
    }
}
