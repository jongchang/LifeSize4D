import Foundation
import Metal
import simd

// Automatic exposure and white balance from the room light (issue #15, DESIGN.md section 4 'Room light').
// ARKit's EnvironmentLightEstimationProvider gives a cube texture of the surroundings (linear HDR, Display P3) and a
// camera scale reference. `EnvironmentCubeAverager` reduces the cube to one mean color on the GPU, and
// `AmbientLightEstimator` turns a stream of those means into a correction that is added to the manual color
// adjustment (issue #1). Pure logic and Metal only, so both are unit-tested on the Mac; the ARKit side is in the app.

// MARK: - Reading

/// One estimate of the room light, in log2 units so that smoothing and differences are ratios.
public struct AmbientLightReading: Equatable, Sendable {
    /// Readings darker than this (in camera-scaled linear luminance) carry no usable color and are dropped.
    public static let minimumLuminance: Float = 1e-6
    /// Linear Display P3 -> linear sRGB (Rec. 709 primaries), both D65. Columns are the P3 primaries in sRGB.
    public static let linearSRGBFromDisplayP3 = simd_float3x3(rows: [
        SIMD3<Float>(1.2249401, -0.2249404, 0),
        SIMD3<Float>(-0.0420569, 1.0420571, 0),
        SIMD3<Float>(-0.0196376, -0.0786361, 1.0982735),
    ])

    /// log2 of the Rec. 709 luminance.
    public var log2Luminance: Float
    /// log2 of red / blue: + = warmer light.
    public var log2RedOverBlue: Float

    public init(log2Luminance: Float, log2RedOverBlue: Float) {
        self.log2Luminance = log2Luminance
        self.log2RedOverBlue = log2RedOverBlue
    }

    /// log2(red / blue) of a black body is this / temperature plus a constant: Wien's law at 610 and 465 nm,
    /// 14388 um K * (1 / 0.465 um - 1 / 0.61 um) / ln 2. The constant cancels, because only differences are used.
    static let log2RedOverBlueKelvin: Float = 10_610

    /// Reading from a phone's light estimate: brightness in any linear unit and color temperature. nil when either is not
    /// a positive number.
    public init?(intensity: Float, colorTemperatureK: Float) {
        guard intensity.isFinite, intensity > 0, colorTemperatureK.isFinite, colorTemperatureK > 0 else { return nil }
        self.init(log2Luminance: log2(intensity), log2RedOverBlue: Self.log2RedOverBlueKelvin / colorTemperatureK)
    }

    /// Reading from the probe's mean color (linear Display P3, relative to the camera exposure) and its
    /// `cameraScaleReference` (absolute brightness of [1, 1, 1]). nil when too dark or not finite. Light outside the
    /// sRGB gamut (strong orange: blue below 0 after the conversion) keeps a tiny positive red / blue, so the ratio
    /// is very large and the temperature correction goes to its limit instead of the reading being lost.
    public init?(meanDisplayP3: SIMD3<Float>, cameraScaleReference: Float) {
        let rgb = Self.linearSRGBFromDisplayP3 * meanDisplayP3 * cameraScaleReference
        let luminance = simd_dot(rgb, ColorAdjustment.lumaWeights)
        guard luminance.isFinite, luminance > Self.minimumLuminance, rgb.x.isFinite, rgb.z.isFinite else { return nil }
        let red = max(rgb.x, Self.minimumLuminance)
        let blue = max(rgb.z, Self.minimumLuminance)
        self.init(log2Luminance: log2(luminance), log2RedOverBlue: log2(red / blue))
    }
}

// MARK: - Correction

/// What the room light adds to the manual color adjustment: exposure in stops and white balance (same units as
/// `RenderSettings.exposureEV` and `ColorAdjustment.temperature`).
public struct AutoLightCorrection: Equatable, Sendable {
    public static let zero = AutoLightCorrection(exposureEV: 0, temperature: 0)

    public var exposureEV: Float
    public var temperature: Float

    public init(exposureEV: Float, temperature: Float) {
        self.exposureEV = exposureEV
        self.temperature = temperature
    }

    /// Returns the color adjustment for manual values plus this correction: exposure 2^(manual EV + auto EV),
    /// temperature manual + auto clamped to [-1, 1], saturation manual.
    public func applied(toExposureEV exposureEV: Float, temperature: Float, saturation: Float) -> ColorAdjustment {
        ColorAdjustment(exposure: exp2(exposureEV + self.exposureEV),
                        temperature: simd_clamp(temperature + self.temperature, -1, 1),
                        saturation: saturation)
    }
}

// MARK: - Estimator

/// Smooths readings over time and compares them with a reference room. The first reading after `reset()` becomes the
/// reference, so the correction starts at zero and follows changes of the room light from there ('Use this room as
/// reference' sets it again). Exposure follows luminance one to one (twice the light = +1 EV); white balance follows
/// the red / blue ratio, which is what `ColorAdjustment.temperature` changes.
public struct AmbientLightEstimator: Sendable {
    /// Time constant of the exponential smoothing (s): a step in the room light is 63% followed after this long.
    public static let smoothingTimeConstantS: Double = 1
    public static let exposureEVRange: ClosedRange<Float> = -2...1
    public static let temperatureRange: ClosedRange<Float> = -1...1

    /// Stays the reference after `reset()`. Nil: the first reading becomes the reference.
    private let fixedReference: AmbientLightReading?
    private let exposureEVRange: ClosedRange<Float>
    public private(set) var reference: AmbientLightReading?
    public private(set) var smoothed: AmbientLightReading?
    private var lastTime: TimeInterval?

