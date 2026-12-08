import RealityKit
import simd
import SplatCore
import UIKit

/// Solid-color splat patches between two rows of unlit squares of the same sRGB color. The colors match when the
/// splat color conversion is right. Top row: unlit without tone mapping. Bottom row: unlit with tone mapping.
enum ColorChart {
    static let colors: [SIMD3<Float>] = [SIMD3(255, 255, 255), SIMD3(128, 128, 128), SIMD3(32, 32, 32),
                                         SIMD3(200, 60, 60), SIMD3(60, 160, 80), SIMD3(60, 90, 200)].map { $0 / 255 }
    private static let patchSizeM: Float = 0.1
    private static let patchSpacingM: Float = 0.11
    private static let splatRowHeightM: Float = 0.8
    private static let referenceRowOffsetM: Float = 0.14

    // A patch is a flat grid of opaque splats that overlap enough to have no visible pattern in the middle.
    private static let splatSpacingM: Float = 0.005
    private static let splatDeviationM: Float = 0.005
    private static let splatThicknessM: Float = 0.0001
    private static let splatsPerSide = 17

    /// Splats of the middle row, in meters from the standing point (the chart faces +z).
    static func makeArrays(isLinear: Bool) -> SplatArrays {
        var arrays = SplatArrays()
        let half = Float(splatsPerSide - 1) / 2
        for (index, color) in colors.enumerated() {
            let value = isLinear ? SplatAttributeExporter.linear(fromSRGB: color) : color
            let coefficient = SplatAttributeExporter.zerothOrderCoefficient(color: value)
            for row in 0..<splatsPerSide {
                for column in 0..<splatsPerSide {
                    arrays.positions += [patchX(index) + (Float(column) - half) * splatSpacingM,
                                         splatRowHeightM + (Float(row) - half) * splatSpacingM, 0]
                    arrays.scales += [splatDeviationM, splatDeviationM, splatThicknessM]
                    arrays.rotations += [1, 0, 0, 0]
                    arrays.opacities.append(1)
                    arrays.colors += [coefficient.x, coefficient.y, coefficient.z]
                }
            }
        }
        return arrays
    }

    /// The unlit reference squares above and below the splat row.
    @MainActor static func makeReferences() -> Entity {
        let parent = Entity()
        let mesh = MeshResource.generatePlane(width: patchSizeM, height: patchSizeM)
        for (index, color) in colors.enumerated() {
            let uiColor = UIColor(red: CGFloat(color.x), green: CGFloat(color.y), blue: CGFloat(color.z), alpha: 1)
            for (isToneMapped, offset) in [(false, referenceRowOffsetM), (true, -referenceRowOffsetM)] {
                let material = UnlitMaterial(color: uiColor, applyPostProcessToneMap: isToneMapped)
                let square = ModelEntity(mesh: mesh, materials: [material])
                square.position = SIMD3(patchX(index), splatRowHeightM + offset, 0)
                parent.addChild(square)
            }
        }
        return parent
    }

    private static func patchX(_ index: Int) -> Float {
        (Float(index) - Float(colors.count - 1) / 2) * patchSpacingM
    }
}
