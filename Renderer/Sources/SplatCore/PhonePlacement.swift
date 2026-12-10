import simd

/// Where "Place" puts the object in the iPhone app: on the floor in front of what the camera looks at, so that it is in view
/// (issue #87), or on a table top where the camera looks when no floor is known.
public enum PhonePlacement {
    /// The object stands this far away (owner's choice, 2026-12-09), or nearer when a wall or the floor point is nearer.
    static let distanceM: Float = 0.6
    static let minimumDistanceM: Float = 0.3
    /// Room left between the point and a wall or furniture.
    static let clearanceM: Float = 0.4
    /// A surface this close to the height of the floor is the floor.
    static let floorToleranceM: Float = 0.1

    /// Where "Place" puts the object.
    /// - Parameters:
    ///   - eye: camera position.
    ///   - forward: viewing direction.
    ///   - floorY: height of the floor, if a floor plane is known.
    ///   - levelSurface: where the viewing ray meets a level surface, if there is one. Only used without a floor.
    ///   - surface: the real surface in the middle of the image, if there is one (`floorPoint`). Only used with a floor.
    /// - Returns: on the floor, `floorPoint`. Without one, the point where the view meets a level surface below the camera,
    ///   such as a table top, so that the object can be checked where the floor is hard to see (owner's request,
    ///   2026-12-10). Exactly that point and not a fixed distance along the view, because the table may end before it
    ///   (Codex review, 2026-12-11). A level surface above the camera is a ceiling or the underside of something. Nil when
    ///   there is neither.
    public static func standingPoint(eye: SIMD3<Float>, forward: SIMD3<Float>, floorY: Float?, levelSurface: SIMD3<Float>?,
                                     surface: SIMD3<Float>?) -> SIMD3<Float>? {
        if let floorY { return floorPoint(eye: eye, forward: forward, floorY: floorY, surface: surface) }
        guard let levelSurface, levelSurface.y < eye.y else { return nil }
        return levelSurface
    }

    /// - Parameters:
    ///   - eye: camera position.
    ///   - forward: viewing direction.
    ///   - floorY: height of the floor.
    ///   - surface: the real surface in the middle of the image, if there is one.
    /// - Returns: a point at `floorY` in the viewing direction, `distanceM` away or nearer. The floor that the camera looks at, or
    ///   in front of another surface.
    public static func floorPoint(eye: SIMD3<Float>, forward: SIMD3<Float>, floorY: Float, surface: SIMD3<Float>?) -> SIMD3<Float> {
        let surfaceDistance = surface.map {
            simd_length(SIMD2($0.x - eye.x, $0.z - eye.z)) - (abs($0.y - floorY) <= floorToleranceM ? 0 : clearanceM)
        }
        let distance = max(min(surfaceDistance ?? distanceM, distanceM), minimumDistanceM)
        let heading = SIMD2(forward.x, forward.z)
        let step = simd_length(heading) > 0 ? simd_normalize(heading) * distance : .zero
        return SIMD3(eye.x + step.x, floorY, eye.z + step.y)
    }
}
