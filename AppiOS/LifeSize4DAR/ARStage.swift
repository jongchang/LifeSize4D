import ARKit

/// The AR session of one framework run and where the object stands in it. Switching the framework makes a new stage.
@MainActor protocol ARStage: AnyObject {
    var framework: ARSettings.Framework { get }
    var session: ARSession { get }
    /// Standing point -> world: +y up, +z forward, meters. Nil while the object stands nowhere.
    var standingTransform: simd_float4x4? { get }
    func place(at transform: simd_float4x4)
    /// Puts the object back on the floor plane that the framework picks.
    func returnToFloorAnchor()
}

/// The smallest floor plane an object is put on without being asked.
let minimumFloorBoundsM = SIMD2<Float>(0.3, 0.3)

extension ARStage {
    /// Moves the object to the floor point in the middle of the screen, facing the camera. Returns the point, or nil
    /// when the ray hits no horizontal surface.
    func placeAtScreenCenter() -> SIMD3<Float>? {
        guard let camera = session.currentFrame?.camera.transform else { return nil }
        let direction = -SIMD3(camera.columns.2.x, camera.columns.2.y, camera.columns.2.z)
        let targets: [ARRaycastQuery.Target] = [.existingPlaneGeometry, .estimatedPlane]
        let hit = targets.lazy.compactMap { [session] target in
            session.raycast(ARRaycastQuery(origin: camera.position, direction: direction, allowing: target,
                                           alignment: .horizontal)).first
        }.first
        guard let point = hit?.worldTransform.position else { return nil }
        place(at: .standing(at: point, facing: camera.position))
        return point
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
    /// World tracking with gravity alignment and horizontal planes, plus what `framework` uses: RealityKit the LiDAR mesh,
    /// environment light and people segmentation, our renderer the LiDAR depth image.
    func makeConfiguration(for framework: Framework) -> ARWorldTrackingConfiguration {
        typealias World = ARWorldTrackingConfiguration
        let configuration = World()
        configuration.worldAlignment = .gravity
        configuration.planeDetection = .horizontal
        if framework == .metal {
            if isOcclusionOn, World.supportsFrameSemantics(.smoothedSceneDepth) {
                configuration.frameSemantics.insert(.smoothedSceneDepth)
            }
            return configuration
        }
        configuration.environmentTexturing = .automatic
        if World.supportsSceneReconstruction(.mesh) { configuration.sceneReconstruction = .mesh }
        if isPersonOcclusionOn, World.supportsFrameSemantics(.personSegmentationWithDepth) {
            configuration.frameSemantics.insert(.personSegmentationWithDepth)
        }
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

/// Writes AR session problems and tracking changes to the log.
final class SessionLogger: NSObject, ARSessionDelegate {
    func session(_ session: ARSession, didFailWithError error: Error) {
        AppLog.write("AR session failed: \(error)")
    }

    func sessionWasInterrupted(_ session: ARSession) {
        AppLog.write("AR session interrupted")
    }

    func sessionInterruptionEnded(_ session: ARSession) {
        AppLog.write("AR session interruption ended")
    }

    func session(_ session: ARSession, cameraDidChangeTrackingState camera: ARCamera) {
        AppLog.write("tracking \(camera.trackingState)")
    }
}
