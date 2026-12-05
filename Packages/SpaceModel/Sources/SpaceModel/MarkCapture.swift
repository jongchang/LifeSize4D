import ScenePath
import simd

/// Two-step capture of the floor marks (issue #11): arm, then the origin mark, then the direction mark.
/// Each input is a ray (pinch selection ray, head ray) intersected with the floor, or a floor point.
public struct MarkCapture: Equatable, Sendable {
    /// Which ray a spatial pinch should use to confirm a mark.
    public enum PinchAim: Equatable, Sendable {
        case headRay
        case selectionRay
        case hand
    }

    /// Head-ray mode always confirms the reticle. Pinch mode uses the event's ray, falling back to the hand.
    public static func pinchAim(usesHeadRay: Bool, hasSelectionRay: Bool, hasHandPose: Bool) -> PinchAim? {
        if usesHeadRay { return .headRay }
        if hasSelectionRay { return .selectionRay }
        return hasHandPose ? .hand : nil
    }

    /// Which mark the next input sets.
    public enum Step: String, Equatable, Sendable {
        case origin
        case direction
    }

    /// Why an input did not set a mark. The capture stays on the same step.
    public enum Rejection: Equatable, Sendable {
        /// Not armed ("Mark floor points" not pressed, or the frame is already set).
        case notArmed
        /// The ray does not reach the floor: it points up, meets the floor at a grazing angle (below ScenePath's
        /// minimum, docs/INTERACTION.md 6.1), or the hit is too far.
        case missesFloor
        /// The direction mark is closer to the origin mark than `FloorFrame.minimumBaselineM`.
        case tooClose(baselineM: Float)
    }

    /// What an input did.
    public enum Outcome: Equatable, Sendable {
        /// The origin mark was set; the next input sets the direction mark.
        case origin(SIMD3<Float>)
        /// Both marks are set; the capture is no longer armed.
        case frame(FloorFrame)
        case rejected(Rejection)
    }

    /// The mark the next input sets, or nil when not armed.
    public private(set) var step: Step?
    /// The origin mark once set (room coordinates).
    public private(set) var origin: SIMD3<Float>?

    public init() {}

    public var isArmed: Bool { step != nil }

    /// Starts a new capture (forgets a half-done one).
    public mutating func arm() {
        step = .origin
        origin = nil
    }

    public mutating func cancel() {
        step = nil
        origin = nil
    }

    /// Uses a floor point (room coordinates) as the next mark.
    public mutating func add(point: SIMD3<Float>) -> Outcome {
        switch step {
        case nil:
            return .rejected(.notArmed)
        case .origin:
            origin = point
            step = .direction
            return .origin(point)
        case .direction:
            guard let origin else { return .rejected(.notArmed) }
            guard let frame = FloorFrame(origin: origin, directionPoint: point) else {
                return .rejected(.tooClose(baselineM: FloorFrame.baselineM(from: origin, to: point)))
            }
            step = nil
            return .frame(frame)
        }
    }

    /// Uses the floor point a ray hits as the next mark.
    public mutating func add(rayOrigin: SIMD3<Float>, rayDirection: SIMD3<Float>, floorY: Float) -> Outcome {
        guard isArmed else { return .rejected(.notArmed) }
        guard let hit = Self.floorHit(rayOrigin: rayOrigin, rayDirection: rayDirection, floorY: floorY) else {
            return .rejected(.missesFloor)
        }
        return add(point: hit)
    }

    /// Returns where a ray meets the floor y = `floorY`, or nil (ScenePath `intersectFloor`: rays that point up,
    /// graze the floor below 8°, or hit beyond 20 m are dropped).
    public static func floorHit(rayOrigin: SIMD3<Float>, rayDirection: SIMD3<Float>, floorY: Float) -> SIMD3<Float>? {
        guard simd_length(rayDirection) > 0 else { return nil }
        return intersectFloor(Ray(origin: rayOrigin, direction: rayDirection), floorY: floorY)
    }
}
