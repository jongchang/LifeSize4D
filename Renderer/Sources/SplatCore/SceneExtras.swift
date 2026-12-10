import Foundation
import Metal
import simd

/// Real-world geometry drawn depth-only so it hides virtual content behind it (room mesh on device,
/// a test box in the harness). Vertex positions are float3 at `vertexOffset` with `vertexStride`.
public struct OccluderMesh {
    public var vertexBuffer: MTLBuffer
    public var vertexOffset: Int
    public var vertexStride: Int
    public var indexBuffer: MTLBuffer
    public var indexOffset: Int
    public var indexCount: Int
    public var indexType: MTLIndexType
    /// Mesh space -> world.
    public var transform: simd_float4x4

    public init(vertexBuffer: MTLBuffer, vertexOffset: Int = 0, vertexStride: Int = 12,
                indexBuffer: MTLBuffer, indexOffset: Int = 0, indexCount: Int, indexType: MTLIndexType,
                transform: simd_float4x4 = matrix_identity_float4x4) {
        self.vertexBuffer = vertexBuffer
        self.vertexOffset = vertexOffset
        self.vertexStride = vertexStride
        self.indexBuffer = indexBuffer
        self.indexOffset = indexOffset
        self.indexCount = indexCount
        self.indexType = indexType
        self.transform = transform
    }
}

/// A quad lying on the floor: soft contact shadow or debug grid.
public struct FloorDecal {
    public enum Mode: Float { case shadow = 0, grid = 1 }
    public var center: SIMD3<Float>
    public var halfExtent: SIMD2<Float>
    public var mode: Mode
    /// rgb + strength (alpha at the center).
    public var color: SIMD4<Float>
    public var gridSpacing: Float

    public init(center: SIMD3<Float>, halfExtent: SIMD2<Float>, mode: Mode, color: SIMD4<Float>, gridSpacing: Float = 0.25) {
        self.center = center
        self.halfExtent = halfExtent
        self.mode = mode
        self.color = color
        self.gridSpacing = gridSpacing
    }

    public static func contactShadow(center: SIMD3<Float>, radius: Float, strength: Float = 0.45) -> FloorDecal {
        FloorDecal(center: center, halfExtent: SIMD2(radius, radius), mode: .shadow, color: SIMD4(0, 0, 0, strength))
    }

    public static func debugGrid(center: SIMD3<Float>, radius: Float = 2.0) -> FloorDecal {
        FloorDecal(center: center, halfExtent: SIMD2(radius, radius), mode: .grid, color: SIMD4(0.4, 0.9, 1.0, 0.6))
    }
}

private struct OccluderUniforms {
    var model: simd_float4x4
    var params: SIMD4<Float>
    var debugColor: SIMD4<Float>
}

private struct DecalUniforms {
    var center: SIMD4<Float>
    var params: SIMD4<Float>
    var color: SIMD4<Float>
}

/// Draws occluders and floor decals into the same render pass as the splats.
/// Order inside the pass (DESIGN.md section 5): occluders (depth only) -> translucent splat layer, if any (issue #9) ->
/// occluder wireframe (debug) -> decals -> splat color -> splat depth -> edge depth (issue #50). In a pass with edge depth
/// (`SplatRenderer.configureEdgeDepth`) the pipelines declare its stencil attachment and the occluders mark the stencil.
public final class SceneExtrasRenderer {
    private struct OccluderPipelineKey: Hashable {
        let stride: Int
        let hasStencil: Bool
    }

    /// Decal pipelines for one kind of pass (plain, or with the edge-depth stencil, issue #50).
    private struct DecalPipelines {
        let over: MTLRenderPipelineState
        /// Same decals blended "under" what the target already holds (the translucent layer).
        let under: MTLRenderPipelineState
    }

    private let splatRenderer: SplatRenderer
    private let device: MTLDevice
    private var occluderPipelines: [OccluderPipelineKey: (depthOnly: MTLRenderPipelineState, debug: MTLRenderPipelineState)] = [:]
    private let plainDecalPipelines: DecalPipelines
    /// Built the first time a pass with edge depth draws decals.
    private var edgeDepthDecalPipelines: DecalPipelines?
    /// Splat shadow decal (issue #88 T5), plain pass and pass with edge depth, built on first use.
    private var splatShadowPipelines: [Bool: MTLRenderPipelineState] = [:]
    private let occluderDepthState: MTLDepthStencilState
    private let testOnlyDepthState: MTLDepthStencilState

