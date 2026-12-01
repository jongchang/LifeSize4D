import Foundation
import Metal
import simd

/// One placed, playing 4D object.
public struct SplatObject {
    public var asset: SplatvAsset
    /// File (object) space -> world. Must be rotation * uniform scale (+ translation).
    public var model: simd_float4x4
    /// t in [0, 1].
    public var time: Float
    /// Ignore the temporal opacity exp(-((t - c) / s)^2) (DESIGN.md section 8). Use when
    /// `asset.hasUniformTrbf`: otherwise the whole object fades to 37% at both ends of the clip.
    public var solidOpacity: Bool
    /// Exposure, white balance and saturation of this object's color (alpha and depth unchanged).
    public var colorAdjustment: ColorAdjustment
    /// Opacity of the object as a whole (issue #9). 1 = drawn normally with the others. 0 (or below) = hidden: not
    /// evaluated, sorted or drawn, so it costs nothing and the image is the same as without it. In between = part of
    /// the translucent layer (the ghost of the original placement at 0.3): see `encodeTranslucentLayer`.
    /// Splat alphas are not scaled, so the object keeps its look and is simply composited at this opacity.
    public var opacity: Float

    /// True when the object takes part in the frame (`opacity` > 0).
    public var isDrawn: Bool { opacity > 0 }
    /// True when the object is drawn in the translucent layer (0 < `opacity` < 1).
    public var isTranslucent: Bool { isDrawn && opacity < 1 }

    public init(asset: SplatvAsset, model: simd_float4x4 = matrix_identity_float4x4, time: Float = 0,
                solidOpacity: Bool = false, colorAdjustment: ColorAdjustment = .neutral, opacity: Float = 1) {
        self.asset = asset
        self.model = model
        self.time = time
        self.solidOpacity = solidOpacity
        self.colorAdjustment = colorAdjustment
        self.opacity = opacity
    }
}

/// Renders 4D Gaussian splats: compute pass (4D evaluation) -> CPU sort -> blended quads -> depth.
/// Used by both the macOS harness and the visionOS app. See docs/DESIGN.md sections 2-5.
public final class SplatRenderer {
    public struct Configuration {
        public var colorFormat: MTLPixelFormat
        public var depthFormat: MTLPixelFormat
        /// 1 for mono, 2 for stereo with vertex amplification.
        public var viewCount: Int
        public var sampleCount: Int

        public init(colorFormat: MTLPixelFormat, depthFormat: MTLPixelFormat, viewCount: Int, sampleCount: Int = 1) {
            self.colorFormat = colorFormat
            self.depthFormat = depthFormat
            self.viewCount = viewCount
            self.sampleCount = sampleCount
        }
    }

    /// Per-frame resources returned by `prepareFrame` and consumed by `encodeDraw` / `updateViews`.
    public struct Frame {
        let slot: Int
        public let drawCount: Int
        /// CPU time spent computing keys and sorting, in milliseconds.
        public let sortMilliseconds: Double
        /// Mean position of the visible splats of each object at its current time, world space. One entry per
        /// object; a hidden object (`opacity` 0) gets its model origin.
        public let objectCentroidsWorld: [SIMD3<Float>]
        /// Opacity the translucent layer is composited at, or nil when no drawn object is translucent. With several
        /// translucent objects they share one layer at the lowest of their opacities (one ghost is the use case).
        public let translucentLayerOpacity: Float?
        /// The sorted list is [objects drawn normally | translucent layer]: this many entries come first.
        let opaqueDrawCount: Int
    }

    public enum RendererError: Error {
        case shaderSourceMissing
        case tooManyObjects
        case allocationFailed
    }

    public static let maxObjects = 8
    public static let maxFramesInFlight = 3

    public let device: MTLDevice
    public let configuration: Configuration
    public var colorMode: SplatColorMode = .linear
    public var lowPassPx2: Float = 0
    public var depthAlphaThreshold: Float = 0.35
    /// Depth pass culling (issue #5): drop splats with alpha below `depthAlphaThreshold` and shrink the others' quads
    /// to the disc the depth fragment test keeps, r <= sqrt(ln(alpha / threshold)) + `depthCullMargin`. Only the depth
    /// pass changes; it writes the same depth (up to rounding at the threshold). Color is untouched.
    public var isDepthCullEnabled = false
    public private(set) var objects: [SplatObject] = []
    public private(set) var totalSplatCount = 0

