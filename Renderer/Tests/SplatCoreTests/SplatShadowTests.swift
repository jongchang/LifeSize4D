import Metal
import XCTest
import simd
@testable import SplatCore

/// Issue #88 T5: the splat floor shadow maps (transmittance and height sums seen from above).
final class SplatShadowTests: XCTestCase {
    private let alphaHalf: UInt8 = 128      // 0.502
    private let alphaQuarter: UInt8 = 64    // 0.251
    /// The middle of a texel next to the origin (the origin itself is a texel corner), so B there is the splat's peak.
    private let onTexel = shadowTexelM / 2

    func testOneSplatOnTheFloorDarkensByItsAlpha() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let maps = try renderShadowMaps(device: device, objects: [[TestSplat(p: SIMD3(onTexel, 0, onTexel), alpha: alphaHalf,
                                                                              scale: 0.05)]])
        let middle = maps.texel(atX: onTexel, z: onTexel)
        XCTAssertEqual(middle.transmittance, 1 - Float(alphaHalf) / 255, accuracy: 0.01)
        XCTAssertEqual(middle.weight, Float(alphaHalf) / 255, accuracy: 0.01)
        XCTAssertEqual(middle.weightedHeight, 0, accuracy: 1e-4)
        XCTAssertEqual(maps.texel(atX: 0.5, z: 0.5).transmittance, 1, "far from the splat no light is taken")
    }

    func testStackedSplatsMultiplyInEitherOrder() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let low = TestSplat(p: SIMD3(onTexel, 0.2, onTexel), alpha: alphaHalf, scale: 0.05)
        let high = TestSplat(p: SIMD3(onTexel, 0.6, onTexel), alpha: alphaQuarter, scale: 0.05)
        let lowFirst = try renderShadowMaps(device: device, objects: [[low, high]]).texel(atX: onTexel, z: onTexel)
        let highFirst = try renderShadowMaps(device: device, objects: [[high, low]]).texel(atX: onTexel, z: onTexel)
        let a = Float(alphaHalf) / 255, b = Float(alphaQuarter) / 255
        XCTAssertEqual(lowFirst.transmittance, (1 - a) * (1 - b), accuracy: 0.01)
        XCTAssertEqual(lowFirst.transmittance, highFirst.transmittance, accuracy: 1e-3, "no sorting needed")
        XCTAssertEqual(lowFirst.weightedHeight / lowFirst.weight, (a * 0.2 + b * 0.6) / (a + b), accuracy: 0.01)
    }

    func testOnlyTheChosenObjectCastsTheShadow() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let maps = try renderShadowMaps(device: device, objects: [[TestSplat(p: SIMD3(-0.3, 0, 0), alpha: alphaHalf, scale: 0.05)],
                                                                  [TestSplat(p: SIMD3(0.3, 0, 0), alpha: alphaHalf, scale: 0.05)]])
        XCTAssertLessThan(maps.texel(atX: -0.3, z: 0).transmittance, 0.6)
        XCTAssertEqual(maps.texel(atX: 0.3, z: 0).transmittance, 1)
    }

    func testTheShadowFollowsTheModelTransform() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        var model = matrix_identity_float4x4
        model.columns.3 = SIMD4(0.25, 0.4, -0.35, 1)
        let maps = try renderShadowMaps(device: device, objects: [[TestSplat(p: .zero, alpha: alphaHalf, scale: 0.05)]],
                                        model: model)
        let darkest = try XCTUnwrap(maps.transmittance.indices.min { maps.transmittance[$0] < maps.transmittance[$1] })
        let world = maps.world(ofTexel: darkest)
        XCTAssertEqual(world.x, 0.25, accuracy: maps.texelM)
        XCTAssertEqual(world.y, -0.35, accuracy: maps.texelM, "row 0 is the -z edge")
        let middle = maps.texel(atX: 0.25, z: -0.35)
        XCTAssertEqual(middle.weightedHeight / middle.weight, 0.4, accuracy: 0.01)
    }
}

// MARK: - Helpers

