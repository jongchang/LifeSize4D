import ARKit

/// What one framework draws. All frameworks share the AR session and the standing point of `ARModel`, so the object stays
/// in the same place of the room when the framework changes.
@MainActor protocol ARStage: AnyObject {
    var framework: ARSettings.Framework { get }
    /// Standing point -> world: +y up, +z forward, meters. Nil hides the object.
    var standingTransform: simd_float4x4? { get set }
}

extension ARSession {
    /// The smallest floor plane an object is put on without being asked.
    private static let minimumFloorSizeM: Float = 0.3

    /// The horizontal surface in the middle of the camera image, or nil when the ray hits none.
    func floorPointAtScreenCenter() -> SIMD3<Float>? {
        guard let camera = currentFrame?.camera.transform else { return nil }
        let direction = -SIMD3(camera.columns.2.x, camera.columns.2.y, camera.columns.2.z)
        let targets: [ARRaycastQuery.Target] = [.existingPlaneGeometry, .estimatedPlane, .existingPlaneInfinite]
        return targets.lazy.compactMap { target in
            self.raycast(ARRaycastQuery(origin: camera.position, direction: direction, allowing: target,
                                        alignment: .horizontal)).first?.worldTransform.position
        }.first
    }

    /// The middle of the first floor plane, once tracking is normal.
    func firstFloorPoint() -> SIMD3<Float>? {
        guard let frame = currentFrame, case .normal = frame.camera.trackingState else { return nil }
        let floor = frame.anchors.lazy.compactMap { $0 as? ARPlaneAnchor }.first {
            $0.classification == .floor && min($0.planeExtent.width, $0.planeExtent.height) >= Self.minimumFloorSizeM
        }
        guard let floor else { return nil }
        let center = floor.transform * SIMD4(floor.center, 1)
        return SIMD3(center.x, center.y, center.z)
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
    /// World tracking with gravity alignment and horizontal planes, plus what `framework` uses: people segmentation in both,
    /// RealityKit the LiDAR mesh and environment light, our renderer the LiDAR depth image or the mesh.
    func makeConfiguration(for framework: Framework) -> ARWorldTrackingConfiguration {
        typealias World = ARWorldTrackingConfiguration
        let configuration = World()
        configuration.worldAlignment = .gravity
        configuration.planeDetection = .horizontal
        let canBuildMesh = World.supportsSceneReconstruction(.mesh)
        if framework == .metal {
            if isOcclusionOn, occlusionSource == .mesh, canBuildMesh { configuration.sceneReconstruction = .mesh }
            if isOcclusionOn, occlusionSource == .depth, World.supportsFrameSemantics(.smoothedSceneDepth) {
                configuration.frameSemantics.insert(.smoothedSceneDepth)
            }
        } else {
            configuration.environmentTexturing = .automatic
            if canBuildMesh { configuration.sceneReconstruction = .mesh }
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
    /// After an interruption ARKit looks for the old room again.
    var onRelocalizing: (@MainActor () -> Void)?
    private var wasTracking = false

    func session(_ session: ARSession, didFailWithError error: Error) {
        AppLog.write("AR session failed: \(error)")
    }

    func sessionWasInterrupted(_ session: ARSession) {
        AppLog.write("AR session interrupted")
    }

    func sessionInterruptionEnded(_ session: ARSession) {
        AppLog.write("AR session interruption ended")
    }

    func sessionShouldAttemptRelocalization(_ session: ARSession) -> Bool { true }

    /// Main thread: the session has no delegate queue.
    func session(_ session: ARSession, cameraDidChangeTrackingState camera: ARCamera) {
        AppLog.write("tracking \(camera.trackingState)")
        switch camera.trackingState {
        case .normal:
            wasTracking = true
        case .limited(.relocalizing):
            MainActor.assumeIsolated { onRelocalizing?() }
        case .notAvailable, .limited(.initializing):
            guard wasTracking else { return }
            wasTracking = false
            MainActor.assumeIsolated { onWorldRestart?() }
        default:
            break
        }
    }
}
