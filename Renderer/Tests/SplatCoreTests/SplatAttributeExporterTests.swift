import Metal
import XCTest
import simd
@testable import SplatCore

/// Attribute export for RealityKit (issue #85): the arrays must describe the same Gaussians our renderer draws.
final class SplatAttributeExporterTests: XCTestCase {
    /// The bundled penguin, solid and not solid: same center and alpha, and R S^2 R^T equals our covariance. The
    /// rotation is read as a standard (w, x, y, z) quaternion by simd, not by the shader's own matrix.
    func testPenguinMatchesOurEvaluation() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal is not available") }
        let asset = try SplatvAsset(url: penguinURL)
        XCTAssertEqual(asset.count, 60_091)
        for (time, isSolid) in [(Float(0), true), (0.3, true), (1, true), (0.3, false)] {
            let exported = try exportAttributes(device: device, asset: asset, time: time, isSolid: isSolid)
            let evaluated = try evaluateWithRenderer(device: device, asset: asset, time: time, isSolid: isSolid)
            var largestCenterError: Float = 0, largestAlphaError: Float = 0, largestCovarianceError: Float = 0
            for (splat, ours) in zip(exported, evaluated) {
                XCTAssertTrue(splat.isFinite)
                largestAlphaError = max(largestAlphaError, abs(splat.opacity - ours.alpha))
                guard ours.alpha > 0 else { continue }
                largestCenterError = max(largestCenterError, simd_reduce_max(simd_abs(splat.position - ours.center)))
                // Relative to the largest variance of the splat, so small splats count as much as large ones.
                let variance = simd_reduce_max(splat.scale * splat.scale)
                let error = simd_reduce_max(simd_abs(splat.covarianceDiagonal - ours.covarianceDiagonal))
                let crossError = simd_reduce_max(simd_abs(splat.covarianceCross - ours.covarianceCross))
                largestCovarianceError = max(largestCovarianceError, max(error, crossError) / max(variance, 1e-12))
            }
            XCTAssertEqual(largestCenterError, 0, accuracy: 1e-6, "t \(time)")
            XCTAssertEqual(largestAlphaError, 0, accuracy: 1e-6, "t \(time)")
            XCTAssertEqual(largestCovarianceError, 0, accuracy: 1e-4, "t \(time)")
        }
    }

    /// A splat cut by the temporal opacity and one with a zero quaternion (normalizing gives NaN) stay in the arrays
    /// as finite, transparent splats.
    func testCutAndBrokenSplatsAreFiniteAndTransparent() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal is not available") }
        let splats = [TestSplat(p: SIMD3(1, 2, 3)),
                      TestSplat(p: SIMD3(4, 5, 6), trbfCenter: 0, trbfScale: 0.1),
                      TestSplat(p: SIMD3(7, 8, 9), rotation: .zero)]
        let asset = try SplatvAsset(data: makeSplatv(splats), name: "broken")
        let exported = try exportAttributes(device: device, asset: asset, time: 0.4, isSolid: false)
        XCTAssertEqual(exported.count, 3)
        XCTAssertTrue(exported.allSatisfy(\.isFinite))
        XCTAssertGreaterThan(exported[0].opacity, 0.5)
        XCTAssertEqual(exported[1].opacity, 0)
        XCTAssertEqual(exported[2].opacity, 0)
        XCTAssertEqual(exported[1].position, SIMD3(4, 5, 6))
        let solid = try exportAttributes(device: device, asset: asset, time: 0.4, isSolid: true)
        XCTAssertEqual(solid[1].opacity, 1, "solid ignores the temporal opacity")
    }

    func testZerothOrderCoefficientsGiveTheFileColorBack() throws {
        let asset = try SplatvAsset(data: makeSplatv([TestSplat(p: .zero, rgb: SIMD3(255, 128, 0))]), name: "color")
        func color(isLinear: Bool) -> [Float] {
            SplatAttributeExporter.zerothOrderCoefficients(asset: asset, isLinear: isLinear)
                .map { 0.5 + SplatAttributeExporter.zerothOrderBasis * $0 }
        }
        for (value, expected) in zip(color(isLinear: false), [1, 128.0 / 255, 0] as [Float]) {
            XCTAssertEqual(value, expected, accuracy: 1e-6)
        }
        // 128 / 255 in sRGB is 0.21586 in linear light.
        for (value, expected) in zip(color(isLinear: true), [1, 0.21586, 0] as [Float]) {
            XCTAssertEqual(value, expected, accuracy: 1e-5)
        }
    }
}

// MARK: - Helpers

private let penguinURL = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("App/LifeSize4D/Assets/penguin_walk.splatv")

private struct ExportedSplat {
    var position: SIMD3<Float>
    var scale: SIMD3<Float>
    var rotation: SIMD4<Float>
    var opacity: Float

