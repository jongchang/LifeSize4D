import Metal
import XCTest
import simd
@testable import SplatCore

/// Room light (issue #15): readings, the estimator's reference / smoothing / clamping, the sum with the manual values,
/// and the GPU mean of a cube texture.
final class AmbientLightTests: XCTestCase {
    private static let white = SIMD3<Float>(repeating: 1)

    // MARK: - Reading

    /// A phone that starts in a dark room: darker than neutral from the first reading on, also after a reset.
    func testFixedReferenceDarkensFromTheFirstReading() throws {
        let neutral = try XCTUnwrap(AmbientLightReading(intensity: 1000, colorTemperatureK: 6500))
        var estimator = AmbientLightEstimator(fixedReference: neutral, exposureEVRange: -3...1)
        for _ in 0..<2 {
            estimator.add(try XCTUnwrap(AmbientLightReading(intensity: 250, colorTemperatureK: 6500)), time: 0)
            XCTAssertEqual(estimator.correction.exposureEV, -2, accuracy: 0.01)
            estimator.reset()
            XCTAssertEqual(estimator.correction, .zero)
        }
    }

    /// The phone's light estimate (issue #87): half the light is -1 EV, a lamp at 3000 K is warmer than daylight.
    func testPhoneLightEstimateFollowsIntensityAndTemperature() throws {
        var estimator = AmbientLightEstimator()
        estimator.add(try XCTUnwrap(AmbientLightReading(intensity: 1000, colorTemperatureK: 6500)), time: 0)
        XCTAssertEqual(estimator.correction, .zero, "the first room is the reference")
        estimator.add(try XCTUnwrap(AmbientLightReading(intensity: 500, colorTemperatureK: 3000)), time: 60)
        XCTAssertEqual(estimator.correction.exposureEV, -1, accuracy: 0.01)
        XCTAssertGreaterThan(estimator.correction.temperature, 0)
        XCTAssertNil(AmbientLightReading(intensity: 0, colorTemperatureK: 5000))
    }

    func testDisplayP3WhiteIsNeutralAndScaledByTheCameraReference() throws {
        // Both spaces share the D65 white: each row of the matrix sums to 1.
        for row in 0..<3 {
            let sum = (0..<3).reduce(Float(0)) { $0 + AmbientLightReading.linearSRGBFromDisplayP3[$1][row] }
            XCTAssertEqual(sum, 1, accuracy: 1e-5)
        }
        let reading = try XCTUnwrap(AmbientLightReading(meanDisplayP3: Self.white * 0.5, cameraScaleReference: 4))
        XCTAssertEqual(reading.log2Luminance, 1, accuracy: 1e-5)           // 0.5 * 4 = 2
        XCTAssertEqual(reading.log2RedOverBlue, 0, accuracy: 1e-5)
    }

    func testTooDarkOrInvalidReadingsAreDropped() {
        XCTAssertNil(AmbientLightReading(meanDisplayP3: .zero, cameraScaleReference: 1))
        XCTAssertNil(AmbientLightReading(meanDisplayP3: Self.white, cameraScaleReference: .nan))
    }

    /// Strong orange light leaves sRGB (blue < 0 after the conversion): still a reading, at the warm limit.
    func testOutOfGamutWarmLightGivesTheWarmLimit() throws {
        let reading = try XCTUnwrap(AmbientLightReading(meanDisplayP3: SIMD3(1, 0.6, 0.02), cameraScaleReference: 1))
        var estimator = AmbientLightEstimator()
        estimator.add(AmbientLightReading(log2Luminance: reading.log2Luminance, log2RedOverBlue: 0), time: 0)
        estimator.add(reading, time: 100)
        XCTAssertEqual(estimator.correction.temperature, AmbientLightEstimator.temperatureRange.upperBound)
    }

    // MARK: - Estimator

    func testFirstReadingIsTheReference() {
        var estimator = AmbientLightEstimator()
        XCTAssertEqual(estimator.correction, .zero)
        estimator.add(AmbientLightReading(log2Luminance: 3, log2RedOverBlue: 0.5), time: 10)
        XCTAssertEqual(estimator.correction, .zero)
    }

