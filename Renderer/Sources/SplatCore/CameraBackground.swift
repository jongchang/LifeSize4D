import Foundation
import Metal
import simd

/// Draws a phone's camera image behind the splats and writes the measured depth of the real world into the depth buffer, so
/// that real objects hide what is drawn afterwards (issue #87). First draw of the pass; one view. It takes plain textures,
/// so it can be tested on the Mac without ARKit.
public final class CameraBackground {
    /// People found in the camera image.
    public struct People {
        /// How much of a pixel a person covers (0 to 1).
        public var matte: MTLTexture
        /// Meters from the plane of the camera, 0 where there is no person.
        public var distances: MTLTexture

        public init(matte: MTLTexture, distances: MTLTexture) {
            self.matte = matte
            self.distances = distances
        }
    }

    /// The camera data of one frame.
    public struct Input {
        /// Full-range BT.601 image: Y' (r8Unorm) and CbCr (rg8Unorm).
        public var luma: MTLTexture
        public var chroma: MTLTexture
        /// Meters from the plane of the camera (r32Float), same field of view as the image. Nil: nothing real hides the splats.
        public var distances: MTLTexture?
        /// View position (x, y, 1) -> image position. Both run from 0 to 1 with y down.
        public var viewToImage: simd_float3x2
        /// Left out of `distances` and drawn by `encodePeople` instead.
        public var people: People?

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
        var farthestPersonM: Float = 0
    }

    /// Mirror of GrainUniforms in CameraShaders.metal.
    private struct GrainUniforms {
        var tileCount: SIMD2<Float>
        var offset: SIMD2<Float>
        var layer: Float
        var padding: Float = 0
    }

    /// Meters the real world is pushed away from the camera. Without it, measurement noise of the floor cuts off feet.
    public var occlusionBiasM: Float = 0.05
    /// Black instead of the camera image. The depth is still written.
    public var isImageHidden = false

    private let pipeline: MTLRenderPipelineState
    private let peoplePipeline: MTLRenderPipelineState
    private let grainPipeline: MTLRenderPipelineState
    private let noDepthState: MTLDepthStencilState
    private let depthState: MTLDepthStencilState
    private let peopleDepthState: MTLDepthStencilState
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
        descriptor.label = "grain on splats"
        descriptor.fragmentFunction = library.makeFunction(name: "grainFragment")
        grainPipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        descriptor.label = "people over splats"
        descriptor.fragmentFunction = library.makeFunction(name: "peopleFragment")
        let color = descriptor.colorAttachments[0]!
        color.isBlendingEnabled = true
        color.sourceRGBBlendFactor = .one
        color.sourceAlphaBlendFactor = .one
        color.destinationRGBBlendFactor = .oneMinusSourceAlpha
        color.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        peoplePipeline = try device.makeRenderPipelineState(descriptor: descriptor)

        let write = MTLDepthStencilDescriptor()
        write.depthCompareFunction = .always
        write.isDepthWriteEnabled = true
        let test = MTLDepthStencilDescriptor()
        test.depthCompareFunction = .greaterEqual       // reverse-Z: nearer than the splats
        test.isDepthWriteEnabled = false
        let empty = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r32Float, width: 1, height: 1, mipmapped: false)
        empty.storageMode = .shared
        guard let depthState = device.makeDepthStencilState(descriptor: write),
              let peopleDepthState = device.makeDepthStencilState(descriptor: test),
              let noDepthState = device.makeDepthStencilState(descriptor: MTLDepthStencilDescriptor()),
              let emptyDistances = device.makeTexture(descriptor: empty) else {
            throw SplatRenderer.RendererError.allocationFailed
        }
        self.depthState = depthState
        self.peopleDepthState = peopleDepthState
        self.noDepthState = noDepthState
        self.emptyDistances = emptyDistances
        var noMeasurement: Float = 0
        emptyDistances.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &noMeasurement,
                               bytesPerRow: MemoryLayout<Float>.stride)
    }

    /// - Parameter near: near plane of the reverse-Z projection the splats are drawn with.
    public func encode(_ input: Input, encoder: MTLRenderCommandEncoder, near: Float) {
        encoder.setFragmentTexture(input.distances ?? emptyDistances, index: 2)
        encoder.setFragmentTexture(input.people?.distances ?? emptyDistances, index: 3)
        encodeFullView(input, encoder: encoder, label: "Camera background", pipeline: pipeline, depthState: depthState,
                       uniforms: makeUniforms(input, near: near))
    }

    /// Covers the splats with the people in front of them. Call it after the splats wrote their depth. Faint splat edges
    /// have no depth, so people farther away than `farthestM` (a point behind the object) are skipped as a whole.
    public func encodePeople(_ input: Input, encoder: MTLRenderCommandEncoder, near: Float, farthestM: Float) {
        guard let people = input.people else { return }
        var uniforms = makeUniforms(input, near: near)
        uniforms.farthestPersonM = farthestM
        encoder.setFragmentTexture(people.matte, index: 2)
        encoder.setFragmentTexture(people.distances, index: 3)
        encodeFullView(input, encoder: encoder, label: "People", pipeline: peoplePipeline, depthState: peopleDepthState,
                       uniforms: uniforms)
    }

    /// Adds the camera's noise to the splats and the shadow. Call it after the splats and before the people.
    /// - Parameters:
    ///   - noise: 3D texture of signed noise; its layers go with the intensity.
    ///   - intensity: 0 (no noise: nothing is drawn) to 1.
    ///   - offset: a new random value per frame, so that the noise does not stand still.
    public func encodeGrain(_ input: Input, noise: MTLTexture, intensity: Float, offset: SIMD2<Float>, encoder: MTLRenderCommandEncoder) {
        guard intensity > 0 else { return }
        let imageSize = SIMD2(Float(input.luma.width), Float(input.luma.height))
        // The last layer of ARKit's texture is empty, so stop in the middle of the one before.
        let lastLayer = (Float(noise.depth) - 1.5) / Float(noise.depth)
        var grain = GrainUniforms(tileCount: imageSize / SIMD2(Float(noise.width), Float(noise.height)), offset: offset,
                                  layer: min(intensity, lastLayer))
        encoder.setFragmentBytes(&grain, length: MemoryLayout<GrainUniforms>.stride, index: 1)
        encodeFullView(input, encoder: encoder, label: "Grain", pipeline: grainPipeline, depthState: noDepthState,
                       uniforms: makeUniforms(input, near: 0), noise: noise)
    }

    private func makeUniforms(_ input: Input, near: Float) -> Uniforms {
        Uniforms(viewToImage: input.viewToImage, nearM: near, occlusionBiasM: occlusionBiasM, isImageHidden: isImageHidden ? 1 : 0)
    }

    private func encodeFullView(_ input: Input, encoder: MTLRenderCommandEncoder, label: String, pipeline: MTLRenderPipelineState,
                                depthState: MTLDepthStencilState, uniforms: Uniforms, noise: MTLTexture? = nil) {
        var uniforms = uniforms
        encoder.pushDebugGroup(label)
        encoder.setCullMode(.none)
        encoder.setRenderPipelineState(pipeline)
        encoder.setDepthStencilState(depthState)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setFragmentTexture(noise ?? input.luma, index: 0)
        encoder.setFragmentTexture(input.chroma, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.popDebugGroup()
    }
}