    /// Meters the occluders are pushed away from the eye. The reconstructed room mesh is noisy by
    /// a centimeter or two; without the bias the floor mesh cuts off feet and the contact shadow.
    public var occluderBiasM: Float = 0.03
    /// Draw the occluder mesh as tinted wireframe (to check that the room mesh lines up with the room).
    public var showOccluderWireframe = false

    public init(splatRenderer: SplatRenderer) throws {
        self.splatRenderer = splatRenderer
        self.device = splatRenderer.device
        plainDecalPipelines = try SceneExtrasRenderer.makeDecalPipelines(splatRenderer: splatRenderer, stencilFormat: .invalid)

        let write = MTLDepthStencilDescriptor()
        write.depthCompareFunction = .greater   // reverse-Z
        write.isDepthWriteEnabled = true
        occluderDepthState = device.makeDepthStencilState(descriptor: write)!
        let test = MTLDepthStencilDescriptor()
        test.depthCompareFunction = .greaterEqual
        test.isDepthWriteEnabled = false
        testOnlyDepthState = device.makeDepthStencilState(descriptor: test)!
    }

    private static func makeDecalPipelines(splatRenderer: SplatRenderer, stencilFormat: MTLPixelFormat,
                                           fragment: String = "decalFragment") throws -> DecalPipelines {
        let config = splatRenderer.configuration
        let library = splatRenderer.library
        let d = MTLRenderPipelineDescriptor()
        d.label = "floor decal"
        d.vertexFunction = library.makeFunction(name: "decalVertex")
        d.fragmentFunction = library.makeFunction(name: fragment)
        d.rasterSampleCount = config.sampleCount
        d.depthAttachmentPixelFormat = config.depthFormat
        d.stencilAttachmentPixelFormat = stencilFormat
        d.maxVertexAmplificationCount = config.viewCount
        d.inputPrimitiveTopology = .triangle
        let c = d.colorAttachments[0]!
        c.pixelFormat = config.colorFormat
        c.isBlendingEnabled = true
        c.sourceRGBBlendFactor = .one
        c.sourceAlphaBlendFactor = .one
        c.destinationRGBBlendFactor = .oneMinusSourceAlpha
        c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        let over = try splatRenderer.device.makeRenderPipelineState(descriptor: d)
        // Premultiplied "under": dst + (1 - dstA) * src, so what is already in the target stays in front.
        d.label = "floor decal under"
        c.sourceRGBBlendFactor = .oneMinusDestinationAlpha
        c.sourceAlphaBlendFactor = .oneMinusDestinationAlpha
        c.destinationRGBBlendFactor = .one
        c.destinationAlphaBlendFactor = .one
        return DecalPipelines(over: over, under: try splatRenderer.device.makeRenderPipelineState(descriptor: d))
    }