    public init() { self.init(fixedReference: nil, exposureEVRange: Self.exposureEVRange) }

    public init(fixedReference: AmbientLightReading?, exposureEVRange: ClosedRange<Float>) {
        self.fixedReference = fixedReference
        self.exposureEVRange = exposureEVRange
        reference = fixedReference
    }

    /// The correction to add to the manual values; zero until there is a reading.
    public var correction: AutoLightCorrection {
        guard let reference, let smoothed else { return .zero }
        let exposureEV = smoothed.log2Luminance - reference.log2Luminance
        // temperature t gives red / blue gains 2^(+-stops t), i.e. a ratio of 2^(2 stops t).
        let temperature = (smoothed.log2RedOverBlue - reference.log2RedOverBlue) / (2 * ColorAdjustment.temperatureStops)
        return AutoLightCorrection(exposureEV: simd_clamp(exposureEV, exposureEVRange.lowerBound,
                                                          exposureEVRange.upperBound),
                                   temperature: simd_clamp(temperature, Self.temperatureRange.lowerBound,
                                                           Self.temperatureRange.upperBound))
    }

    /// Adds a reading taken at `time` (s). A time that goes backwards restarts the smoothing at this reading.
    public mutating func add(_ reading: AmbientLightReading, time: TimeInterval) {
        if let previous = smoothed, let lastTime, time >= lastTime {
            let weight = Float(1 - exp(-(time - lastTime) / Self.smoothingTimeConstantS))
            smoothed = AmbientLightReading(
                log2Luminance: previous.log2Luminance + weight * (reading.log2Luminance - previous.log2Luminance),
                log2RedOverBlue: previous.log2RedOverBlue + weight * (reading.log2RedOverBlue - previous.log2RedOverBlue))
        } else {
            smoothed = reading
        }
        lastTime = time
        if reference == nil { reference = smoothed }
    }

    /// Makes the current (smoothed) room the reference: the correction becomes zero.
    public mutating func useCurrentAsReference() {
        reference = smoothed
    }

    /// Forgets all readings; the next one becomes the reference unless there is a fixed one.
    public mutating func reset() {
        reference = fixedReference
        smoothed = nil
        lastTime = nil
    }
}

// MARK: - GPU reduction

/// Solid-angle weighted mean color of a cube texture (all six faces, at the mip level closest to
/// `targetFaceSize`), computed with one threadgroup (`averageEnvironmentCube` in SplatShaders.metal).
public final class EnvironmentCubeAverager {
    /// Face size the reduction reads (coarser mips average the same light with fewer texels).
    public static let targetFaceSize = 16
    /// Threads in the one threadgroup; same as kEnvironmentAverageThreads in SplatShaders.metal.
    static let threadCount = 256

    public enum AveragerError: Error {
        case threadgroupTooLarge
    }

    private let pipeline: MTLComputePipelineState

    public init(splatRenderer: SplatRenderer) throws {
        guard let function = splatRenderer.library.makeFunction(name: "averageEnvironmentCube") else {
            throw SplatRenderer.RendererError.shaderSourceMissing
        }
        pipeline = try splatRenderer.device.makeComputePipelineState(function: function)
        guard pipeline.maxTotalThreadsPerThreadgroup >= Self.threadCount else { throw AveragerError.threadgroupTooLarge }
    }

    /// Mip level whose face is the smallest one at least `targetFaceSize` wide (0 if the base is already smaller).
    public static func mipLevel(baseFaceSize: Int, mipmapLevelCount: Int) -> Int {
        var level = 0
        var size = baseFaceSize
        while level + 1 < mipmapLevelCount, size / 2 >= targetFaceSize {
            size /= 2
            level += 1
        }
        return level
    }

    /// Encodes the reduction of `cube` into `commandBuffer` and returns the buffer that holds the result once the
    /// command buffer has completed (read it with `mean(from:)`). nil when `cube` is not a cube texture.
    /// The texture must stay alive until then (ARKit ties it to its anchor: keep the anchor).
    public func encodeMean(of cube: MTLTexture, commandBuffer: MTLCommandBuffer) -> MTLBuffer? {
        guard cube.textureType == .typeCube,
              let output = pipeline.device.makeBuffer(length: MemoryLayout<SIMD4<Float>>.stride, options: .storageModeShared),
              let encoder = commandBuffer.makeComputeCommandEncoder() else { return nil }
        var level = UInt32(Self.mipLevel(baseFaceSize: cube.width, mipmapLevelCount: cube.mipmapLevelCount))
        encoder.label = "environment cube mean"
        encoder.setComputePipelineState(pipeline)
        encoder.setTexture(cube, index: 0)
        encoder.setBuffer(output, offset: 0, index: 0)
        encoder.setBytes(&level, length: MemoryLayout<UInt32>.stride, index: 1)
        encoder.dispatchThreadgroups(MTLSize(width: 1, height: 1, depth: 1),
                                     threadsPerThreadgroup: MTLSize(width: Self.threadCount, height: 1, depth: 1))
        encoder.endEncoding()
        return output
    }

    /// The mean color in a buffer from `encodeMean`; nil when nothing was summed or the sum is not finite.
    public static func mean(from buffer: MTLBuffer) -> SIMD3<Float>? {
        let sum = buffer.contents().load(as: SIMD4<Float>.self)
        guard sum.w > 0, sum.x.isFinite, sum.y.isFinite, sum.z.isFinite, sum.w.isFinite else { return nil }
        return SIMD3(sum.x, sum.y, sum.z) / sum.w
    }
}