    let library: MTLLibrary
    private let evaluatePipeline: MTLComputePipelineState
    private let colorPipeline: MTLRenderPipelineState
    private let depthPipeline: MTLRenderPipelineState
    private let depthCullPipeline: MTLRenderPipelineState
    private let scaleTargetPipeline: MTLRenderPipelineState
    private let colorDepthState: MTLDepthStencilState
    private let depthWriteState: MTLDepthStencilState
    private let noDepthState: MTLDepthStencilState

    private var rawBuffer: MTLBuffer?
    private var evalBuffer: MTLBuffer?
    private var quadIndexBuffer: MTLBuffer?
    private var sortedIndexBuffers: [MTLBuffer] = []
    private let frameUniformBuffers: [MTLBuffer]
    private let objectUniformBuffers: [MTLBuffer]
    private var baseIndices: [Int] = []
    private var sorter: SplatSorter?
    /// Holds the translucent layer's sorted indices while the list is split (capacity = total splat count).
    private var layerScratch: [UInt32] = []
    private var frameCounter = 0

    static let evalSplatStride = 48
    /// Function constant indices of kIsDepthCullEnabled and kDepthCullMargin in SplatShaders.metal.
    static let depthCullConstantIndex = 0
    static let depthCullMarginConstantIndex = 1
    /// Extra radius around the kept disc, in quad coordinate units; passed to the shader as kDepthCullMargin.
    static let depthCullMargin: Float = 0.05
    /// Half-size of the splat quad in quad coordinates (kQuadRadius in SplatShaders.metal).
    static let plainQuadRadius: Float = 2

    /// CPU mirror of the depth-cull quad radius in `splatVertex` (quad coordinates, the plain quad is 2): nil when the
    /// depth pass keeps nothing of the splat (alpha below the threshold).
    static func depthCullQuadRadius(alpha: Float, threshold: Float) -> Float? {
        guard alpha >= threshold else { return nil }
        return min(plainQuadRadius, (log(alpha / threshold)).squareRoot() + depthCullMargin)
    }

