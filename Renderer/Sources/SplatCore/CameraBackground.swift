import Foundation
import Metal
import simd

/// Draws a phone's camera image behind the splats and writes the measured depth of the real world into the depth buffer, so
/// that real objects hide what is drawn afterwards (issue #87). First draw of the pass; one view. It takes plain textures,
/// so it can be tested on the Mac without ARKit.
public final class CameraBackground {
    /// The camera data of one frame.
    public struct Input {
        /// Full-range BT.601 image: Y' (r8Unorm) and CbCr (rg8Unorm).
        public var luma: MTLTexture
        public var chroma: MTLTexture
        /// Meters from the plane of the camera (r32Float), same field of view as the image. Nil: nothing real hides the splats.
        public var distances: MTLTexture?
        /// View position (x, y, 1) -> image position. Both run from 0 to 1 with y down.
        public var viewToImage: simd_float3x2

        public init(luma: MTLTexture, chroma: MTLTexture, distances: MTLTexture?, viewToImage: simd_float3x2) {
            self.luma = luma
            self.chroma = chroma
            self.distances = distances
            self.viewToImage = viewToImage
        }
    }

    /// Mirror of CameraUniforms in CameraShaders.metal.
    private struct Uniforms {
        var viewToImage: simd_float3x2
        var nearM: Float
        var occlusionBiasM: Float
        var isImageHidden: UInt32
        var padding: UInt32 = 0
    }

    /// Meters the real world is pushed away from the camera. Without it, measurement noise of the floor cuts off feet.
    public var occlusionBiasM: Float = 0.05
    /// Black instead of the camera image. The depth is still written.
    public var isImageHidden = false

    private let pipeline: MTLRenderPipelineState
    private let depthState: MTLDepthStencilState
    /// One pixel without a measurement, for frames without distances.
    private let emptyDistances: MTLTexture

    /// - Parameter configuration: the one of the `SplatRenderer` that draws into the same pass.
    public init(device: MTLDevice, configuration: SplatRenderer.Configuration) throws {
        guard let url = Bundle.module.url(forResource: "CameraShaders", withExtension: "metal"),
              let source = try? String(contentsOf: url, encoding: .utf8) else {
            throw SplatRenderer.RendererError.shaderSourceMissing
        }
        let library = try device.makeLibrary(source: source, options: MTLCompileOptions())
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.label = "camera background"
        descriptor.vertexFunction = library.makeFunction(name: "cameraVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "cameraFragment")
        descriptor.rasterSampleCount = configuration.sampleCount
        descriptor.colorAttachments[0].pixelFormat = configuration.colorFormat
        descriptor.depthAttachmentPixelFormat = configuration.depthFormat
        pipeline = try device.makeRenderPipelineState(descriptor: descriptor)

        let write = MTLDepthStencilDescriptor()
        write.depthCompareFunction = .always
        write.isDepthWriteEnabled = true
        let empty = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r32Float, width: 1, height: 1, mipmapped: false)
        empty.storageMode = .shared
        guard let depthState = device.makeDepthStencilState(descriptor: write),
              let emptyDistances = device.makeTexture(descriptor: empty) else {
            throw SplatRenderer.RendererError.allocationFailed
        }
        self.depthState = depthState
        self.emptyDistances = emptyDistances
        var noMeasurement: Float = 0
        emptyDistances.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &noMeasurement,
                               bytesPerRow: MemoryLayout<Float>.stride)
    }

    /// - Parameter near: near plane of the reverse-Z projection the splats are drawn with.
    public func encode(_ input: Input, encoder: MTLRenderCommandEncoder, near: Float) {
        var uniforms = Uniforms(viewToImage: input.viewToImage, nearM: near, occlusionBiasM: occlusionBiasM,
                                isImageHidden: isImageHidden ? 1 : 0)
        encoder.pushDebugGroup("Camera background")
        encoder.setCullMode(.none)
        encoder.setRenderPipelineState(pipeline)
        encoder.setDepthStencilState(depthState)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setFragmentTexture(input.luma, index: 0)
        encoder.setFragmentTexture(input.chroma, index: 1)
        encoder.setFragmentTexture(input.distances ?? emptyDistances, index: 2)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.popDebugGroup()
    }
}
