import simd

/// Where "Place" puts the object in the iPhone app: always on the floor, and in front of what the camera looks at, so that
/// it is in view (issue #87).
public enum PhonePlacement {
    /// Used when nothing is measured in the middle of the image.
    static let defaultDistanceM: Float = 1.5
    static let distanceRangeM: ClosedRange<Float> = 0.5...4
    /// Room left between the point and a wall or furniture.
    static let clearanceM: Float = 0.4
    /// A surface this close to the height of the floor is the floor.
    static let floorToleranceM: Float = 0.1

    /// - Parameters:
    ///   - eye: camera position.
    ///   - forward: viewing direction.
    ///   - floorY: height of the floor.
    ///   - surface: the real surface in the middle of the image, if there is one.
    /// - Returns: a point at `floorY`. The floor itself when the camera looks at it; otherwise in the same direction, in front
    ///   of the surface.
    public static func floorPoint(eye: SIMD3<Float>, forward: SIMD3<Float>, floorY: Float, surface: SIMD3<Float>?) -> SIMD3<Float> {
        if let surface, abs(surface.y - floorY) <= floorToleranceM { return SIMD3(surface.x, floorY, surface.z) }
        let surfaceDistance = surface.map { simd_length(SIMD2($0.x - eye.x, $0.z - eye.z)) - clearanceM }
        let distance = min(max(surfaceDistance ?? defaultDistanceM, distanceRangeM.lowerBound), distanceRangeM.upperBound)
        let heading = SIMD2(forward.x, forward.z)
        let step = simd_length(heading) > 0 ? simd_normalize(heading) * distance : .zero
        return SIMD3(eye.x + step.x, floorY, eye.z + step.y)
    }
}