    func testCorrectionFollowsTheRoomRelativeToTheReference() {
        var estimator = AmbientLightEstimator()
        estimator.add(AmbientLightReading(log2Luminance: 0, log2RedOverBlue: 0), time: 0)
        // Half the light and a slightly warmer color, held long after the time constant.
        estimator.add(AmbientLightReading(log2Luminance: -1, log2RedOverBlue: 0.5), time: 100)
        let correction = estimator.correction
        XCTAssertEqual(correction.exposureEV, -1, accuracy: 1e-4)
        // Red / blue x 2^0.5 = temperature 0.5 (gains 2^(+-0.5 t) give a ratio 2^t).
        XCTAssertEqual(correction.temperature, 0.5, accuracy: 1e-4)
    }

    func testSmoothingReaches63PercentAfterOneTimeConstant() {
        var estimator = AmbientLightEstimator()
        estimator.add(AmbientLightReading(log2Luminance: 0, log2RedOverBlue: 0), time: 0)
        estimator.add(AmbientLightReading(log2Luminance: -1, log2RedOverBlue: 0),
                      time: AmbientLightEstimator.smoothingTimeConstantS)
        XCTAssertEqual(estimator.correction.exposureEV, -(1 - exp(-1)), accuracy: 1e-5)
    }

    func testCorrectionIsClamped() {
        var estimator = AmbientLightEstimator()
        estimator.add(AmbientLightReading(log2Luminance: 0, log2RedOverBlue: 0), time: 0)
        estimator.add(AmbientLightReading(log2Luminance: -6, log2RedOverBlue: 5), time: 100)
        XCTAssertEqual(estimator.correction.exposureEV, AmbientLightEstimator.exposureEVRange.lowerBound)
        XCTAssertEqual(estimator.correction.temperature, AmbientLightEstimator.temperatureRange.upperBound)
    }

    func testUseCurrentAsReferenceAndResetStartOver() {
        var estimator = AmbientLightEstimator()
        estimator.add(AmbientLightReading(log2Luminance: 0, log2RedOverBlue: 0), time: 0)
        estimator.add(AmbientLightReading(log2Luminance: -1, log2RedOverBlue: 0), time: 100)
        estimator.useCurrentAsReference()
        XCTAssertEqual(estimator.correction, .zero)
        estimator.reset()
        estimator.add(AmbientLightReading(log2Luminance: 4, log2RedOverBlue: 1), time: 1)   // earlier time: fine
        XCTAssertEqual(estimator.correction, .zero)
    }

    func testTimeGoingBackwardsRestartsTheSmoothing() {
        var estimator = AmbientLightEstimator()
        estimator.add(AmbientLightReading(log2Luminance: 0, log2RedOverBlue: 0), time: 50)
        estimator.add(AmbientLightReading(log2Luminance: -1, log2RedOverBlue: 0), time: 10)
        XCTAssertEqual(estimator.correction.exposureEV, -1, accuracy: 1e-6)
    }

    // MARK: - Sum with the manual values

    func testZeroCorrectionGivesTheManualAdjustment() {
        let manual = ColorAdjustment(exposure: exp2(-0.7), temperature: 0.35, saturation: 0.8)
        XCTAssertEqual(AutoLightCorrection.zero.applied(toExposureEV: -0.7, temperature: 0.35, saturation: 0.8), manual)
    }

    func testCorrectionAddsStopsAndClampsTemperature() {
        let correction = AutoLightCorrection(exposureEV: -1, temperature: 0.8)
        let adjusted = correction.applied(toExposureEV: 0.5, temperature: 0.5, saturation: 1.2)
        XCTAssertEqual(adjusted.exposure, exp2(-0.5), accuracy: 1e-6)
        XCTAssertEqual(adjusted.temperature, 1)
        XCTAssertEqual(adjusted.saturation, 1.2)
    }

    // MARK: - GPU mean of a cube

    func testMipLevelIsTheSmallestFaceAtLeastTheTarget() {
        XCTAssertEqual(EnvironmentCubeAverager.mipLevel(baseFaceSize: 256, mipmapLevelCount: 9), 4)   // 256 -> 16
        XCTAssertEqual(EnvironmentCubeAverager.mipLevel(baseFaceSize: 256, mipmapLevelCount: 1), 0)
        XCTAssertEqual(EnvironmentCubeAverager.mipLevel(baseFaceSize: 8, mipmapLevelCount: 4), 0)
        XCTAssertEqual(EnvironmentCubeAverager.mipLevel(baseFaceSize: 40, mipmapLevelCount: 6), 1)     // 40 -> 20
    }