    var isFinite: Bool {
        (0..<3).allSatisfy { position[$0].isFinite && scale[$0].isFinite } && (0..<4).allSatisfy { rotation[$0].isFinite }
            && opacity.isFinite
    }
    private var covariance: simd_float3x3 {
        let r = simd_float3x3(simd_quatf(ix: rotation.y, iy: rotation.z, iz: rotation.w, r: rotation.x))
        return r * simd_float3x3(diagonal: scale * scale) * r.transpose
    }
    var covarianceDiagonal: SIMD3<Float> { SIMD3(covariance[0][0], covariance[1][1], covariance[2][2]) }
    var covarianceCross: SIMD3<Float> { SIMD3(covariance[0][1], covariance[0][2], covariance[1][2]) }
}

private struct EvaluatedSplat {
    var center: SIMD3<Float>
    var alpha: Float
    /// Sigma: the shader stores 4 * Sigma.
    var covarianceDiagonal: SIMD3<Float>
    var covarianceCross: SIMD3<Float>
}

private func run(device: MTLDevice, _ encode: (MTLCommandBuffer) -> Void) throws {
    guard let commandBuffer = device.makeCommandQueue()?.makeCommandBuffer() else {
        throw SplatRenderer.RendererError.allocationFailed
    }
    encode(commandBuffer)
    commandBuffer.commit()
    commandBuffer.waitUntilCompleted()
    if let error = commandBuffer.error { throw error }
}

private func makeBuffer(_ device: MTLDevice, _ length: Int) throws -> MTLBuffer {
    guard let buffer = device.makeBuffer(length: length, options: .storageModeShared) else {
        throw SplatRenderer.RendererError.allocationFailed
    }
    return buffer
}

private func floats(_ buffer: MTLBuffer) -> UnsafeMutablePointer<Float> {
    buffer.contents().assumingMemoryBound(to: Float.self)
}

private func exportAttributes(device: MTLDevice, asset: SplatvAsset, time: Float, isSolid: Bool) throws -> [ExportedSplat] {
    typealias Stride = SplatAttributeExporter.Stride
    let exporter = try SplatAttributeExporter(device: device, asset: asset)
    let count = exporter.count
    let outputs = SplatAttributeExporter.Outputs(position: try makeBuffer(device, count * Stride.position),
                                                 scale: try makeBuffer(device, count * Stride.scale),
                                                 rotation: try makeBuffer(device, count * Stride.rotation),
                                                 opacity: try makeBuffer(device, count * Stride.opacity))
    try run(device: device) { exporter.encode(commandBuffer: $0, time: time, isSolid: isSolid, outputs: outputs) }
    let p = floats(outputs.position), s = floats(outputs.scale), q = floats(outputs.rotation), o = floats(outputs.opacity)
    return (0..<count).map { i in
        ExportedSplat(position: SIMD3(p[3 * i], p[3 * i + 1], p[3 * i + 2]), scale: SIMD3(s[3 * i], s[3 * i + 1], s[3 * i + 2]),
                      rotation: SIMD4(q[4 * i], q[4 * i + 1], q[4 * i + 2], q[4 * i + 3]), opacity: o[i])
    }
}

/// Runs the renderer's own kernel (evaluateSplats) into a readable buffer.
private func evaluateWithRenderer(device: MTLDevice, asset: SplatvAsset, time: Float, isSolid: Bool) throws -> [EvaluatedSplat] {
    let url = try XCTUnwrap(Bundle.module.url(forResource: "SplatShaders", withExtension: "metal"))
    let library = try device.makeLibrary(source: String(contentsOf: url, encoding: .utf8), options: nil)
    let pipeline = try device.makeComputePipelineState(function: XCTUnwrap(library.makeFunction(name: "evaluateSplats")))
    let raw = try makeBuffer(device, asset.raw.count * 4)
    asset.raw.withUnsafeBytes { raw.contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
    let output = try makeBuffer(device, asset.count * SplatRenderer.evalSplatStride)
    var uniforms = ObjectUniforms(model: matrix_identity_float4x4, time: time, baseIndex: 0, count: UInt32(asset.count),
                                  objectIndex: 0, flags: isSolid ? 1 : 0)
    try run(device: device) { commandBuffer in
        let encoder = commandBuffer.makeComputeCommandEncoder()!
        encoder.setComputePipelineState(pipeline)
        encoder.setBuffer(raw, offset: 0, index: 0)
        encoder.setBuffer(output, offset: 0, index: 1)
        encoder.setBytes(&uniforms, length: MemoryLayout<ObjectUniforms>.stride, index: 2)
        encoder.dispatchThreads(MTLSize(width: asset.count, height: 1, depth: 1),
                                threadsPerThreadgroup: MTLSize(width: 64, height: 1, depth: 1))
        encoder.endEncoding()
    }
    let e = floats(output)      // 12 words: center(3) alpha, covA(3: xx xy xz) rgb, covB(3: yy yz zz) objectIndex
    return (0..<asset.count).map { i in
        let w = e + 12 * i
        return EvaluatedSplat(center: SIMD3(w[0], w[1], w[2]), alpha: w[3],
                              covarianceDiagonal: SIMD3(w[4], w[8], w[10]) / 4, covarianceCross: SIMD3(w[5], w[6], w[9]) / 4)
    }
}