    public init(device: MTLDevice, configuration: Configuration) throws {
        precondition(MemoryLayout<FrameUniforms>.stride == 304, "FrameUniforms layout changed")
        precondition(MemoryLayout<ObjectUniforms>.stride == 96, "ObjectUniforms layout changed")
        self.device = device
        self.configuration = configuration

        guard let url = Bundle.module.url(forResource: "SplatShaders", withExtension: "metal"),
              let source = try? String(contentsOf: url, encoding: .utf8) else {
            throw RendererError.shaderSourceMissing
        }
        let options = MTLCompileOptions()
        let library = try device.makeLibrary(source: source, options: options)
        self.library = library

        evaluatePipeline = try device.makeComputePipelineState(function: library.makeFunction(name: "evaluateSplats")!)

        func pipeline(fragment: String, writeColor: Bool, isDepthCullEnabled: Bool = false) throws -> MTLRenderPipelineState {
            let constants = MTLFunctionConstantValues()
            var cull = isDepthCullEnabled
            constants.setConstantValue(&cull, type: .bool, index: SplatRenderer.depthCullConstantIndex)
            var margin = SplatRenderer.depthCullMargin
            constants.setConstantValue(&margin, type: .float, index: SplatRenderer.depthCullMarginConstantIndex)
            let d = MTLRenderPipelineDescriptor()
            d.label = fragment
            d.vertexFunction = try library.makeFunction(name: "splatVertex", constantValues: constants)
            d.fragmentFunction = library.makeFunction(name: fragment)
            d.rasterSampleCount = configuration.sampleCount
            d.depthAttachmentPixelFormat = configuration.depthFormat
            d.maxVertexAmplificationCount = configuration.viewCount
            d.inputPrimitiveTopology = .triangle
            let c = d.colorAttachments[0]!
            c.pixelFormat = configuration.colorFormat
            if writeColor {
                // Back-to-front premultiplied "over" (DESIGN.md section 4).
                c.isBlendingEnabled = true
                c.rgbBlendOperation = .add
                c.alphaBlendOperation = .add
                c.sourceRGBBlendFactor = .one
                c.sourceAlphaBlendFactor = .one
                c.destinationRGBBlendFactor = .oneMinusSourceAlpha
                c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            } else {
                c.writeMask = []
            }
            return try device.makeRenderPipelineState(descriptor: d)
        }
        colorPipeline = try pipeline(fragment: "splatColorFragment", writeColor: true)
        depthPipeline = try pipeline(fragment: "splatDepthFragment", writeColor: false)
        depthCullPipeline = try pipeline(fragment: "splatDepthFragment", writeColor: false, isDepthCullEnabled: true)

        // Translucent layer: multiplies the whole target by the blend color (the layer opacity), see the shader.
        let scale = MTLRenderPipelineDescriptor()
        scale.label = "scale target"
        scale.vertexFunction = library.makeFunction(name: "fullscreenVertex")
        scale.fragmentFunction = library.makeFunction(name: "scaleTargetFragment")
        scale.rasterSampleCount = configuration.sampleCount
        scale.depthAttachmentPixelFormat = configuration.depthFormat
        scale.maxVertexAmplificationCount = configuration.viewCount
        scale.inputPrimitiveTopology = .triangle
        let scaleColor = scale.colorAttachments[0]!
        scaleColor.pixelFormat = configuration.colorFormat
        scaleColor.isBlendingEnabled = true
        scaleColor.rgbBlendOperation = .add
        scaleColor.alphaBlendOperation = .add
        scaleColor.sourceRGBBlendFactor = .zero
        scaleColor.sourceAlphaBlendFactor = .zero
        scaleColor.destinationRGBBlendFactor = .blendColor
        scaleColor.destinationAlphaBlendFactor = .blendAlpha
        scaleTargetPipeline = try device.makeRenderPipelineState(descriptor: scale)

        // Reverse-Z: larger depth is nearer.
        let colorDepth = MTLDepthStencilDescriptor()
        colorDepth.depthCompareFunction = .greaterEqual   // hidden behind occluders already in the depth buffer
        colorDepth.isDepthWriteEnabled = false
        colorDepthState = device.makeDepthStencilState(descriptor: colorDepth)!
        let depthWrite = MTLDepthStencilDescriptor()
        depthWrite.depthCompareFunction = .greater
        depthWrite.isDepthWriteEnabled = true
        depthWriteState = device.makeDepthStencilState(descriptor: depthWrite)!
        let noDepth = MTLDepthStencilDescriptor()
        noDepth.depthCompareFunction = .always
        noDepth.isDepthWriteEnabled = false
        noDepthState = device.makeDepthStencilState(descriptor: noDepth)!

        var frameBuffers: [MTLBuffer] = []
        var objectBuffers: [MTLBuffer] = []
        for i in 0..<SplatRenderer.maxFramesInFlight {
            guard let f = device.makeBuffer(length: MemoryLayout<FrameUniforms>.stride, options: .storageModeShared),
                  let o = device.makeBuffer(length: MemoryLayout<ObjectUniforms>.stride * SplatRenderer.maxObjects,
                                            options: .storageModeShared) else {
                throw RendererError.allocationFailed
            }
            f.label = "FrameUniforms \(i)"
            o.label = "ObjectUniforms \(i)"
            frameBuffers.append(f)
            objectBuffers.append(o)
        }
        frameUniformBuffers = frameBuffers
        objectUniformBuffers = objectBuffers
    }