    func testUniformCubeMeansItsColor() throws {
        let color = SIMD4<Float>(0.5, 0.25, 0.125, 1)
        let mean = try averageCube(faceSize: 16, levels: 1) { _, _ in color }
        XCTAssertEqual(simd_distance(mean, SIMD3(color.x, color.y, color.z)), 0, accuracy: 1e-5)
    }

    /// Every face covers 1/6 of the sphere, so face values 1...6 average to 3.5 whatever the texel weights.
    func testFacesWeighEqually() throws {
        let mean = try averageCube(faceSize: 16, levels: 1) { face, _ in SIMD4(Float(face + 1), 1, 1, 1) }
        XCTAssertEqual(mean.x, 3.5, accuracy: 1e-4)
        XCTAssertEqual(mean.y, 1, accuracy: 1e-5)
    }

    /// Texels near the face corners cover less solid angle: a face that is bright only at its center averages
    /// higher than its share of texels.
    func testTexelsAreWeightedBySolidAngle() throws {
        let size = 16
        let mean = try averageCube(faceSize: size, levels: 1) { _, texel in
            let x = texel % size, y = texel / size
            let isCenter = (size / 4..<3 * size / 4).contains(x) && (size / 4..<3 * size / 4).contains(y)
            return SIMD4(isCenter ? 1 : 0, 0, 0, 1)
        }
        XCTAssertGreaterThan(mean.x, 0.25 + 0.05, "center quarter of the texels has more than a quarter of the weight")
        XCTAssertLessThan(mean.x, 0.5)
    }

    /// With mipmaps, the reduction reads the 16-wide level, not the base.
    func testReadsTheCoarseMipLevel() throws {
        let mean = try averageCube(faceSize: 64, levels: 7) { _, _ in SIMD4(1, 1, 1, 1) } level: { level in
            level == 2 ? SIMD4(0.2, 0.4, 0.6, 1) : SIMD4(9, 9, 9, 1)
        }
        XCTAssertEqual(simd_distance(mean, SIMD3(0.2, 0.4, 0.6)), 0, accuracy: 1e-5)
    }
}

// MARK: - GPU helpers

/// Fills a float cube texture (base level from `value(face, texel)`; other levels with `level(n)` when given) and
/// returns the averager's mean.
private func averageCube(faceSize: Int, levels: Int, value: (Int, Int) -> SIMD4<Float>,
                         level: ((Int) -> SIMD4<Float>)? = nil) throws -> SIMD3<Float> {
    guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal is not available") }
    let descriptor = MTLTextureDescriptor.textureCubeDescriptor(pixelFormat: .rgba32Float, size: faceSize,
                                                                mipmapped: levels > 1)
    descriptor.mipmapLevelCount = levels
    descriptor.usage = [.shaderRead]
    descriptor.storageMode = .shared
    guard let cube = device.makeTexture(descriptor: descriptor) else { throw SplatRenderer.RendererError.allocationFailed }
    for mip in 0..<levels {
        let size = max(faceSize >> mip, 1)
        for face in 0..<6 {
            var texels = [SIMD4<Float>](repeating: .zero, count: size * size)
            for i in texels.indices { texels[i] = level.map { $0(mip) } ?? value(face, i) }
            texels.withUnsafeBytes {
                cube.replace(region: MTLRegionMake2D(0, 0, size, size), mipmapLevel: mip, slice: face,
                             withBytes: $0.baseAddress!, bytesPerRow: size * 16, bytesPerImage: size * size * 16)
            }
        }
    }
    let renderer = try SplatRenderer(device: device, configuration: .init(colorFormat: .rgba16Float,
                                                                          depthFormat: .depth32Float, viewCount: 1))
    let averager = try EnvironmentCubeAverager(splatRenderer: renderer)
    guard let queue = device.makeCommandQueue(), let commandBuffer = queue.makeCommandBuffer(),
          let output = averager.encodeMean(of: cube, commandBuffer: commandBuffer) else {
        throw SplatRenderer.RendererError.allocationFailed
    }
    commandBuffer.commit()
    commandBuffer.waitUntilCompleted()
    if let error = commandBuffer.error { throw error }
    return try XCTUnwrap(EnvironmentCubeAverager.mean(from: output))
}