private let shadowTextureSize = 64
private let shadowHalfExtentM: Float = 1
private let shadowTexelM = 2 * shadowHalfExtentM / Float(shadowTextureSize)

private struct ShadowMaps {
    let size: Int
    let halfExtentM: Float
    let transmittance: [Float]
    /// (B * height, B) per texel.
    let heightSums: [SIMD2<Float>]

    var texelM: Float { 2 * halfExtentM / Float(size) }

    /// The texel under world (x, z), with the map centered on the origin.
    func texel(atX x: Float, z: Float) -> (transmittance: Float, weightedHeight: Float, weight: Float) {
        let column = min(max(Int((x + halfExtentM) / texelM), 0), size - 1)
        let row = min(max(Int((z + halfExtentM) / texelM), 0), size - 1)
        let index = row * size + column
        return (transmittance[index], heightSums[index].x, heightSums[index].y)
    }

    /// World (x, z) of the middle of texel `index`.
    func world(ofTexel index: Int) -> SIMD2<Float> {
        SIMD2(Float(index % size) + 0.5, Float(index / size) + 0.5) * texelM - halfExtentM
    }
}

/// Fills the shadow maps from object 0 of `objects` (one object per array), centered on the world origin, floor y = 0.
private func renderShadowMaps(device: MTLDevice, objects: [[TestSplat]],
                              model: simd_float4x4 = matrix_identity_float4x4) throws -> ShadowMaps {
    let renderer = try SplatRenderer(device: device, configuration: .init(colorFormat: .rgba16Float,
                                                                          depthFormat: .depth32Float, viewCount: 1))
    try renderer.setObjects(try objects.enumerated().map { index, splats in
        SplatObject(asset: try SplatvAsset(data: makeSplatv(splats), name: "object \(index)"), model: model, solidOpacity: true)
    })
    let map = try SplatShadowMap(splatRenderer: renderer, textureSize: shadowTextureSize)
    map.halfExtentM = shadowHalfExtentM
    let queue = try XCTUnwrap(device.makeCommandQueue())
    let commandBuffer = try XCTUnwrap(queue.makeCommandBuffer())
    let frame = try XCTUnwrap(renderer.prepareFrame(commandBuffer: commandBuffer, eyeWorld: SIMD3(0, 1, 1)))
    XCTAssertTrue(map.encode(commandBuffer: commandBuffer, frame: frame, center: .zero, floorY: 0))
    commandBuffer.commit()
    commandBuffer.waitUntilCompleted()
    XCTAssertNil(commandBuffer.error)
    let transmittance = try readHalfs(map.transmittance, channels: 1, device: device, queue: queue)
    let sums = try readHalfs(map.heightSums, channels: 2, device: device, queue: queue)
    return ShadowMaps(size: map.transmittance.width, halfExtentM: map.halfExtentM, transmittance: transmittance,
                      heightSums: stride(from: 0, to: sums.count, by: 2).map { SIMD2(sums[$0], sums[$0 + 1]) })
}

/// Level 0 of a private half-float texture.
private func readHalfs(_ texture: MTLTexture, channels: Int, device: MTLDevice, queue: MTLCommandQueue) throws -> [Float] {
    let size = texture.width
    let bytesPerRow = size * channels * MemoryLayout<Float16>.stride
    let buffer = try XCTUnwrap(device.makeBuffer(length: bytesPerRow * size, options: .storageModeShared))
    let commandBuffer = try XCTUnwrap(queue.makeCommandBuffer())
    let blit = try XCTUnwrap(commandBuffer.makeBlitCommandEncoder())
    blit.copy(from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
              sourceSize: MTLSize(width: size, height: size, depth: 1), to: buffer, destinationOffset: 0,
              destinationBytesPerRow: bytesPerRow, destinationBytesPerImage: bytesPerRow * size)
    blit.endEncoding()
    commandBuffer.commit()
    commandBuffer.waitUntilCompleted()
    let halfs = buffer.contents().bindMemory(to: Float16.self, capacity: size * size * channels)
    return (0..<size * size * channels).map { Float(halfs[$0]) }
}
