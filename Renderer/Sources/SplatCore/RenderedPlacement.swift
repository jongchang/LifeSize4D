/// The last world placement drawn for the object and its ghost, including their common floor height.
public struct RenderedPlacement: Sendable {
    public private(set) var object = FloorPlacement(x: 0, z: -PlacementPose.defaultDistanceM, yaw: 0)
    public private(set) var ghost: FloorPlacement?
    public private(set) var floorY: Float = 0
    private var isHeld = false

    public init() {}

    /// Applies the current placement only when tracking allows it. Returns true on the first frame after a hold.
    public mutating func update(tracking: PlacementTracking, anchor: PlacementAnchor?, pose: PlacementPose,
                                ghostPose: PlacementPose?, floorY: Float) -> Bool {
        let wasHeld = isHeld
        isHeld = !tracking.canAnchorPlacement
        guard !isHeld else { return false }

        if let anchor {
            object = pose.resolved(in: anchor)
            ghost = ghostPose?.resolved(in: anchor)
        }
        self.floorY = floorY
        return wasHeld
    }
}