    /// Replaces the set of objects and (re)allocates the splat buffers.
    public func setObjects(_ newObjects: [SplatObject]) throws {
        guard newObjects.count <= SplatRenderer.maxObjects else { throw RendererError.tooManyObjects }
        objects = newObjects
        baseIndices = []
        var total = 0
        for o in newObjects {
            baseIndices.append(total)
            total += o.asset.count
        }
        totalSplatCount = total
        guard total > 0 else {
            rawBuffer = nil; evalBuffer = nil; quadIndexBuffer = nil; sortedIndexBuffers = []; sorter = nil; layerScratch = []
            return
        }

        let rawStride = SplatvAsset.wordsPerSplat * 4
        guard let raw = device.makeBuffer(length: total * rawStride, options: .storageModeShared),
              let eval = device.makeBuffer(length: total * SplatRenderer.evalSplatStride, options: .storageModePrivate),
              let quad = device.makeBuffer(length: total * 6 * 4, options: .storageModeShared) else {
            throw RendererError.allocationFailed
        }
        raw.label = "splatv raw"
        eval.label = "EvalSplat"
        quad.label = "quad indices"
        for (o, base) in zip(newObjects, baseIndices) {
            o.asset.raw.withUnsafeBytes { src in
                raw.contents().advanced(by: base * rawStride).copyMemory(from: src.baseAddress!, byteCount: src.count)
            }
        }
        let q = quad.contents().bindMemory(to: UInt32.self, capacity: total * 6)
        for i in 0..<total {
            let v = UInt32(i * 4)
            q[i * 6 + 0] = v; q[i * 6 + 1] = v + 1; q[i * 6 + 2] = v + 2
            q[i * 6 + 3] = v + 2; q[i * 6 + 4] = v + 1; q[i * 6 + 5] = v + 3
        }
        var sorted: [MTLBuffer] = []
        for i in 0..<SplatRenderer.maxFramesInFlight {
            guard let b = device.makeBuffer(length: total * 4, options: .storageModeShared) else {
                throw RendererError.allocationFailed
            }
            b.label = "sorted indices \(i)"
            sorted.append(b)
        }
        rawBuffer = raw
        evalBuffer = eval
        quadIndexBuffer = quad
        sortedIndexBuffers = sorted
        sorter = SplatSorter(capacity: total)
        layerScratch = [UInt32](repeating: 0, count: total)
    }

    /// Updates placement, time, color and opacity of object `index` (cheap, call every frame).
    public func updateObject(_ index: Int, model: simd_float4x4? = nil, time: Float? = nil, solidOpacity: Bool? = nil,
                             colorAdjustment: ColorAdjustment? = nil, opacity: Float? = nil) {
        guard objects.indices.contains(index) else { return }
        if let solidOpacity { objects[index].solidOpacity = solidOpacity }
        if let colorAdjustment { objects[index].colorAdjustment = colorAdjustment }
        if let opacity { objects[index].opacity = opacity }
        if let model { objects[index].model = model }
        if let time { objects[index].time = time }
    }

