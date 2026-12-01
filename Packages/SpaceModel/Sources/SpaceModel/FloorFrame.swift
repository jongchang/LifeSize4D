import ScenePath
import simd

// Conventions (same as SplatCore and ScenePath, docs/DESIGN.md section 6):
// - Room = ARKit world of the running session, meters, +y up, right-handed.
// - A floor pose is (x, z, yaw). Yaw is a rotation about +y; an object with yaw θ faces (sin θ, cos θ) on the
//   floor (SplatMath.rotationY in SplatCore, yawFacing / rotateFloor in ScenePath).

// MARK: - Floor pose

/// A position on the floor and a heading, in room coordinates or in a `FloorFrame`.
public struct FloorPose: Codable, Equatable, Sendable {
    /// Meters.
    public var x: Float
    /// Meters.
    public var z: Float
    /// Radians about +y.
    public var yaw: Float

    public init(x: Float, z: Float, yaw: Float) {
        self.x = x
        self.z = z
        self.yaw = yaw
    }

    /// Returns the yaw whose facing direction is the horizontal part of `direction`.
    public static func yaw(facing direction: SIMD3<Float>) -> Float {
        atan2(direction.x, direction.z)
    }

    /// Horizontal unit vector this pose faces: (sin yaw, 0, cos yaw).
    public var forward: SIMD3<Float> { SIMD3(sin(yaw), 0, cos(yaw)) }
}

// MARK: - Frame from two marks

/// Local floor frame from two marks on the floor (issue #11): origin = the first mark, +x toward the second mark
/// (horizontal), +y up, +z = x × y (right-handed). Marking the same two physical points again in a later session
/// gives the same frame in the room, so poses stored in this frame land on the same physical spot even though
/// ARKit's world origin is new in every session.
public struct FloorFrame: Equatable, Sendable {
    /// Marks closer than this are rejected: the axis would turn by about 2.7° for 1 cm of mark error.
    public static let minimumBaselineM: Float = 0.3

    /// First mark (room coordinates, on the floor). Its y is the floor height of the frame.
    public let origin: SIMD3<Float>
    /// Second mark (room coordinates). Only its horizontal position is used.
    public let directionPoint: SIMD3<Float>
    /// Horizontal unit vector from `origin` toward `directionPoint`.
    public let xAxis: SIMD3<Float>
    /// Horizontal distance between the two marks (m).
    public let baselineM: Float

    /// Creates the frame; nil when the marks are closer than `minimumBaselineM` horizontally.
    public init?(origin: SIMD3<Float>, directionPoint: SIMD3<Float>, minimumBaselineM: Float = FloorFrame.minimumBaselineM) {
        let horizontal = SIMD3(directionPoint.x - origin.x, 0, directionPoint.z - origin.z)
        let baseline = simd_length(horizontal)
        guard baseline >= minimumBaselineM, baseline > 0 else { return nil }
        self.origin = origin
        self.directionPoint = directionPoint
        self.xAxis = horizontal / baseline
        self.baselineM = baseline
    }

    /// Horizontal distance between two marks (m), for a rejection message.
    public static func baselineM(from origin: SIMD3<Float>, to directionPoint: SIMD3<Float>) -> Float {
        simd_length(SIMD2(directionPoint.x - origin.x, directionPoint.z - origin.z))
    }

    /// +z of the frame: `xAxis × up`.
    public var zAxis: SIMD3<Float> { SIMD3(-xAxis.z, 0, xAxis.x) }

    /// Rotation about +y that takes frame axes to room axes (radians, same convention as `FloorPose.yaw`).
    public var yaw: Float { atan2(-xAxis.z, xAxis.x) }

    /// Floor height of the frame in the room (y of the origin mark).
    public var floorY: Float { origin.y }

    // MARK: Points

    /// Returns the frame coordinates (x, z) of a room point (its height is ignored).
    public func localPoint(fromRoom point: SIMD3<Float>) -> SIMD2<Float> {
        let d = SIMD3(point.x - origin.x, 0, point.z - origin.z)
        return SIMD2(simd_dot(d, xAxis), simd_dot(d, zAxis))
    }

    /// Returns the room point on the frame's floor for frame coordinates (x, z).
    public func roomPoint(fromLocal point: SIMD2<Float>) -> SIMD3<Float> {
        origin + xAxis * point.x + zAxis * point.y
    }

    // MARK: Poses

    /// Returns `pose` (room) in frame coordinates.
    public func localPose(fromRoom pose: FloorPose) -> FloorPose {
        let q = localPoint(fromRoom: SIMD3(pose.x, floorY, pose.z))
        return FloorPose(x: q.x, z: q.y, yaw: wrapAngle(pose.yaw - yaw))
    }

    /// Returns `pose` (frame coordinates) in the room.
    public func roomPose(fromLocal pose: FloorPose) -> FloorPose {
        let p = roomPoint(fromLocal: SIMD2(pose.x, pose.z))
        return FloorPose(x: p.x, z: p.z, yaw: wrapAngle(pose.yaw + yaw))
    }
}
