import ARKit
import RealityKit

/// The AR session and the entities of one framework run. Switching the framework makes a new stage.
@MainActor final class ARStage {
    private static let minimumFloorBounds = SIMD2<Float>(0.3, 0.3)
    private static let backdropRadiusM: Float = 30

    let framework: ARSettings.Framework
    let session: ARSession
    /// Where the object stands: +y up, +z forward, meters. Starts on the floor plane that RealityKit picks.
    let standingPoint = Entity()
    /// Carries the splats for the whole life of the stage. New splats replace its component; it is never removed, because
    /// the app froze once while an entity with per-frame component changes was being removed (2026-12-08).
    let splatEntity = Entity()
    let floorAnchor = AnchorEntity(.plane(.horizontal, classification: .floor, minimumBounds: minimumFloorBounds))
    let placedAnchor = AnchorEntity(world: .zero)
    /// Black sphere around the camera that hides the camera image in RealityView (ARView has a setting for it).
    let backdropAnchor = AnchorEntity(.camera)
    /// Keeps the event handlers of this stage alive.
    var subscriptions: [Any] = []
    private let sessionLogger = SessionLogger()

    init(framework: ARSettings.Framework, session: ARSession) {
        self.framework = framework
        self.session = session
        session.delegate = sessionLogger
        standingPoint.addChild(splatEntity)
        floorAnchor.addChild(standingPoint)
        var black = UnlitMaterial(color: .black)
        black.faceCulling = .none
        let sphere = ModelEntity(mesh: .generateSphere(radius: Self.backdropRadiusM), materials: [black])
        backdropAnchor.addChild(sphere)
        backdropAnchor.isEnabled = false
    }

    /// Moves the object to the floor point in the middle of the screen, facing the camera. Returns the point, or nil
    /// when the ray hits no horizontal surface.
    func placeAtScreenCenter() -> SIMD3<Float>? {
        guard let camera = session.currentFrame?.camera.transform else { return nil }
        let origin = SIMD3(camera.columns.3.x, camera.columns.3.y, camera.columns.3.z)
        let direction = -SIMD3(camera.columns.2.x, camera.columns.2.y, camera.columns.2.z)
        let targets: [ARRaycastQuery.Target] = [.existingPlaneGeometry, .estimatedPlane]
        let hit = targets.lazy.compactMap { [session] target in
            session.raycast(ARRaycastQuery(origin: origin, direction: direction, allowing: target, alignment: .horizontal)).first
        }.first
        guard let column = hit?.worldTransform.columns.3 else { return nil }
        let point = SIMD3(column.x, column.y, column.z)
        let toCamera = origin - point
        placedAnchor.addChild(standingPoint)
        standingPoint.transform = Transform(rotation: simd_quatf(angle: atan2(toCamera.x, toCamera.z), axis: SIMD3(0, 1, 0)),
                                            translation: point)
        return point
    }

    /// Puts the object back on the floor plane that RealityKit picks.
    func returnToFloorAnchor() {
        floorAnchor.addChild(standingPoint)
        standingPoint.transform = .identity
    }

    /// World tracking with gravity alignment, horizontal planes and the LiDAR mesh; people segmentation when asked for.
    static func makeConfiguration(settings: ARSettings) -> ARWorldTrackingConfiguration {
        let configuration = ARWorldTrackingConfiguration()
        configuration.worldAlignment = .gravity
        configuration.planeDetection = .horizontal
        configuration.environmentTexturing = .automatic
        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) { configuration.sceneReconstruction = .mesh }
        if settings.isPersonOcclusionOn, ARWorldTrackingConfiguration.supportsFrameSemantics(.personSegmentationWithDepth) {
            configuration.frameSemantics.insert(.personSegmentationWithDepth)
        }
        return configuration
    }

    /// What this device can run together. Written to the log once; the Metal renderer (issue #87) needs it.
    static var supportSummary: String {
        typealias World = ARWorldTrackingConfiguration
        return "AR support: mesh=\(World.supportsSceneReconstruction(.mesh)) "
            + "smoothedSceneDepth=\(World.supportsFrameSemantics(.smoothedSceneDepth)) "
            + "personSegmentationWithDepth=\(World.supportsFrameSemantics(.personSegmentationWithDepth)) "
            + "both=\(World.supportsFrameSemantics([.smoothedSceneDepth, .personSegmentationWithDepth]))"
    }
}

/// Writes AR session problems and tracking changes to the log.
private final class SessionLogger: NSObject, ARSessionDelegate {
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