    private func occluderPipeline(stride: Int, hasStencil: Bool) throws -> (depthOnly: MTLRenderPipelineState, debug: MTLRenderPipelineState) {
        let key = OccluderPipelineKey(stride: stride, hasStencil: hasStencil)
        if let p = occluderPipelines[key] { return p }
        let config = splatRenderer.configuration
        let library = splatRenderer.library
        let vertexDescriptor = MTLVertexDescriptor()
        vertexDescriptor.attributes[0].format = .float3
        vertexDescriptor.attributes[0].offset = 0
        vertexDescriptor.attributes[0].bufferIndex = 4
        vertexDescriptor.layouts[4].stride = stride
        vertexDescriptor.layouts[4].stepFunction = .perVertex

        func make(debug: Bool) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.label = debug ? "occluder debug" : "occluder depth"
            d.vertexFunction = library.makeFunction(name: "occluderVertex")
            d.fragmentFunction = library.makeFunction(name: "occluderFragment")
            d.vertexDescriptor = vertexDescriptor
            d.rasterSampleCount = config.sampleCount
            d.depthAttachmentPixelFormat = config.depthFormat
            d.stencilAttachmentPixelFormat = hasStencil ? SplatRenderer.edgeDepthStencilFormat : .invalid
            d.maxVertexAmplificationCount = config.viewCount
            d.inputPrimitiveTopology = .triangle
            let c = d.colorAttachments[0]!
            c.pixelFormat = config.colorFormat
            if debug {
                c.isBlendingEnabled = true
                c.sourceRGBBlendFactor = .one
                c.sourceAlphaBlendFactor = .one
                c.destinationRGBBlendFactor = .oneMinusSourceAlpha
                c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            } else {
                c.writeMask = []
            }
            return try device.makeRenderPipelineState(descriptor: d)
        }
        let p = (depthOnly: try make(debug: false), debug: try make(debug: true))
        occluderPipelines[key] = p
        return p
    }

    /// Step 1: depth-only occluders. Call before the translucent layer, decals and splats.
    public func encodeOccluders(_ meshes: [OccluderMesh], encoder: MTLRenderCommandEncoder, frame: SplatRenderer.Frame) {
        encodeOccluderMeshes(meshes, isWireframe: false, encoder: encoder, frame: frame)
    }

    /// Step 2 (debug): the occluders as a tinted wireframe when `showOccluderWireframe` is on. It writes color, so call
    /// it after `SplatRenderer.encodeTranslucentLayer`, which would otherwise scale it.
    public func encodeOccluderWireframe(_ meshes: [OccluderMesh], encoder: MTLRenderCommandEncoder, frame: SplatRenderer.Frame) {
        guard showOccluderWireframe else { return }
        encodeOccluderMeshes(meshes, isWireframe: true, encoder: encoder, frame: frame)
    }

    private func encodeOccluderMeshes(_ meshes: [OccluderMesh], isWireframe: Bool, encoder: MTLRenderCommandEncoder,
                                      frame: SplatRenderer.Frame) {
        guard !meshes.isEmpty else { return }
        encoder.pushDebugGroup(isWireframe ? "Occluder wireframe" : "Occluders")
        encoder.setCullMode(.none)
        encoder.setVertexBuffer(splatRenderer.frameUniformBuffer(for: frame), offset: 0, index: 0)
        if isWireframe {
            encoder.setDepthStencilState(testOnlyDepthState)
        } else if frame.isEdgeDepthActive, let markState = splatRenderer.edgeDepthDepthWriteMarkState {
            // Edge depth (issue #50): pixels the room mesh writes depth to are never filled.
            encoder.setDepthStencilState(markState)
            SplatRenderer.setDepthWrittenStencilReference(encoder: encoder)
        } else {
            encoder.setDepthStencilState(occluderDepthState)
        }
        encoder.setTriangleFillMode(isWireframe ? .lines : .fill)
        for mesh in meshes where mesh.indexCount > 0 {
            guard let pipelines = try? occluderPipeline(stride: mesh.vertexStride, hasStencil: frame.isEdgeDepthActive) else {
                continue
            }
            encoder.setRenderPipelineState(isWireframe ? pipelines.debug : pipelines.depthOnly)
            // The debug wireframe is drawn without bias so it shows where the mesh really is.
            var u = OccluderUniforms(model: mesh.transform, params: SIMD4(isWireframe ? -0.002 : occluderBiasM, 0, 0, 0),
                                     debugColor: isWireframe ? SIMD4(0.0, 0.25, 0.1, 0.25) : SIMD4(0, 0, 0, 0))
            encoder.setVertexBytes(&u, length: MemoryLayout<OccluderUniforms>.stride, index: 1)
            encoder.setFragmentBytes(&u, length: MemoryLayout<OccluderUniforms>.stride, index: 1)
            encoder.setVertexBuffer(mesh.vertexBuffer, offset: mesh.vertexOffset, index: 4)
            encoder.drawIndexedPrimitives(type: .triangle, indexCount: mesh.indexCount, indexType: mesh.indexType,
                                          indexBuffer: mesh.indexBuffer, indexBufferOffset: mesh.indexOffset)
        }
        encoder.setTriangleFillMode(.fill)
        encoder.popDebugGroup()
    }

    /// Step 3: contact shadows and debug grid, later ones over earlier ones. Depth-tested against the occluders, no
    /// depth write.
    /// - Parameter shouldDrawUnderExistingColor: blend them under what the target already holds — the translucent layer, after
    ///   `SplatRenderer.encodeTranslucentLayer` (issue #9). Floor seen through a ghost standing on it lies behind
    ///   the ghost, so the ghost stays in front of the grid and the shadow. Same stacking among the decals.
    public func encodeDecals(_ decals: [FloorDecal], encoder: MTLRenderCommandEncoder, frame: SplatRenderer.Frame,
                             shouldDrawUnderExistingColor: Bool = false) {
        guard !decals.isEmpty else { return }
        encoder.pushDebugGroup("Floor decals")
        encoder.setCullMode(.none)
        guard let pipelines = decalPipelines(for: frame) else { encoder.popDebugGroup(); return }
        encoder.setRenderPipelineState(shouldDrawUnderExistingColor ? pipelines.under : pipelines.over)
        encoder.setDepthStencilState(testOnlyDepthState)
        encoder.setVertexBuffer(splatRenderer.frameUniformBuffer(for: frame), offset: 0, index: 0)
        // "Under" puts each new decal behind the previous ones, so draw them in reverse to keep the same stacking.
        for decal in shouldDrawUnderExistingColor ? decals.reversed() : decals {
            var u = DecalUniforms(center: SIMD4(decal.center, 1),
                                  params: SIMD4(decal.halfExtent.x, decal.halfExtent.y, decal.mode.rawValue, decal.gridSpacing),
                                  color: decal.color)
            encoder.setVertexBytes(&u, length: MemoryLayout<DecalUniforms>.stride, index: 1)
            encoder.setFragmentBytes(&u, length: MemoryLayout<DecalUniforms>.stride, index: 1)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
        encoder.popDebugGroup()
    }

    /// Issue #88 T5: the floor shadow of `map` (filled by `SplatShadowMap.encode` for this frame) as a decal over the
    /// map's square around `center` (the map's own center, at floor height), darkening by `map.strength` where no light
    /// gets through. Drawn like `encodeDecals`.
    public func encodeSplatShadow(_ map: SplatShadowMap, center: SIMD3<Float>, encoder: MTLRenderCommandEncoder,
                                  frame: SplatRenderer.Frame) {
        let isEdgeDepth = frame.isEdgeDepthActive
        if splatShadowPipelines[isEdgeDepth] == nil {
            splatShadowPipelines[isEdgeDepth] = try? SceneExtrasRenderer.makeDecalPipelines(
                splatRenderer: splatRenderer, stencilFormat: isEdgeDepth ? SplatRenderer.edgeDepthStencilFormat : .invalid,
                fragment: "splatShadowDecalFragment").over
        }
        guard let pipeline = splatShadowPipelines[isEdgeDepth] else { return }
        encoder.pushDebugGroup("Splat shadow")
        encoder.setCullMode(.none)
        encoder.setRenderPipelineState(pipeline)
        encoder.setDepthStencilState(testOnlyDepthState)
        encoder.setVertexBuffer(splatRenderer.frameUniformBuffer(for: frame), offset: 0, index: 0)
        var u = DecalUniforms(center: SIMD4(center, 1), params: SIMD4(map.halfExtentM, map.halfExtentM, map.penumbraSlope, 0),
                              color: SIMD4(0, 0, 0, map.strength))
        encoder.setVertexBytes(&u, length: MemoryLayout<DecalUniforms>.stride, index: 1)
        encoder.setFragmentBytes(&u, length: MemoryLayout<DecalUniforms>.stride, index: 1)
        encoder.setFragmentTexture(map.transmittance, index: 0)
        encoder.setFragmentTexture(map.heightSums, index: 1)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        encoder.popDebugGroup()
    }

    /// The decal pipelines for the pass `frame` is drawn into (nil only if the edge-depth set fails to build, which the
    /// splat renderer's own edge-depth pipelines would have hit first).
    private func decalPipelines(for frame: SplatRenderer.Frame) -> DecalPipelines? {
        guard frame.isEdgeDepthActive else { return plainDecalPipelines }
        if edgeDepthDecalPipelines == nil {
            edgeDepthDecalPipelines = try? SceneExtrasRenderer.makeDecalPipelines(
                splatRenderer: splatRenderer, stencilFormat: SplatRenderer.edgeDepthStencilFormat)
        }
        return edgeDepthDecalPipelines
    }

    /// An axis-aligned box as an occluder (harness test and simulator stand-in for furniture).
    public static func makeBox(device: MTLDevice, min a: SIMD3<Float>, max b: SIMD3<Float>) -> OccluderMesh? {
        let corners: [SIMD3<Float>] = [
            SIMD3(a.x, a.y, a.z), SIMD3(b.x, a.y, a.z), SIMD3(b.x, b.y, a.z), SIMD3(a.x, b.y, a.z),
            SIMD3(a.x, a.y, b.z), SIMD3(b.x, a.y, b.z), SIMD3(b.x, b.y, b.z), SIMD3(a.x, b.y, b.z),
        ]
        var vertices: [Float] = []
        for c in corners { vertices += [c.x, c.y, c.z] }
        let indices: [UInt16] = [0, 1, 2, 0, 2, 3, 4, 6, 5, 4, 7, 6, 0, 4, 5, 0, 5, 1,
                                 3, 2, 6, 3, 6, 7, 0, 3, 7, 0, 7, 4, 1, 5, 6, 1, 6, 2]
        guard let vb = device.makeBuffer(bytes: vertices, length: vertices.count * 4, options: .storageModeShared),
              let ib = device.makeBuffer(bytes: indices, length: indices.count * 2, options: .storageModeShared) else {
            return nil
        }
        return OccluderMesh(vertexBuffer: vb, vertexStride: 12, indexBuffer: ib, indexCount: indices.count, indexType: .uint16)
    }
}
