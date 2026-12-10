import RealityKit
import SplatCore
import UIKit

/// The answer to the sort test: a small square above the patches in the color of the patch that is nearer to the camera.
/// When RealityKit sorts by the current positions, the big patch below has the same color at all times.
@MainActor final class SortMarker {
    private static let sizeM: Float = 0.06
    private static let heightAbovePatchesM: Float = 0.2

    let entity = Entity()
    private let first = SortMarker.makeSquare(color: SortTestAsset.firstColor)
    private let second = SortMarker.makeSquare(color: SortTestAsset.secondColor)

    init() {
        entity.position = SIMD3(0, SortTestAsset.heightM + Self.heightAbovePatchesM, 0)
        entity.addChild(first)
        entity.addChild(second)
    }

    /// `eye` is the camera position in meters from the standing point. `time` is the t the patches were last handed to
    /// RealityKit with, not the t that was asked for: an update that is skipped leaves the patches where they were (issue #94).
    func update(eye: SIMD3<Float>, time: Float) {
        let isFirstNearer = SortTestAsset.isFirstNearer(eye: eye, time: time)
        first.isEnabled = isFirstNearer
        second.isEnabled = !isFirstNearer
    }

    private static func makeSquare(color: SIMD3<UInt8>) -> Entity {
        let uiColor = UIColor(red: CGFloat(color.x) / 255, green: CGFloat(color.y) / 255, blue: CGFloat(color.z) / 255, alpha: 1)
        var material = UnlitMaterial(color: uiColor, applyPostProcessToneMap: false)
        material.faceCulling = .none        // also visible from behind
        return ModelEntity(mesh: .generatePlane(width: sizeM, height: sizeM), materials: [material])
    }
}
