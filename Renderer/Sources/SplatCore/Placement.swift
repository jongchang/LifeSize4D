import Foundation
import simd

// Placement stage of the object model matrix `M = Placement · T(ground) · S · A` (DESIGN.md section 6):
// a floor position and a yaw, edited in the control window relative to the pose the viewer had when the
// object was placed. Pure math and state so it can be unit-tested without the app.

// MARK: - Anchor

/// Horizontal frame captured from the head pose when the object is placed ("Place in front of me").
public struct PlacementAnchor: Equatable, Sendable {
    /// Forward used when the head looks straight up or down and has no horizontal direction.
    public static let fallbackForward = SIMD3<Float>(0, 0, -1)
    /// Below this horizontal length the captured forward is treated as undefined.
    static let minimumHorizontalLength: Float = 1e-3

    /// Head position at capture time (world, m).
    public var origin: SIMD3<Float>
    /// Horizontal unit vector the viewer was facing (y = 0).
    public private(set) var forward: SIMD3<Float>

    /// Creates an anchor; `forward` is projected onto the floor and normalized.
    public init(origin: SIMD3<Float>, forward: SIMD3<Float>) {
        self.origin = origin
        let horizontal = SIMD3(forward.x, 0, forward.z)
        self.forward = simd_length(horizontal) > Self.minimumHorizontalLength
            ? simd_normalize(horizontal) : Self.fallbackForward
    }

    /// Creates an anchor from a device (head) transform: origin = its translation, forward = its −z axis.
    public init(headTransform: simd_float4x4) {
        let position = SIMD3(headTransform.columns.3.x, headTransform.columns.3.y, headTransform.columns.3.z)
        let lookDirection = -SIMD3(headTransform.columns.2.x, headTransform.columns.2.y, headTransform.columns.2.z)
        self.init(origin: position, forward: lookDirection)
    }

    /// The viewer's right at capture time (horizontal unit vector, `forward × up`).
    public var right: SIMD3<Float> { SIMD3(-forward.z, 0, forward.x) }

    /// Yaw (radians, about +y) that turns the object's front (+z in canonical coordinates) back toward `origin`.
    public var facingYaw: Float { atan2(-forward.x, -forward.z) }
}

// MARK: - Pose (window values)

/// Object placement as the control window edits it, relative to a `PlacementAnchor`.
public struct PlacementPose: Equatable, Sendable {
    /// Range of the Distance slider (m).
    public static let distanceRangeM: ClosedRange<Float> = 0.5...3.0
    /// The X and Z offset sliders run from −limit to +limit (m).
    public static let offsetLimitM: Float = 1.5
    /// The yaw slider runs from −limit to +limit (degrees).
    public static let yawLimitDegrees: Float = 180
    /// The object never stands closer than this in front of the anchor, after the Z offset (m). Equal to the
    /// Distance slider's minimum, so Z cannot bring it closer than Distance alone can, and never onto or behind the
    /// viewer (issue #22, user decision 2026-12-01).
    public static let minimumDistanceM: Float = distanceRangeM.lowerBound
    /// Shortfalls below this are float noise at the boundary, not a clamp worth showing (m).
    static let clampToleranceM: Float = 1e-3
    public static let defaultDistanceM: Float = 1.5

    /// Distance from the anchor origin along the anchor's forward direction (m).
    public var distanceM: Float
    /// Offset along the anchor's right (+ = viewer's right, m).
    public var offsetXM: Float
    /// Offset along the anchor's back (+ = toward the viewer, right-up-back convention, m).
    public var offsetZM: Float
    /// Yaw added to "facing the viewer" (+ = counterclockwise seen from above, degrees).
    public var yawDegrees: Float

    public init(distanceM: Float = PlacementPose.defaultDistanceM, offsetXM: Float = 0, offsetZM: Float = 0,
                yawDegrees: Float = 0) {
        self.distanceM = distanceM
        self.offsetXM = offsetXM
        self.offsetZM = offsetZM
        self.yawDegrees = yawDegrees
    }

    /// The same pose without the X/Z offsets and yaw edit: where "Place in front of me" puts the object.
    public var base: PlacementPose { PlacementPose(distanceM: distanceM) }

    /// How far in front of the anchor the window values ask for: Distance minus the Z offset (m). Can be negative.
    public var requestedForwardDistanceM: Float { distanceM - offsetZM }

