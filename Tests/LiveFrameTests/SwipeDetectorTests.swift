import XCTest
@testable import LiveFrameCore

final class SwipeDetectorTests: XCTestCase {
    func testTrackpadGestureTriggersOnceAndIgnoresMomentum() {
        var detector = SwipeDetector(threshold: 28, discreteCooldown: 0.35, invertDirection: false)

        // Small initial delta below threshold
        XCTAssertNil(detector.process(ScrollSample(deltaX: -12, deltaY: 1, phase: .began, hasMomentum: false, timestamp: 1.0)))
        // Crosses threshold -> fires .next once
        XCTAssertEqual(detector.process(ScrollSample(deltaX: -20, deltaY: 2, phase: .changed, hasMomentum: false, timestamp: 1.02)), .next)
        // Further deltas in the same gesture are latched
        XCTAssertNil(detector.process(ScrollSample(deltaX: -40, deltaY: 0, phase: .changed, hasMomentum: false, timestamp: 1.04)))
        XCTAssertNil(detector.process(ScrollSample(deltaX: 0, deltaY: 0, phase: .ended, hasMomentum: false, timestamp: 1.06)))
        // Momentum tail must be ignored
        XCTAssertNil(detector.process(ScrollSample(deltaX: -50, deltaY: 0, phase: .none, hasMomentum: true, timestamp: 1.08)))
    }

    func testRightSwipeTriggersPreviousAndInvertFlipsDirection() {
        var normal = SwipeDetector(threshold: 25, invertDirection: false)
        XCTAssertEqual(normal.process(ScrollSample(deltaX: 30, deltaY: 0, phase: .began, hasMomentum: false, timestamp: 2.0)), .previous)

        var inverted = SwipeDetector(threshold: 25, invertDirection: true)
        XCTAssertEqual(inverted.process(ScrollSample(deltaX: 30, deltaY: 0, phase: .began, hasMomentum: false, timestamp: 2.0)), .next)
        XCTAssertNil(inverted.process(ScrollSample(deltaX: 0, deltaY: 0, phase: .ended, hasMomentum: false, timestamp: 2.05)))
        XCTAssertEqual(inverted.process(ScrollSample(deltaX: -30, deltaY: 0, phase: .began, hasMomentum: false, timestamp: 2.1)), .previous)
    }

    func testVerticalScrollIsIgnored() {
        var detector = SwipeDetector(threshold: 25)
        XCTAssertNil(detector.process(ScrollSample(deltaX: -10, deltaY: 40, phase: .began, hasMomentum: false, timestamp: 3.0)))
        XCTAssertNil(detector.process(ScrollSample(deltaX: -20, deltaY: 45, phase: .changed, hasMomentum: false, timestamp: 3.02)))
    }

    func testDiscreteHorizontalWheelRespectsCooldown() {
        var detector = SwipeDetector(threshold: 25, discreteCooldown: 0.35)
        XCTAssertEqual(detector.process(ScrollSample(deltaX: -4, deltaY: 0, phase: .none, hasMomentum: false, timestamp: 10.0)), .next)
        // Too soon
        XCTAssertNil(detector.process(ScrollSample(deltaX: -4, deltaY: 0, phase: .none, hasMomentum: false, timestamp: 10.1)))
        // After cooldown
        XCTAssertEqual(detector.process(ScrollSample(deltaX: 4, deltaY: 0, phase: .none, hasMomentum: false, timestamp: 10.4)), .previous)
    }
}
