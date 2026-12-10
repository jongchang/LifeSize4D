import Foundation
import Metal
import simd

/// T5 (issue #88): a floor shadow made from the object's own splat opacity seen from above (SplatShaders.metal,
/// 'Splat floor shadow'). `encode` fills `transmittance` and `heightSums` over a square of floor around the object;
/// `SceneExtrasRenderer.encodeSplatShadow` draws them as a floor decal, blurred by height. Off unless the app or harness
/// uses it.
public final class SplatShadowMap {
    /// Mirror of ShadowMapUniforms in SplatShaders.metal.
    struct Uniforms {
        var center: SIMD2<Float>
        var halfExtent: Float
        var floorY: Float
        var objectIndex: UInt32
        var splatCount: UInt32
        var padding: SIMD2<Float> = .zero
    }

    public static let defaultTextureSize = 256
    /// Meters from the middle of the map to an edge. 1 m covers a 1 m tall object's soft shadow.
    public static let defaultHalfExtentM: Float = 1
    /// Blur width per meter of height: a guess for light from the whole sky, to be tuned on the iPhone.
    public static let defaultPenumbraSlope: Float = 0.3
    /// How dark the floor gets where no light comes through (the contact shadow's is 0.45): to be tuned on the iPhone.
    public static let defaultStrength: Float = 0.6

    /// r16Float light transmittance, 1 = no shadow, with mipmaps. Row 0 is the -z edge of the map.
    public let transmittance: MTLTexture
    /// rg16Float sums of (B * height above the floor, B) per texel, with mipmaps.
    public let heightSums: MTLTexture
    public var halfExtentM = SplatShadowMap.defaultHalfExtentM
    public var penumbraSlope = SplatShadowMap.defaultPenumbraSlope
    public var strength = SplatShadowMap.defaultStrength

    private let splatRenderer: SplatRenderer
    private let pipeline: MTLRenderPipelineState

    public init(splatRenderer: SplatRenderer, textureSize: Int = SplatShadowMap.defaultTextureSize) throws {
        self.splatRenderer = splatRenderer
        let device = splatRenderer.device
        func makeTexture(_ format: MTLPixelFormat, label: String) throws -> MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: textureSize, height: textureSize,
                                                             mipmapped: true)
            d.usage = [.renderTarget, .shaderRead]
            d.storageMode = .private
            guard let texture = device.makeTexture(descriptor: d) else { throw SplatRenderer.RendererError.allocationFailed }
            texture.label = label
            return texture
        }
        transmittance = try makeTexture(.r16Float, label: "splat shadow transmittance")
        heightSums = try makeTexture(.rg16Float, label: "splat shadow height sums")

        let p = MTLRenderPipelineDescriptor()
        p.label = "splat shadow map"
        p.vertexFunction = splatRenderer.library.makeFunction(name: "splatShadowVertex")
        p.fragmentFunction = splatRenderer.library.makeFunction(name: "splatShadowFragment")
        p.inputPrimitiveTopology = .triangle
        let product = p.colorAttachments[0]!
        product.pixelFormat = .r16Float
        product.isBlendingEnabled = true
        product.sourceRGBBlendFactor = .zero
        product.sourceAlphaBlendFactor = .zero
        product.destinationRGBBlendFactor = .oneMinusSourceColor
        product.destinationAlphaBlendFactor = .oneMinusSourceColor
        let sum = p.colorAttachments[1]!
        sum.pixelFormat = .rg16Float
        sum.isBlendingEnabled = true
        sum.sourceRGBBlendFactor = .one
        sum.sourceAlphaBlendFactor = .one
        sum.destinationRGBBlendFactor = .one
        sum.destinationAlphaBlendFactor = .one
        pipeline = try device.makeRenderPipelineState(descriptor: p)
    }

    /// Encodes a render pass that fills both maps (and their mipmaps) from the splats of object `objectIndex` in `frame` (after
    /// `SplatRenderer.prepareFrame` on the same command buffer). `center` is the world (x, z) of the middle of the map.
    /// Returns false when there is nothing to draw (the texture is then left as it was).
    @discardableResult
    public func encode(commandBuffer: MTLCommandBuffer, frame: SplatRenderer.Frame, objectIndex: Int = 0,
                       center: SIMD2<Float>, floorY: Float) -> Bool {
        guard let inputs = splatRenderer.shadowInputs(for: frame) else { return false }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = transmittance
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 1, green: 1, blue: 1, alpha: 1)
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[1].texture = heightSums
        pass.colorAttachments[1].loadAction = .clear
        pass.colorAttachments[1].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[1].storeAction = .store
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return false }
        encoder.label = "splat shadow map"
        var uniforms = Uniforms(center: center, halfExtent: halfExtentM, floorY: floorY, objectIndex: UInt32(objectIndex),
                                splatCount: UInt32(inputs.splatCount))
        encoder.setRenderPipelineState(pipeline)
        encoder.setCullMode(.none)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setVertexBuffer(inputs.objects, offset: 0, index: 1)
        encoder.setVertexBuffer(inputs.evalSplats, offset: 0, index: 2)
        encoder.drawIndexedPrimitives(type: .triangle, indexCount: inputs.splatCount * 6, indexType: .uint32,
                                      indexBuffer: inputs.quadIndices, indexBufferOffset: 0)
        encoder.endEncoding()
        guard let blit = commandBuffer.makeBlitCommandEncoder() else { return false }
        blit.label = "splat shadow mipmaps"
        blit.generateMipmaps(for: transmittance)
        blit.generateMipmaps(for: heightSums)
        blit.endEncoding()
        return true
    }
}
