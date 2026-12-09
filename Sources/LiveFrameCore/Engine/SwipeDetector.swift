import Foundation
import AppKit

public enum SwipeDirection: Equatable, Sendable {
    case next
    case previous
}

public enum ScrollGesturePhase: Equatable, Sendable {
    case none
    case began
    case changed
    case ended
    case cancelled
    case mayBegin
}

public struct ScrollSample: Sendable {
    public let deltaX: Double
    public let deltaY: Double
    public let phase: ScrollGesturePhase
    public let hasMomentum: Bool
    public let isDirectionInvertedFromDevice: Bool
    public let timestamp: TimeInterval

    public init(
        deltaX: Double,
        deltaY: Double,
        phase: ScrollGesturePhase,
        hasMomentum: Bool,
        isDirectionInvertedFromDevice: Bool = true,
        timestamp: TimeInterval
    ) {
        self.deltaX = deltaX
        self.deltaY = deltaY
        self.phase = phase
        self.hasMomentum = hasMomentum
        self.isDirectionInvertedFromDevice = isDirectionInvertedFromDevice
        self.timestamp = timestamp
    }
}

/// Pure state machine converting macOS trackpad 2-finger scroll events (and discrete horizontal wheels)
/// into single, crisp next/previous photo triggers.
public struct SwipeDetector: Sendable {
    public var threshold: Double
    public var discreteCooldown: TimeInterval
    public var invertDirection: Bool

    private var accumulatedX: Double = 0
    private var accumulatedY: Double = 0
    private var gestureLatched: Bool = false
    private var lastDiscreteTriggerTime: TimeInterval = -.infinity

    public init(
        threshold: Double = 28.0,
        discreteCooldown: TimeInterval = 0.35,
        invertDirection: Bool = false
    ) {
        self.threshold = threshold
        self.discreteCooldown = discreteCooldown
        self.invertDirection = invertDirection
    }

    public mutating func reset() {
        accumulatedX = 0
        accumulatedY = 0
        gestureLatched = false
    }

    /// Processes a scroll event sample and returns a navigation trigger at most once per gesture.
    public mutating func process(_ sample: ScrollSample) -> SwipeDirection? {
        // Never trigger on inertial momentum tail after fingers leave the trackpad
        if sample.hasMomentum {
            return nil
        }

        // Discrete scroll wheel (standard mouse tilt/horizontal wheel has phase == .none)
        if sample.phase == .none {
            guard abs(sample.deltaX) > 0.5, abs(sample.deltaX) > abs(sample.deltaY) * 1.2 else {
                return nil
            }
            guard (sample.timestamp - lastDiscreteTriggerTime) >= discreteCooldown else {
                return nil
            }
            lastDiscreteTriggerTime = sample.timestamp
            return resolveDirection(deltaX: sample.deltaX)
        }

        switch sample.phase {
        case .mayBegin, .began:
            accumulatedX = sample.deltaX
            accumulatedY = sample.deltaY
            gestureLatched = false
            return evaluateAccumulator()

        case .changed:
            guard !gestureLatched else { return nil }
            accumulatedX += sample.deltaX
            accumulatedY += sample.deltaY
            return evaluateAccumulator()

        case .ended, .cancelled:
            let result = gestureLatched ? nil : evaluateAccumulator()
            reset()
            return result

        case .none:
            return nil
        }
    }

    private mutating func evaluateAccumulator() -> SwipeDirection? {
        guard abs(accumulatedX) >= threshold else { return nil }
        // Ensure gesture is predominantly horizontal
        guard abs(accumulatedX) > abs(accumulatedY) * 1.25 else { return nil }
        gestureLatched = true
        return resolveDirection(deltaX: accumulatedX)
    }

    private func resolveDirection(deltaX: Double) -> SwipeDirection {
        // On macOS with standard trackpad scrollingDeltaX:
        // Swiping two fingers left produces negative scrollingDeltaX -> advance to next photo.
        // Swiping two fingers right produces positive scrollingDeltaX -> go to previous photo.
        let naturalNext = deltaX < 0
        let goNext = invertDirection ? !naturalNext : naturalNext
        return goNext ? .next : .previous
    }

    public static func sample(from event: NSEvent) -> ScrollSample {
        let phase: ScrollGesturePhase
        if event.phase.contains(.began) {
            phase = .began
        } else if event.phase.contains(.mayBegin) {
            phase = .mayBegin
        } else if event.phase.contains(.changed) {
            phase = .changed
        } else if event.phase.contains(.ended) {
            phase = .ended
        } else if event.phase.contains(.cancelled) {
            phase = .cancelled
        } else {
            phase = .none
        }

        let hasMomentum = !event.momentumPhase.isEmpty
        return ScrollSample(
            deltaX: Double(event.scrollingDeltaX),
            deltaY: Double(event.scrollingDeltaY),
            phase: phase,
            hasMomentum: hasMomentum,
            isDirectionInvertedFromDevice: event.isDirectionInvertedFromDevice,
            timestamp: event.timestamp
        )
    }
}