    /// How far in front of the anchor the object stands: the requested distance, at least `minimumDistanceM` (m).
    public var forwardDistanceM: Float { max(requestedForwardDistanceM, Self.minimumDistanceM) }

    /// True when the minimum distance overrides Distance and Z (the window says "Too close").
    public var isForwardDistanceClamped: Bool {
        requestedForwardDistanceM < Self.minimumDistanceM - Self.clampToleranceM
    }

    /// Returns the world floor position and yaw of the object for this pose in `anchor`. The X offset and yaw are
    /// never limited; only the distance in front is (`forwardDistanceM`).
    public func resolved(in anchor: PlacementAnchor) -> FloorPlacement {
        let position = anchor.origin + anchor.forward * forwardDistanceM + anchor.right * offsetXM
        return FloorPlacement(x: position.x, z: position.z, yaw: anchor.facingYaw + yawDegrees * .pi / 180)
    }
}

/// World floor position and yaw of an object (the `Placement` matrix in DESIGN.md section 6).
public struct FloorPlacement: Equatable, Sendable {
    public var x: Float
    public var z: Float
    /// Radians about +y.
    public var yaw: Float

    public init(x: Float, z: Float, yaw: Float) {
        self.x = x
        self.z = z
        self.yaw = yaw
    }

    /// Yaw in degrees wrapped to (−180, 180], for logs.
    public var yawDegreesWrapped: Float {
        var degrees = (yaw * 180 / .pi).truncatingRemainder(dividingBy: 360)
        if degrees <= -180 { degrees += 360 }
        if degrees > 180 { degrees -= 360 }
        return degrees
    }

    /// Returns the placement matrix: translation to the floor point at `floorY`, then yaw.
    public func transform(floorY: Float) -> simd_float4x4 {
        SplatMath.translation(SIMD3(x, floorY, z)) * SplatMath.rotationY(yaw)
    }
}

// MARK: - Original / revision comparison

/// Which saved placement is on screen.
public enum PlacementVariant: String, Sendable {
    case original
    case revision
}

/// Two saved placements ("original" and "revision") and which one is shown, for before/after comparison
/// from the same viewpoint. Switching only changes the placement; playback time and pause are not touched.
public struct PlacementComparison: Equatable, Sendable {
    public private(set) var original: PlacementPose?
    public private(set) var revision: PlacementPose?
    /// The saved placement currently shown, or nil when the window values were edited after saving or switching.
    public private(set) var shown: PlacementVariant?

    public init() {}

    /// True when both placements are saved, so the toggle has something to switch between.
    public var canToggle: Bool { original != nil && revision != nil }

    /// Returns the saved pose for `variant`, if any.
    public func pose(for variant: PlacementVariant) -> PlacementPose? {
        switch variant {
        case .original: return original
        case .revision: return revision
        }
    }

    /// Saves `pose` as `variant` (overwriting it); the shown placement is now that variant.
    public mutating func save(_ pose: PlacementPose, as variant: PlacementVariant) {
        switch variant {
        case .original: original = pose
        case .revision: revision = pose
        }
        shown = variant
    }

    /// Switches to the other saved placement and returns its pose to apply; nil (no change) unless both are saved.
    /// From an unsaved edit it switches to the original.
    public mutating func toggle() -> PlacementPose? {
        guard canToggle else { return nil }
        let target: PlacementVariant = shown == .original ? .revision : .original
        shown = target
        return pose(for: target)
    }

    /// Call when the window values change: if they no longer match the shown variant it becomes an unsaved edit.
    public mutating func noteEdited(_ pose: PlacementPose) {
        if let variant = shown, self.pose(for: variant) != pose { shown = nil }
    }

    // MARK: - Ghost of the original (issue #9)

    /// Opacity of the ghost drawn at the original placement (SplatObject.opacity: the ghost as a whole, not each splat).
    public static let ghostOpacity: Float = 0.3

    /// Returns where to draw the translucent ghost of the original while `current` is on screen: the saved original,
    /// or nil when there is none or `current` is the original itself (the ghost would sit inside the object).
    public func ghostPose(current: PlacementPose) -> PlacementPose? {
        guard let original, original != current else { return nil }
        return original
    }
}
