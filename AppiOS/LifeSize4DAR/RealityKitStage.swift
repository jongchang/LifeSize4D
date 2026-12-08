import ARKit
import RealityKit

/// The entities of one RealityKit run (R1 or R2).
@MainActor final class RealityKitStage: ARStage {
    private static let backdropRadiusM: Float = 30

    let framework: ARSettings.Framework
    let session: ARSession
    /// Where the object stands: +y up, +z forward, meters. Starts on the floor plane that RealityKit picks.
    let standingPoint = Entity()
    /// Carries the splats for the whole life of the stage. New splats replace its component; it is never removed, because
    /// the app froze once while an entity with per-frame component changes was being removed (2026-12-08).
    let splatEntity = Entity()
    let floorAnchor = AnchorEntity(.plane(.horizontal, classification: .floor, minimumBounds: minimumFloorBoundsM))
    let placedAnchor = AnchorEntity(world: .zero)
    /// Black sphere around the camera that hides the camera image in RealityView (ARView has a setting for it).
    let backdropAnchor = AnchorEntity(.camera)
    /// Keeps the event handlers of this stage alive.
    var subscriptions: [Any] = []
    private let sessionLogger = SessionLogger()

    var standingTransform: simd_float4x4? { standingPoint.transformMatrix(relativeTo: nil) }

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

    func place(at transform: simd_float4x4) {
        placedAnchor.addChild(standingPoint)
        standingPoint.transform = Transform(matrix: transform)
    }

    func returnToFloorAnchor() {
        floorAnchor.addChild(standingPoint)
        standingPoint.transform = .identity
    }
}