    /// Encodes the 4D evaluation compute pass and sorts on the CPU.
    /// - Parameter eyeWorld: point between the two eyes, world space (sort origin).
    public func prepareFrame(commandBuffer: MTLCommandBuffer, eyeWorld: SIMD3<Float>) -> Frame? {
        guard totalSplatCount > 0, let rawBuffer, let evalBuffer, let sorter else { return nil }
        let slot = frameCounter % SplatRenderer.maxFramesInFlight
        frameCounter += 1

        let objectUniforms = objectUniformBuffers[slot].contents()
            .bindMemory(to: ObjectUniforms.self, capacity: SplatRenderer.maxObjects)
        var sortInputs: [SplatSorter.Input] = []
        // Object index of each sort input: hidden objects (`opacity` 0) are left out.
        var sortedObjectIndices: [Int] = []
        var layerOpacity: Float?
        // Global splat indices of the translucent objects.
        var layerRanges: [Range<UInt32>] = []
        for (i, o) in objects.enumerated() {
            objectUniforms[i] = ObjectUniforms(model: o.model, time: o.time, baseIndex: UInt32(baseIndices[i]),
                                               count: UInt32(o.asset.count), objectIndex: UInt32(i),
                                               flags: o.solidOpacity ? 1 : 0,
                                               exposure: o.colorAdjustment.exposure,
                                               temperature: o.colorAdjustment.temperature,
                                               saturation: o.colorAdjustment.saturation)
            guard o.isDrawn else { continue }
            if o.isTranslucent {
                layerOpacity = min(layerOpacity ?? 1, o.opacity)
                layerRanges.append(UInt32(baseIndices[i])..<UInt32(baseIndices[i] + o.asset.count))
            }
            let inverse = o.model.inverse
            let eyeObject = inverse * SIMD4(eyeWorld, 1)
            let scale = simd_length(SIMD3(o.model.columns.0.x, o.model.columns.0.y, o.model.columns.0.z))
            sortInputs.append(.init(asset: o.asset, baseIndex: baseIndices[i],
                                    eyeObject: SIMD3(eyeObject.x, eyeObject.y, eyeObject.z),
                                    worldScale: scale, t: o.time, ignoreTemporalOpacity: o.solidOpacity))
            sortedObjectIndices.append(i)
        }

        if let compute = commandBuffer.makeComputeCommandEncoder() {
            compute.label = "4D evaluation"
            compute.setComputePipelineState(evaluatePipeline)
            compute.setBuffer(rawBuffer, offset: 0, index: 0)
            compute.setBuffer(evalBuffer, offset: 0, index: 1)
            let width = evaluatePipeline.threadExecutionWidth
            for (i, o) in objects.enumerated() where o.asset.count > 0 && o.isDrawn {
                compute.setBuffer(objectUniformBuffers[slot], offset: i * MemoryLayout<ObjectUniforms>.stride, index: 2)
                compute.dispatchThreads(MTLSize(width: o.asset.count, height: 1, depth: 1),
                                        threadsPerThreadgroup: MTLSize(width: width, height: 1, depth: 1))
            }
            compute.endEncoding()
        }

        let start = DispatchTime.now().uptimeNanoseconds
        let out = sortedIndexBuffers[slot].contents().bindMemory(to: UInt32.self, capacity: totalSplatCount)
        let drawCount = sorter.sort(inputs: sortInputs, output: out)
        let opaqueDrawCount = layerRanges.isEmpty ? drawCount : layerScratch.withUnsafeMutableBufferPointer { scratch in
            Self.partition(out, count: drawCount, layerRanges: layerRanges, scratch: scratch.baseAddress!)
        }
        let sortMs = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
        // One entry per object: hidden objects keep their model origin.
        var centroids = objects.map { SIMD3($0.model.columns.3.x, $0.model.columns.3.y, $0.model.columns.3.z) }
        for (objectIndex, c) in zip(sortedObjectIndices, sorter.centroids) {
            let w = objects[objectIndex].model * SIMD4(c, 1)
            centroids[objectIndex] = SIMD3(w.x, w.y, w.z)
        }
        return Frame(slot: slot, drawCount: drawCount, sortMilliseconds: sortMs, objectCentroidsWorld: centroids,
                     translucentLayerOpacity: layerOpacity, opaqueDrawCount: opaqueDrawCount)
    }

    func frameUniformBuffer(for frame: Frame) -> MTLBuffer { frameUniformBuffers[frame.slot] }

    /// Writes the per-view matrices. May be called after `encodeDraw` and before commit, so the
    /// visionOS loop can use the latest device anchor.
    public func updateViews(_ views: [ViewUniforms], frame: Frame) {
        guard let first = views.first else { return }
        let u = FrameUniforms(view0: first, view1: views.count > 1 ? views[1] : first,
                              drawCount: UInt32(frame.drawCount), colorMode: colorMode.rawValue,
                              lowPassPx2: lowPassPx2, depthAlphaThreshold: depthAlphaThreshold)
        frameUniformBuffers[frame.slot].contents().storeBytes(of: u, as: FrameUniforms.self)
    }

