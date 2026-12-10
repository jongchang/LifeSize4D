import ARKit
import RealityKit

/// The entities of one RealityKit run (R1 or R2).
@MainActor final class RealityKitStage: ARStage {
    private static let backdropRadiusM: Float = 30

    let framework: ARSettings.Framework
    /// Where the object stands: +y up, +z forward, meters.
    let standingPoint = Entity()
    /// Carries the splats for the whole life of the stage. New splats replace its component; it is never removed, because
    /// the app froze once while an entity with per-frame component changes was being removed (2026-12-08).
    let splatEntity = Entity()
    let worldAnchor = AnchorEntity(world: .zero)
    /// Black sphere around the camera that hides the camera image in RealityView (ARView has a setting for it).
    let backdropAnchor = AnchorEntity(.camera)
    /// Keeps the event handlers of this stage alive.
    var subscriptions: [Any] = []
    var standingTransform: simd_float4x4? {
        didSet {
            guard standingTransform != oldValue else { return }
            standingPoint.isEnabled = standingTransform != nil
            if let standingTransform { standingPoint.transform = Transform(matrix: standingTransform) }
        }
    }

    init(framework: ARSettings.Framework) {
        self.framework = framework
        standingPoint.isEnabled = false
        standingPoint.addChild(splatEntity)
        worldAnchor.addChild(standingPoint)
        var black = UnlitMaterial(color: .black)
        black.faceCulling = .none
        let sphere = ModelEntity(mesh: .generateSphere(radius: Self.backdropRadiusM), materials: [black])
        backdropAnchor.addChild(sphere)
        backdropAnchor.isEnabled = false
    }
}
