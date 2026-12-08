import Metal
import XCTest
import simd
@testable import SplatCore

/// The sort test scene of issue #85 must be right itself before it can judge another renderer.
final class SortTestAssetTests: XCTestCase {
    func testPatchesMoveAsDocumented() throws {
        let asset = try SortTestAsset.make()
        let perPatch = SortTestAsset.splatsPerSide * SortTestAsset.splatsPerSide
        XCTAssertEqual(asset.count, 2 * perPatch)
        for time: Float in [0, 0.25, 0.5, 1] {
            for (isFirst, middleIndex) in [(true, perPatch / 2), (false, perPatch + perPatch / 2)] {
                let error = simd_distance(asset.position(middleIndex, t: time), SortTestAsset.center(isFirst: isFirst, time: time))
                XCTAssertLessThan(error, 1e-4, "t \(time)")
            }
        }
        let front = SIMD3<Float>(0, SortTestAsset.heightM, 1)
        let back = SIMD3<Float>(0, SortTestAsset.heightM, -1)
        XCTAssertTrue(SortTestAsset.isFirstNearer(eye: front, time: 0))
        XCTAssertFalse(SortTestAsset.isFirstNearer(eye: front, time: 1))
        XCTAssertFalse(SortTestAsset.isFirstNearer(eye: back, time: 0))
    }

    /// Our renderer sorts every frame, so the middle of the image always shows the nearer patch.
    func testOurRendererShowsTheNearerPatch() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal is not available") }
        let renderer = try SplatRenderer(device: device, configuration: .init(colorFormat: .rgba16Float,
                                                                              depthFormat: .depth32Float, viewCount: 1))
        renderer.colorMode = .gamma
        var model = matrix_identity_float4x4
        model.columns.3.y = -SortTestAsset.heightM
        for time: Float in [0, 0.45, 0.55, 1] {
            try renderer.setObjects([SplatObject(asset: SortTestAsset.make(), model: model, time: time, solidOpacity: true)])
            let color = try renderOriginView(renderer, device: device).color
            let size = Int(Double(color.count / 4).squareRoot())
            let middle = 4 * (size / 2 * size + size / 2)
            let rgba = color[middle..<(middle + 4)].map { Float(Float16(bitPattern: $0)) }
            let isFirst = SortTestAsset.isFirstNearer(eye: SIMD3(0, SortTestAsset.heightM, 1), time: time)
            let expected = isFirst ? SortTestAsset.firstColor : SortTestAsset.secondColor
            XCTAssertGreaterThan(rgba[3], 0.99, "opaque at t \(time)")
            for channel in 0..<3 { XCTAssertEqual(rgba[channel], Float(expected[channel]) / 255, accuracy: 0.02, "t \(time)") }
        }
    }
}