    /// Draws the translucent layer (objects with 0 < opacity < 1: the ghost of the original placement, issue #9) and
    /// then multiplies the whole color target by the layer opacity, so the target holds the layer composited at that
    /// opacity. Does nothing when `frame.translucentLayerOpacity` is nil.
    ///
    /// Call it right after the depth-only occluders and before anything else writes color: the target must still be
    /// the transparent clear color, or what is there gets scaled too. Everything drawn afterwards lies over the layer
    /// (floor decals can go under it, `SceneExtrasRenderer.encodeDecals(shouldDrawUnderExistingColor:)`), whatever its depth.
    /// The layer is depth-tested against the occluders and never writes depth.
    public func encodeTranslucentLayer(encoder: MTLRenderCommandEncoder, frame: Frame) {
        guard let opacity = frame.translucentLayerOpacity else { return }
        encoder.pushDebugGroup("Translucent layer")
        encoder.setCullMode(.none)
        encodeSplats(encoder: encoder, frame: frame, range: frame.opaqueDrawCount..<frame.drawCount,
                     pipeline: colorPipeline, depthState: colorDepthState)
        encoder.setRenderPipelineState(scaleTargetPipeline)
        encoder.setDepthStencilState(noDepthState)
        encoder.setBlendColor(red: opacity, green: opacity, blue: opacity, alpha: opacity)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.popDebugGroup()
    }

    /// Draws the splats of the objects that are not in the translucent layer. The caller has set viewports and vertex
    /// amplification.
    /// - Parameter writeDepth: also run the depth pass (DESIGN.md section 5, step 4).
    public func encodeDraw(encoder: MTLRenderCommandEncoder, frame: Frame, writeDepth: Bool) {
        guard frame.opaqueDrawCount > 0 else { return }
        encoder.pushDebugGroup("Splats")
        encoder.setCullMode(.none)
        let range = 0..<frame.opaqueDrawCount
        encodeSplats(encoder: encoder, frame: frame, range: range, pipeline: colorPipeline, depthState: colorDepthState)
        if writeDepth {
            encodeSplats(encoder: encoder, frame: frame, range: range,
                         pipeline: isDepthCullEnabled ? depthCullPipeline : depthPipeline, depthState: depthWriteState)
        }
        encoder.popDebugGroup()
    }

    /// Draws the entries `range` of the sorted list (binding the list from `range.lowerBound`, so the shader's slots
    /// start at 0 and stay below `frame.drawCount`).
    private func encodeSplats(encoder: MTLRenderCommandEncoder, frame: Frame, range: Range<Int>,
                              pipeline: MTLRenderPipelineState, depthState: MTLDepthStencilState) {
        guard !range.isEmpty, let evalBuffer, let quadIndexBuffer else { return }
        encoder.setVertexBuffer(frameUniformBuffers[frame.slot], offset: 0, index: 0)
        encoder.setVertexBuffer(objectUniformBuffers[frame.slot], offset: 0, index: 1)
        encoder.setVertexBuffer(evalBuffer, offset: 0, index: 2)
        encoder.setVertexBuffer(sortedIndexBuffers[frame.slot], offset: range.lowerBound * MemoryLayout<UInt32>.stride, index: 3)
        encoder.setFragmentBuffer(frameUniformBuffers[frame.slot], offset: 0, index: 0)
        encoder.setRenderPipelineState(pipeline)
        encoder.setDepthStencilState(depthState)
        encoder.drawIndexedPrimitives(type: .triangle, indexCount: range.count * 6, indexType: .uint32,
                                      indexBuffer: quadIndexBuffer, indexBufferOffset: 0)
    }

    /// Stable split of `indices[0..<count]`: the indices inside `layerRanges` move to the end, and both parts keep
    /// their order (back to front). Returns how many indices are outside the ranges (they stay in front).
    /// `scratch` must hold `count` values.
    static func partition(_ indices: UnsafeMutablePointer<UInt32>, count: Int, layerRanges: [Range<UInt32>],
                          scratch: UnsafeMutablePointer<UInt32>) -> Int {
        var frontCount = 0
        var layerCount = 0
        for i in 0..<count {
            let index = indices[i]
            if layerRanges.contains(where: { $0.contains(index) }) {
                scratch[layerCount] = index
                layerCount += 1
            } else {
                indices[frontCount] = index   // frontCount <= i: never overwrites an entry not read yet
                frontCount += 1
            }
        }
        (indices + frontCount).update(from: scratch, count: layerCount)
        return frontCount
    }
}
