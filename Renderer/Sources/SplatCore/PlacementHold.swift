import Foundation

// Placement while head tracking is limited (issue #10, DESIGN.md section 6): a placement is anchored to the head
// pose, so it is only taken from a fully tracked pose. A request made while tracking is limited ("Place in front
// of me") is held and carried out when tracking recovers; until then the last valid placement stays.
// Pure state so it can be unit-tested without ARKit; the app maps `DeviceAnchor` to `PlacementTracking`.

// MARK: - Tracking

/// How far the head pose can be trusted for placing an object this frame.
public enum PlacementTracking: String, Equatable, Sendable {
    /// Position and orientation are tracked.
    case tracked
    /// There is a device anchor, but its position is not tracked (orientation only, or untracked).
    case limited
    /// World tracking runs but gave no anchor for this frame.
    case noAnchor
    /// No world tracking here: the head pose is a fixed fallback, so placing does not wait (behavior before #10).
    case notSupported

    /// Whether a placement can be taken from this frame's head pose.
    public var canAnchorPlacement: Bool { self == .tracked || self == .notSupported }
}

// MARK: - Hold

/// Decides each frame whether to (re)place the object. Render thread only.
public struct PlacementHold: Sendable {
    public enum PlaceReason: String, Equatable, Sendable {
        /// First placement of the run (possibly after waiting for tracking).
        case first
        /// "Place in front of me" while tracked.
        case requested
        /// A request held while tracking was limited, carried out on recovery.
        case heldRequest
    }

    public struct Step: Equatable, Sendable {
        /// nil = keep the current placement (or the fallback before the first one).
        public var placeReason: PlaceReason?
        /// Tracking differs from the previous frame (also true on the first frame).
        public var hasTrackingChanged: Bool
        /// A request arrived this frame and was held.
        public var isRequestHeld: Bool
    }

    /// Tracking seen on the previous frame; nil before the first.
    public private(set) var tracking: PlacementTracking?
    /// A request is waiting for tracking.
    public private(set) var hasHeldRequest = false
    /// Whether the object has been placed from a valid pose this run.
    public private(set) var hasPlaced = false

    public init() {}

    /// Whether a placement is waiting for tracking: a held request, or the first placement.
    public var isWaiting: Bool { hasHeldRequest || !hasPlaced }

    public mutating func step(tracking: PlacementTracking, requested: Bool) -> Step {
        let hasTrackingChanged = tracking != self.tracking
        self.tracking = tracking
        guard requested || isWaiting else {
            return Step(placeReason: nil, hasTrackingChanged: hasTrackingChanged, isRequestHeld: false)
        }
        guard tracking.canAnchorPlacement else {
            // A repeated press while a request is already held is not a new event.
            let isRequestHeld = requested && !hasHeldRequest
            if requested { hasHeldRequest = true }
            return Step(placeReason: nil, hasTrackingChanged: hasTrackingChanged, isRequestHeld: isRequestHeld)
        }
        let reason: PlaceReason
        if !hasPlaced {
            reason = .first
        } else if requested {
            reason = .requested
        } else {
            reason = .heldRequest
        }
        hasPlaced = true
        hasHeldRequest = false
        return Step(placeReason: reason, hasTrackingChanged: hasTrackingChanged, isRequestHeld: false)
    }

    /// Call when a saved layout was restored (issue #11): the object now has a valid placement that does not come
    /// from the head pose. A held "Place in front of me" made before the restore is dropped (issue #39, user decision
    /// 2026-12-01: the restore wins), and a pending first placement no longer happens. Returns true when a held
    /// request was dropped.
    public mutating func acceptRestoredPlacement() -> Bool {
        let didDropRequest = hasHeldRequest
        hasHeldRequest = false
        hasPlaced = true
        return didDropRequest
    }
}
