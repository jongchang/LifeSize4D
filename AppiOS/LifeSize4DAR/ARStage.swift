import ARKit
import SplatCore

/// What one framework draws. All frameworks share the AR session and the standing point of `ARModel`, so the object stays
/// in the same place of the room when the framework changes.
@MainActor protocol ARStage: AnyObject {
    var framework: ARSettings.Framework { get }
    /// Standing point -> world: +y up, +z forward, meters. Nil hides the object.
    var standingTransform: simd_float4x4? { get set }
}

extension ARFrame {
    /// The smallest floor plane an object is put on.
    private static let minimumFloorSizeM: Float = 0.3

    /// The middle of the largest floor plane.
    var floorCenter: SIMD3<Float>? {
        let floors = anchors.compactMap { $0 as? ARPlaneAnchor }.filter {
            $0.classification == .floor && min($0.planeExtent.width, $0.planeExtent.height) >= Self.minimumFloorSizeM
        }
        let largest = floors.max { $0.planeExtent.width * $0.planeExtent.height < $1.planeExtent.width * $1.planeExtent.height }
        guard let largest else { return nil }
        let center = largest.transform * SIMD4(largest.center, 1)
        return SIMD3(center.x, center.y, center.z)
    }
}

extension ARSession {
    /// A floor point in view, in the direction of the camera (`PhonePlacement`). With `isLevelSurfaceAllowed` and no floor
    /// known, a point on the level surface in the middle of the image instead, such as a table top. Nil when there is none.
    func floorPointInView(isLevelSurfaceAllowed: Bool = false) -> SIMD3<Float>? {
        guard let frame = currentFrame else { return nil }
        let floorY = frame.floorCenter?.y
        guard floorY != nil || isLevelSurfaceAllowed else { return nil }
        let camera = frame.camera.transform
        let forward = -SIMD3(camera.columns.2.x, camera.columns.2.y, camera.columns.2.z)
        func surface(_ alignment: ARRaycastQuery.TargetAlignment) -> SIMD3<Float>? {
            let query = ARRaycastQuery(origin: camera.position, direction: forward, allowing: .estimatedPlane, alignment: alignment)
            return raycast(query).first?.worldTransform.position
        }
        let levelSurfaceY = floorY == nil ? surface(.horizontal)?.y : nil
        guard let height = PhonePlacement.standingHeight(floorY: floorY, eyeY: camera.position.y, levelSurfaceY: levelSurfaceY) else {
            return nil
        }
        return PhonePlacement.floorPoint(eye: camera.position, forward: forward, floorY: height, surface: surface(.any))
    }
}

extension simd_float4x4 {
    var position: SIMD3<Float> { SIMD3(columns.3.x, columns.3.y, columns.3.z) }

    /// Column by column, for JSON.
    var values: [Float] { (0..<4).flatMap { column in (0..<4).map { self[column][$0] } } }

    /// Upright at `point` with +z turned toward `target`.
    static func standing(at point: SIMD3<Float>, facing target: SIMD3<Float>) -> simd_float4x4 {
        let direction = target - point
        var transform = simd_float4x4(simd_quatf(angle: atan2(direction.x, direction.z), axis: SIMD3(0, 1, 0)))
        transform.columns.3 = SIMD4(point, 1)
        return transform
    }
}

extension ARSettings {
    /// World tracking with gravity alignment and horizontal planes, plus what any framework uses: RealityKit the LiDAR mesh
    /// and environment light, our renderer the LiDAR depth image or the mesh, both people segmentation.
    ///
    /// The same for every framework, so that switching the framework does not reconfigure ARKit: on an iPhone the session
    /// stopped delivering frames for good after a few framework switches, each of which ran it with a different
    /// configuration (2026-12-10). The cost is that each framework also runs what only the other one uses.
    func makeConfiguration() -> ARWorldTrackingConfiguration {
        typealias World = ARWorldTrackingConfiguration
        let configuration = World()
        configuration.worldAlignment = .gravity
        configuration.planeDetection = .horizontal
        configuration.environmentTexturing = .automatic
        if World.supportsSceneReconstruction(.mesh) { configuration.sceneReconstruction = .mesh }
        if isOcclusionOn, occlusionSource == .depth, World.supportsFrameSemantics(.smoothedSceneDepth) {
            configuration.frameSemantics.insert(.smoothedSceneDepth)
        }
        let withPeople = configuration.frameSemantics.union(.personSegmentationWithDepth)
        if isPersonOcclusionOn, World.supportsFrameSemantics(withPeople) { configuration.frameSemantics = withPeople }
        return configuration
    }

    /// What this device can run together. Written to the log once.
    static var supportSummary: String {
        typealias World = ARWorldTrackingConfiguration
        return "AR support: mesh=\(World.supportsSceneReconstruction(.mesh)) "
            + "smoothedSceneDepth=\(World.supportsFrameSemantics(.smoothedSceneDepth)) "
            + "personSegmentationWithDepth=\(World.supportsFrameSemantics(.personSegmentationWithDepth)) "
            + "both=\(World.supportsFrameSemantics([.smoothedSceneDepth, .personSegmentationWithDepth]))"
    }
}

/// Logs AR session problems and tracking changes, and tells when the place of the object in the room is lost.
final class SessionObserver: NSObject, ARSessionDelegate {
    /// ARKit started over with a new world origin, so old world coordinates mean nothing.
    var onWorldRestart: (@MainActor () -> Void)?
    /// After a loss of tracking ARKit looks for the old room again. Until it is back to normal, poses are not to be used.
    var onRelocalizing: (@MainActor () -> Void)?
    /// ARKit reported an interruption (for example the app left the screen) that has not ended yet.
    private(set) var isInterrupted = false
    /// Tracking was lost and ARKit has not said yet whether it looks for the old room.
    private var isRestartPossible = false
    private var wasTracking = false
    /// The app itself paused and ran the session again. ARKit then starts tracking again in the same world: on an iPhone the
    /// camera came back to about where it was before (2026-12-10), so this is not taken for a new world.
    private var isOwnRestart = false

    /// Call right before pausing and running the session again, to keep the world (`isOwnRestart`).
    func expectOwnRestart() {
        isOwnRestart = true
    }

    func session(_ session: ARSession, didFailWithError error: Error) {
        AppLog.write("AR session failed: \(error)")
    }

    func sessionWasInterrupted(_ session: ARSession) {
        isInterrupted = true
        AppLog.write("AR session interrupted")
    }

    func sessionInterruptionEnded(_ session: ARSession) {
        isInterrupted = false
        AppLog.write("AR session interruption ended")
    }

    func sessionShouldAttemptRelocalization(_ session: ARSession) -> Bool { true }

    /// Main thread: the session has no delegate queue.
    func session(_ session: ARSession, cameraDidChangeTrackingState camera: ARCamera) {
        AppLog.write("tracking \(camera.trackingState)")
        switch camera.trackingState {
        case .normal:
            wasTracking = true
            isOwnRestart = false
            guard isRestartPossible else { return }
            isRestartPossible = false
            MainActor.assumeIsolated { onWorldRestart?() }
        case .limited(.relocalizing):
            isRestartPossible = false
            MainActor.assumeIsolated { onRelocalizing?() }
        case .notAvailable, .limited(.initializing):
            // Also seen for a moment before relocalizing, so this alone does not mean a new world.
            isRestartPossible = wasTracking && !isOwnRestart
        default:
            break
        }
    }
}
