import Foundation
import Metal
import simd

/// Evaluates an asset at time t on the GPU and writes position, scale, rotation and opacity as separate arrays, the
/// layout RealityKit's Gaussian splat API reads (issue #85). The 4D math is the shared functions in SplatShaders.metal
/// (`splatCenter`, `splatRotation`, ...) that our own renderer uses.
public final class SplatAttributeExporter {
    /// Byte strides of the exported arrays (tightly packed float3, float3, float4, float, float3).
    public enum Stride {
        public static let position = 12
        public static let scale = 12
        public static let rotation = 16
        public static let opacity = 4
        public static let color = 12
    }

    /// Where the kernel writes. Every buffer holds `count` elements of the matching `Stride`.
    public struct Outputs {
        public var position: MTLBuffer
        public var scale: MTLBuffer
        /// Unit quaternions (w, x, y, z).
        public var rotation: MTLBuffer
        public var opacity: MTLBuffer

        /// The four output buffers, each with room for `count` elements.
        public init(position: MTLBuffer, scale: MTLBuffer, rotation: MTLBuffer, opacity: MTLBuffer) {
            self.position = position
            self.scale = scale
            self.rotation = rotation
            self.opacity = opacity
        }
    }

    /// Mirror of AttributeExportUniforms in SplatShaders.metal.
    struct Uniforms {
        var time: Float
        var count: UInt32
        var flags: UInt32
        var padding: UInt32 = 0
    }

    /// Zeroth-order spherical harmonics basis, 1 / (2 sqrt(pi)): color = 0.5 + basis * coefficient.
    public static let zerothOrderBasis: Float = 0.28209479177387814

    /// Number of splats in the asset; every output buffer needs this many elements.
    public let count: Int
    private let pipeline: MTLComputePipelineState
    private let rawBuffer: MTLBuffer

    /// Compiles `exportSplatAttributes` from SplatShaders.metal and copies the asset's raw splats to the GPU.
    /// Throws `SplatRenderer.RendererError.shaderSourceMissing` without the shader source, `allocationFailed` for an empty
    /// asset, a missing kernel or a failed buffer, and the Metal error when the shader does not compile.
    public init(device: MTLDevice, asset: SplatvAsset) throws {
        guard let url = Bundle.module.url(forResource: "SplatShaders", withExtension: "metal"),
              let source = try? String(contentsOf: url, encoding: .utf8) else {
            throw SplatRenderer.RendererError.shaderSourceMissing
        }
        let library = try device.makeLibrary(source: source, options: MTLCompileOptions())
        guard asset.count > 0, let function = library.makeFunction(name: "exportSplatAttributes"),
              let buffer = asset.raw.withUnsafeBytes({ bytes in
                  bytes.baseAddress.flatMap { device.makeBuffer(bytes: $0, length: bytes.count, options: .storageModeShared) }
              }) else {
            throw SplatRenderer.RendererError.allocationFailed
        }
        count = asset.count
        pipeline = try device.makeComputePipelineState(function: function)
        rawBuffer = buffer
    }

    /// Encodes the evaluation at `time`. `isSolid` has the same meaning as `SplatObject.solidOpacity`.
    /// Returns false when no encoder could be made (nothing is written).
    @discardableResult
    public func encode(commandBuffer: MTLCommandBuffer, time: Float, isSolid: Bool, outputs: Outputs) -> Bool {
        guard let encoder = commandBuffer.makeComputeCommandEncoder() else { return false }
        encoder.label = "export splat attributes"
        encode(encoder: encoder, time: time, isSolid: isSolid, outputs: outputs)
        encoder.endEncoding()
        return true
    }

    /// Encodes the evaluation at `time` into an open `encoder` and leaves it open. For outputs that must be written once
    /// they exist, such as buffers from RealityKit's `LowLevelBuffer.replace(using:)`: make the encoder first.
    public func encode(encoder: MTLComputeCommandEncoder, time: Float, isSolid: Bool, outputs: Outputs) {
        var uniforms = Uniforms(time: time, count: UInt32(count), flags: isSolid ? 1 : 0)
        encoder.setComputePipelineState(pipeline)
        encoder.setBuffer(rawBuffer, offset: 0, index: 0)
        encoder.setBuffer(outputs.position, offset: 0, index: 1)
        encoder.setBuffer(outputs.scale, offset: 0, index: 2)
        encoder.setBuffer(outputs.rotation, offset: 0, index: 3)
        encoder.setBuffer(outputs.opacity, offset: 0, index: 4)
        encoder.setBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 5)
        encoder.dispatchThreads(MTLSize(width: count, height: 1, depth: 1),
                                threadsPerThreadgroup: MTLSize(width: pipeline.threadExecutionWidth, height: 1, depth: 1))
    }

    // MARK: - Color

    /// Zeroth-order coefficients (3 floats per splat) that make a degree-0 evaluation return the file color.
    /// `isLinear` converts the 8-bit sRGB color to linear first.
    public static func zerothOrderCoefficients(asset: SplatvAsset, isLinear: Bool) -> [Float] {
        var coefficients = [Float]()
        coefficients.reserveCapacity(asset.count * 3)
        for index in 0..<asset.count {
            let rgba = asset.raw[index * SplatvAsset.wordsPerSplat + 7]
            let srgb = SIMD3(Float(rgba & 0xff), Float((rgba >> 8) & 0xff), Float((rgba >> 16) & 0xff)) / 255
            let coefficient = zerothOrderCoefficient(color: isLinear ? linear(fromSRGB: srgb) : srgb)
            coefficients.append(coefficient.x)
            coefficients.append(coefficient.y)
            coefficients.append(coefficient.z)
        }
        return coefficients
    }

    /// Inverse of color = 0.5 + basis * coefficient.
    public static func zerothOrderCoefficient(color: SIMD3<Float>) -> SIMD3<Float> {
        (color - SIMD3(repeating: 0.5)) / zerothOrderBasis
    }

    /// sRGB transfer function, the same as srgbToLinear in SplatShaders.metal.
    public static func linear(fromSRGB color: SIMD3<Float>) -> SIMD3<Float> {
        func channel(_ value: Float) -> Float {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return SIMD3(channel(color.x), channel(color.y), channel(color.z))
    }
}
