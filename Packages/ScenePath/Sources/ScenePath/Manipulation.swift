import Foundation
import simd

// Pure state machines for the pinch gestures in docs/INTERACTION.md sections 0, 2, 3, 4 and 5.
// Inputs are plain positions and times, so the app can feed them from spatial events (pinch) or hand
// tracking, and the tests can feed them synthetic data.

// MARK: - Tap or drag (section 0 table)

public struct PinchClassifier {
    public enum State: Equatable { case pending, drag }
    public enum Outcome: Equatable { case tap, dragEnded }

    public var maxTapDuration: Double = 0.3
    public var maxTapMotion: Float = 0.02

    public private(set) var state: State = .pending
    private var startTime: Double = 0
    private var startPosition = SIMD3<Float>(repeating: 0)

    public init() {}

    public mutating func begin(time: Double, handPosition: SIMD3<Float>) {
        state = .pending
        startTime = time
        startPosition = handPosition
    }

    /// Becomes `.drag` once the hand moved `maxTapMotion` or the pinch is held longer than `maxTapDuration`.
    @discardableResult
    public mutating func update(time: Double, handPosition: SIMD3<Float>) -> State {
        if state == .pending,
           distance(handPosition, startPosition) >= maxTapMotion || time - startTime >= maxTapDuration {
            state = .drag
        }
        return state
    }

    public mutating func end(time: Double, handPosition: SIMD3<Float>) -> Outcome {
        update(time: time, handPosition: handPosition)
        return state == .pending ? .tap : .dragEnded
    }
}

// MARK: - Move on the floor (section 2)

/// One-hand pinch drag that moves an object on the floor only.
///
/// The object starts where it is (no jump) and then follows the hand's horizontal motion times a gain
/// fixed at the start: gain = max(1, object distance / hand distance), both measured from the head.
/// Hand height changes are ignored. The result is kept between `minDistance` and `maxDistance` from the head.
public struct FloorDrag {
    public var minDistance: Float = 0.5
    public var maxDistance: Float = 6
    public private(set) var gain: Float = 1
    private var startObject = FloorPoint(0, 0)
    private var startHand = SIMD3<Float>(repeating: 0)

    public init() {}

    public mutating func begin(objectPosition: FloorPoint, handPosition: SIMD3<Float>, headPosition: SIMD3<Float>) {
        startObject = objectPosition
        startHand = handPosition
        let objectDistance = distance(objectPosition, floorXZ(headPosition))
        let handDistance = max(distance(handPosition, headPosition), 0.05)
        gain = max(1, objectDistance / handDistance)
    }

    public func update(handPosition: SIMD3<Float>, headPosition: SIMD3<Float>) -> FloorPoint {
        let delta = floorXZ(handPosition - startHand) * gain
        return clampDistance(startObject + delta, from: floorXZ(headPosition))
    }

    func clampDistance(_ p: FloorPoint, from head: FloorPoint) -> FloorPoint {
        let v = p - head
        let d = length(v)
        guard d > 1e-6 else { return head + FloorPoint(0, -minDistance) }
        return head + v * (min(max(d, minDistance), maxDistance) / d)
    }
}

// MARK: - Two-hand yaw and scale (sections 3 and 4)

public struct TwoHandTransform {
    public var minScale: Float = 0.25
    public var maxScale: Float = 4
    /// Snap to 1.0× when within this fraction (section 4: ±5%).
    public var snapFraction: Float = 0.05

    private var startAngle: Float = 0
    private var startSpan: Float = 1
    private var startYaw: Float = 0
    private var startScale: Float = 1

    public init() {}

    public mutating func begin(left: SIMD3<Float>, right: SIMD3<Float>, objectYaw: Float, scaleFactor: Float = 1) {
        let v = floorXZ(right - left)
        startAngle = yawFacing(v)
        startSpan = max(length(right - left), 0.01)
        startYaw = objectYaw
        startScale = scaleFactor
    }

    /// New object yaw: the start yaw plus the change of the angle of the hand-to-hand vector on the floor.
    public func yaw(left: SIMD3<Float>, right: SIMD3<Float>) -> Float {
        let v = floorXZ(right - left)
        guard length(v) > 1e-4 else { return startYaw }
        return wrapAngle(startYaw + wrapAngle(yawFacing(v) - startAngle))
    }

    /// New scale factor (1 = real size). Locked → always 1 (section 4: the real-size lock ignores hand spread).
    public func scale(left: SIMD3<Float>, right: SIMD3<Float>, locked: Bool) -> Float {
        guard !locked else { return 1 }
        let f = min(max(startScale * length(right - left) / startSpan, minScale), maxScale)
        return abs(f - 1) <= snapFraction ? 1 : f
    }
}

// MARK: - Time scrub (section 5)

/// One-hand horizontal drag that sets the 4D time t. `metersForFullRange` of hand motion along the head's
/// right direction = t from 0 to 1. Vertical and forward motion are ignored.
public struct TimeScrub {
    public var metersForFullRange: Float = 0.5
    private var startT: Float = 0
    private var startHand = SIMD3<Float>(repeating: 0)
    private var right = FloorPoint(1, 0)

    public init() {}

    public mutating func begin(t: Float, handPosition: SIMD3<Float>, headRight: SIMD3<Float>) {
        startT = t
        startHand = handPosition
        let r = floorXZ(headRight)
        right = length(r) > 1e-6 ? r / length(r) : FloorPoint(1, 0)
    }

    public func t(handPosition: SIMD3<Float>) -> Float {
        let along = simd_dot(floorXZ(handPosition - startHand), right)
        return min(max(startT + along / metersForFullRange, 0), 1)
    }
}
