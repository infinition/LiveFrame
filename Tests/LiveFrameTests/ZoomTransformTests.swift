import XCTest
import CoreGraphics
@testable import LiveFrameCore

final class ZoomTransformTests: XCTestCase {
    func testZoomInAroundCenterAndUnzoomToIdentity() {
        let viewSize = CGSize(width: 300, height: 200)
        let center = CGPoint(x: 150, y: 100)

        let zoomed = ZoomTransformMath.applyMagnification(
            current: .identity,
            magnification: 0.5,
            cursorInView: center,
            viewSize: viewSize
        )
        XCTAssertEqual(zoomed.scale, 1.5, accuracy: 0.001)
        XCTAssertEqual(zoomed.offset.x, 0, accuracy: 0.001)
        XCTAssertEqual(zoomed.offset.y, 0, accuracy: 0.001)

        // Pinching out below 1.0 clamps cleanly to exact 1:1 identity
        let unzoomed = ZoomTransformMath.applyMagnification(
            current: zoomed,
            magnification: -0.5,
            cursorInView: center,
            viewSize: viewSize
        )
        XCTAssertEqual(unzoomed, .identity)
    }

    func testCursorAnchoredZoomClampsInsideFrameEdges() {
        let viewSize = CGSize(width: 400, height: 200)
        // Zoom strongly near the top-right corner
        var state = ZoomState.identity
        for _ in 0..<5 {
            state = ZoomTransformMath.applyMagnification(
                current: state,
                magnification: 0.3,
                cursorInView: CGPoint(x: 390, y: 190),
                viewSize: viewSize
            )
        }

        XCTAssertLessThanOrEqual(state.scale, ZoomTransformMath.maxScale)
        let maxOffsetX = (viewSize.width * (state.scale - 1.0)) / 2.0
        let maxOffsetY = (viewSize.height * (state.scale - 1.0)) / 2.0
        XCTAssertLessThanOrEqual(abs(state.offset.x), maxOffsetX + 0.001)
        XCTAssertLessThanOrEqual(abs(state.offset.y), maxOffsetY + 0.001)
    }

    func testPanClampsAndIdentityCannotPan() {
        let viewSize = CGSize(width: 200, height: 200)
        XCTAssertEqual(ZoomTransformMath.applyPan(current: .identity, delta: CGPoint(x: 50, y: 50), viewSize: viewSize), .identity)

        let zoomed = ZoomState(scale: 2.0, offset: .zero)
        let panned = ZoomTransformMath.applyPan(current: zoomed, delta: CGPoint(x: 500, y: -500), viewSize: viewSize)
        // At 2x on 200x200, max offset is exactly 100pt in each direction
        XCTAssertEqual(panned.offset.x, 100, accuracy: 0.001)
        XCTAssertEqual(panned.offset.y, -100, accuracy: 0.001)
    }
}
