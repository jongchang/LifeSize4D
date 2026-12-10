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
/// Render-time quality options (issue #88). All off by default; off = the image from before the options.
public struct SplatQuality: OptionSet, Hashable, CustomStringConvertible {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }

    /// T2: the 2D Mip filter of Mip-Splatting (about a pixel wider, fainter by the same factor).
    public static let mipFilter = SplatQuality(rawValue: 1 << 0)
    /// T1: project each splat onto the plane facing the eye at its center (Huang et al. 2024), evaluated per pixel ray.
    /// Needs a pass whose attributes interpolate in screen space as usual (it is not checked with rasterization rate maps).
    public static let tangentPlane = SplatQuality(rawValue: 1 << 1)

    public var description: String {
        let names = [(SplatQuality.mipFilter, "mipFilter"), (SplatQuality.tangentPlane, "tangentPlane")].filter { contains($0.0) }.map(\.1)
        return names.isEmpty ? "none" : names.joined(separator: "+")
    }
}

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
        /// Edge depth (issue #50): centroid (world) of the drawn opaque object nearest to the eye, and of the nearest
        /// translucent one. Their view depths fill the pixels that have color but no depth. Nil when there is none.
        let edgeDepthOpaquePoint: SIMD3<Float>?
        let edgeDepthLayerPoint: SIMD3<Float>?
        /// True once `configureEdgeDepth(pass:frame:)` has attached the stencil to this frame's pass: the encode calls
        /// then use the pipelines and states for that pass. False = the plain pass, exactly as without edge depth.
        public internal(set) var isEdgeDepthActive = false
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
    /// Render quality options (issue #88). Empty = the pipelines from before the options, so the image is the same.
    public var quality: SplatQuality = []
    /// Why the last splat draw could not use the pipelines for `quality` (it used the plain ones), or nil. Set on every draw,
    /// so it is there again whenever a combination that failed before is chosen again (issue #94).
    public private(set) var qualityFailure: String?
    /// The quality options the splats of the last prepared frame were drawn with: `quality`, or none when its pipelines could
    /// not be built (`qualityFailure`). Nil until that frame's splats are drawn, so a frame that draws none leaves it nil.
    public private(set) var appliedQuality: SplatQuality?
    /// Edge depth (issue #50, DESIGN.md section 5 'Edge depth'): give every pixel with color (alpha above
    /// `edgeDepthAlphaThreshold`) a depth, without changing pixels that already have one. Takes effect in passes set up
    /// with `configureEdgeDepth(pass:frame:)`, and only where `isEdgeDepthSupported`.
    public var isEdgeDepthEnabled = false
    /// False when this device cannot run edge depth (simulator, no programmable blending, or its shaders or pipelines
    /// failed to build the first time edge depth was used): `configureEdgeDepth` then leaves every pass plain.
    /// `edgeDepthUnsupportedReason` says why.
    public var isEdgeDepthSupported: Bool { edgeDepthUnsupportedReason == nil }
    public var edgeDepthUnsupportedReason: String? {
        if case .failed(let reason) = edgeDepthStatus { return reason }
        return nil
    }

    /// Why a pass ran without edge depth although it was enabled and supported (no fill in that pass).
    public enum EdgeDepthSkipReason: String, Equatable, Sendable {
        case noDepthTexture = "the pass has no depth texture"
        case stencilAllocationFailed = "the stencil texture could not be allocated"
    }

    /// Passes `configureEdgeDepth` saw with edge depth enabled and supported, since the last `takeEdgeDepthUsage()`.
    /// Lets the caller tell "on" from "on, but some passes drew without it" (the toggle alone cannot).
    public struct EdgeDepthUsage: Equatable, Sendable {
        public var activePasses = 0
        public var skippedPasses = 0
        public var lastSkipReason: EdgeDepthSkipReason?

        public init() {}
    }

    /// Edge-depth passes counted since the last `takeEdgeDepthUsage()`.
    public private(set) var edgeDepthUsage = EdgeDepthUsage()

    /// Returns the edge-depth passes counted so far and starts a new count (call once per log window).
    public func takeEdgeDepthUsage() -> EdgeDepthUsage {
        let usage = edgeDepthUsage
        edgeDepthUsage = EdgeDepthUsage()
        return usage
    }

    public private(set) var objects: [SplatObject] = []
    public private(set) var totalSplatCount = 0

    let library: MTLLibrary
    private let evaluatePipeline: MTLComputePipelineState
    /// Pipelines for the plain pass (no stencil attachment).
    private let plainPipelines: PassPipelines
    /// Pipelines with render quality options, built the first time a combination is used.
    private var qualityPipelineCache: [QualityPipelineKey: QualityPipelines] = [:]
    /// Builds the pipelines for quality options and a stencil format. Tests replace it to make the build fail.
    var makeQualityPipelines: (_ quality: SplatQuality, _ stencilFormat: MTLPixelFormat) throws -> PassPipelines
    /// Pipelines and states for a pass with edge depth, built the first time edge depth is used (so a device that
    /// rejects them is only touched when edge depth is on), or why they are not available.
    private var edgeDepthStatus: EdgeDepthStatus
    private var edgeDepthStencilTextures: [EdgeDepthStencilKey: MTLTexture] = [:]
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
    /// Function constant index of kQualityOptions in SplatShaders.metal.
    static let qualityConstantIndex = 2
    /// Extra radius around the kept disc, in quad coordinate units; passed to the shader as kDepthCullMargin.
    static let depthCullMargin: Float = 0.05
    /// Half-size of the splat quad in quad coordinates (kQuadRadius in SplatShaders.metal).
    static let plainQuadRadius: Float = 2

    /// Edge depth (issue #50): pixels whose final alpha is above this get a depth. One step of an 8-bit alpha, the
    /// smallest coverage a display can show.
    public static let edgeDepthAlphaThreshold: Float = 1.0 / 255.0
    /// Stencil attachment of a pass with edge depth (memoryless when the device allows it). The depth attachment keeps
    /// its own format, so the compositor's depth texture is unchanged.
    public static let edgeDepthStencilFormat: MTLPixelFormat = .stencil8
    /// Stencil bit set where the room mesh or the splat depth pass wrote depth: these pixels are never filled.
    static let depthWrittenStencilBit: UInt32 = 0b01
    /// Stencil bit set where the translucent layer left color (alpha above the threshold): filled with the layer's depth.
    static let translucentLayerStencilBit: UInt32 = 0b10
    static let edgeDepthStencilBits: UInt32 = 0b11

    /// The splat pipelines for one kind of pass. Metal requires every pipeline drawn in a pass to declare the pass's
    /// stencil format, so a pass with edge depth (stencil attached) needs its own set.
    private struct QualityPipelineKey: Hashable {
        let isEdgeDepth: Bool
        let quality: SplatQuality.RawValue
    }

    struct PassPipelines {
        let color: MTLRenderPipelineState
        let depth: MTLRenderPipelineState
        let depthCull: MTLRenderPipelineState
        let scaleTarget: MTLRenderPipelineState
    }

    /// The pipelines a set of quality options is drawn with: their own, or the plain ones after a failed build.
    private struct QualityPipelines {
        let pipelines: PassPipelines
        /// What a draw with `pipelines` applies: the options, or none after a failed build.
        let applied: SplatQuality
        let failure: String?
    }

    private struct EdgeDepthResources {
        let pipelines: PassPipelines
        /// Full-screen mark / fill pipeline (EdgeDepthShaders.metal), no color writes.
        let fill: MTLRenderPipelineState
        /// Splat depth pass that also sets `depthWrittenStencilBit`.
        let depthWriteMarkState: MTLDepthStencilState
        /// Sets `translucentLayerStencilBit` where the layer has color; depth untouched.
        let markLayerState: MTLDepthStencilState
        /// Writes depth where the stencil equals the reference (0 or `translucentLayerStencilBit`).
        let fillState: MTLDepthStencilState
    }

    private enum EdgeDepthStatus {
        case notBuilt
        case ready(EdgeDepthResources)
        case failed(String)
    }

    private struct EdgeDepthStencilKey: Hashable {
        let width: Int
        let height: Int
        let arrayLength: Int
        let sampleCount: Int
        let textureType: UInt
    }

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
        plainPipelines = try SplatRenderer.makePassPipelines(device: device, library: library, configuration: configuration,
                                                             stencilFormat: .invalid)
        makeQualityPipelines = { quality, stencilFormat in
            try SplatRenderer.makePassPipelines(device: device, library: library, configuration: configuration,
                                                stencilFormat: stencilFormat, quality: quality)
        }
        edgeDepthStatus = SplatRenderer.edgeDepthPlatformIssue(device: device).map { .failed($0.description) } ?? .notBuilt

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

    // MARK: - Pipelines

    /// Splat color, depth, culled depth and the translucent layer's scale pass for a pass whose stencil attachment has
    /// `stencilFormat` (`.invalid` = none). The plain set (`.invalid`) is exactly the pipelines from before edge depth.
    static func makePassPipelines(device: MTLDevice, library: MTLLibrary, configuration: Configuration,
                                  stencilFormat: MTLPixelFormat, quality: SplatQuality = []) throws -> PassPipelines {
        // The tangent-plane option has its own vertex and fragment functions (same names + "Tangent").
        let functionSuffix = quality.contains(.tangentPlane) ? "Tangent" : ""
        func pipeline(fragment: String, writeColor: Bool, isDepthCullEnabled: Bool = false) throws -> MTLRenderPipelineState {
            let constants = MTLFunctionConstantValues()
            var cull = isDepthCullEnabled
            constants.setConstantValue(&cull, type: .bool, index: SplatRenderer.depthCullConstantIndex)
            var margin = SplatRenderer.depthCullMargin
            constants.setConstantValue(&margin, type: .float, index: SplatRenderer.depthCullMarginConstantIndex)
            var options = quality.rawValue
            constants.setConstantValue(&options, type: .uint, index: SplatRenderer.qualityConstantIndex)
            let d = MTLRenderPipelineDescriptor()
            d.label = fragment
            d.vertexFunction = try library.makeFunction(name: "splatVertex" + functionSuffix, constantValues: constants)
            d.fragmentFunction = library.makeFunction(name: fragment + functionSuffix)
            d.rasterSampleCount = configuration.sampleCount
            d.depthAttachmentPixelFormat = configuration.depthFormat
            d.stencilAttachmentPixelFormat = stencilFormat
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

        // Translucent layer: multiplies the whole target by the blend color (the layer opacity), see the shader.
        let scale = MTLRenderPipelineDescriptor()
        scale.label = "scale target"
        scale.vertexFunction = library.makeFunction(name: "fullscreenVertex")
        scale.fragmentFunction = library.makeFunction(name: "scaleTargetFragment")
        scale.rasterSampleCount = configuration.sampleCount
        scale.depthAttachmentPixelFormat = configuration.depthFormat
        scale.stencilAttachmentPixelFormat = stencilFormat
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

        return PassPipelines(color: try pipeline(fragment: "splatColorFragment", writeColor: true),
                             depth: try pipeline(fragment: "splatDepthFragment", writeColor: false),
                             depthCull: try pipeline(fragment: "splatDepthFragment", writeColor: false, isDepthCullEnabled: true),
                             scaleTarget: try device.makeRenderPipelineState(descriptor: scale))
    }

    enum EdgeDepthError: Error, CustomStringConvertible {
        case simulator
        case noProgrammableBlending
        case shaderSourceMissing

        var description: String {
            switch self {
            case .simulator:
                return "the simulator's Metal needs depth and stencil in one combined format (separate stencil8 asserts)"
            case .noProgrammableBlending: return "the GPU cannot read the color attachment (programmable blending)"
            case .shaderSourceMissing: return "EdgeDepthShaders.metal is missing from the bundle"
            }
        }
    }

    /// Why this device cannot run edge depth at all, or nil. Checked before anything is built, because Metal API
    /// validation aborts the process (it does not throw) on a pipeline whose depth and stencil formats it rejects.
    static func edgeDepthPlatformIssue(device: MTLDevice) -> EdgeDepthError? {
        #if targetEnvironment(simulator)
        // visionOS 27.2 simulator: "depthAttachmentPixelFormat (Depth32Float) and stencilAttachmentPixelFormat
        // (Stencil8) must match", observed 2026-12-05. Apple GPUs (Apple silicon Mac, Vision Pro) take a separate
        // stencil8 next to depth32Float.
        return .simulator
        #else
        // Programmable blending (reading [[color(0)]]) and separate depth / stencil textures are Apple GPU features.
        return device.supportsFamily(.apple1) ? nil : .noProgrammableBlending
        #endif
    }

    /// The edge-depth resources, built on first use. Nil (and `isEdgeDepthSupported` false from then on) when the
    /// device cannot run edge depth.
    private func edgeDepthResources() -> EdgeDepthResources? {
        switch edgeDepthStatus {
        case .ready(let resources): return resources
        case .failed: return nil
        case .notBuilt:
            do {
                let resources = try SplatRenderer.makeEdgeDepthResources(device: device, library: library,
                                                                         configuration: configuration)
                edgeDepthStatus = .ready(resources)
                return resources
            } catch {
                edgeDepthStatus = .failed("\(error)")
                return nil
            }
        }
    }

    /// The resources once built (nil before the first use or when unsupported); for the encode calls of a pass that
    /// `configureEdgeDepth` set up.
    private var edgeDepth: EdgeDepthResources? {
        if case .ready(let resources) = edgeDepthStatus { return resources }
        return nil
    }

    /// Builds what a pass with edge depth needs. Throws when the device cannot run it; the renderer then works as
    /// before and reports edge depth unsupported.
    private static func makeEdgeDepthResources(device: MTLDevice, library: MTLLibrary,
                                               configuration: Configuration) throws -> EdgeDepthResources {
        if let issue = edgeDepthPlatformIssue(device: device) { throw issue }
        guard let url = Bundle.module.url(forResource: "EdgeDepthShaders", withExtension: "metal"),
              let source = try? String(contentsOf: url, encoding: .utf8) else {
            throw EdgeDepthError.shaderSourceMissing
        }
        let edgeLibrary = try device.makeLibrary(source: source, options: MTLCompileOptions())
        let d = MTLRenderPipelineDescriptor()
        d.label = "edge depth"
        d.vertexFunction = edgeLibrary.makeFunction(name: "edgeDepthVertex")
        d.fragmentFunction = edgeLibrary.makeFunction(name: "edgeDepthFragment")
        d.rasterSampleCount = configuration.sampleCount
        d.depthAttachmentPixelFormat = configuration.depthFormat
        d.stencilAttachmentPixelFormat = edgeDepthStencilFormat
        d.maxVertexAmplificationCount = configuration.viewCount
        d.inputPrimitiveTopology = .triangle
        d.colorAttachments[0].pixelFormat = configuration.colorFormat
        d.colorAttachments[0].writeMask = []
        let fill = try device.makeRenderPipelineState(descriptor: d)

        // Sets `bits` (masked by the write mask) where a fragment passes both tests.
        func markingStencil(bits: UInt32) -> MTLStencilDescriptor {
            let s = MTLStencilDescriptor()
            s.stencilCompareFunction = .always
            s.depthStencilPassOperation = .replace
            s.readMask = 0
            s.writeMask = bits
            return s
        }
        func state(_ configure: (MTLDepthStencilDescriptor) -> Void) throws -> MTLDepthStencilState {
            let descriptor = MTLDepthStencilDescriptor()
            configure(descriptor)
            guard let s = device.makeDepthStencilState(descriptor: descriptor) else { throw RendererError.allocationFailed }
            return s
        }
        let depthWriteMark = try state {
            $0.depthCompareFunction = .greater
            $0.isDepthWriteEnabled = true
            $0.frontFaceStencil = markingStencil(bits: depthWrittenStencilBit)
            $0.backFaceStencil = markingStencil(bits: depthWrittenStencilBit)
        }
        let markLayer = try state {
            $0.depthCompareFunction = .always
            $0.isDepthWriteEnabled = false
            $0.frontFaceStencil = markingStencil(bits: translucentLayerStencilBit)
            $0.backFaceStencil = markingStencil(bits: translucentLayerStencilBit)
        }
        let fillOnly = MTLStencilDescriptor()
        fillOnly.stencilCompareFunction = .equal
        fillOnly.readMask = edgeDepthStencilBits
        fillOnly.writeMask = 0
        let fillState = try state {
            // Only pixels without depth pass the stencil test, so the depth there is still the clear value.
            $0.depthCompareFunction = .always
            $0.isDepthWriteEnabled = true
            $0.frontFaceStencil = fillOnly
            $0.backFaceStencil = fillOnly
        }
        return EdgeDepthResources(
            pipelines: try makePassPipelines(device: device, library: library, configuration: configuration,
                                             stencilFormat: edgeDepthStencilFormat),
            fill: fill, depthWriteMarkState: depthWriteMark, markLayerState: markLayer, fillState: fillState)
    }

    /// The pipelines for the pass `frame` is drawn into. Sets `appliedQuality` and `qualityFailure` to what they apply.
    private func pipelines(for frame: Frame) -> PassPipelines {
        let isEdgeDepth = frame.isEdgeDepthActive && edgeDepth != nil
        let base = isEdgeDepth ? edgeDepth?.pipelines ?? plainPipelines : plainPipelines
        let chosen = quality.isEmpty ? QualityPipelines(pipelines: base, applied: [], failure: nil)
                                     : qualityPipelines(isEdgeDepth: isEdgeDepth, base: base)
        // Also from the cache: a combination that failed before reports its failure every time it is drawn (issue #94).
        appliedQuality = chosen.applied
        qualityFailure = chosen.failure
        return chosen.pipelines
    }

    /// The pipelines for `quality` (not empty), built the first time. `base`: the plain pipelines of the same pass kind.
    private func qualityPipelines(isEdgeDepth: Bool, base: PassPipelines) -> QualityPipelines {
        let key = QualityPipelineKey(isEdgeDepth: isEdgeDepth, quality: quality.rawValue)
        if let cached = qualityPipelineCache[key] { return cached }
        let built: QualityPipelines
        do {
            let pipelines = try makeQualityPipelines(quality, isEdgeDepth ? SplatRenderer.edgeDepthStencilFormat : .invalid)
            built = QualityPipelines(pipelines: pipelines, applied: quality, failure: nil)
        } catch {
            // Draw without the options from now on instead of building again every frame.
            built = QualityPipelines(pipelines: base, applied: [], failure: "\(quality): \(error)")
        }
        qualityPipelineCache[key] = built
        return built
    }

    // MARK: - Edge depth (issue #50)

    /// Attaches the edge-depth stencil to `pass` and marks `frame` when edge depth is enabled and supported. Call after
    /// setting the depth attachment and before making the encoder; every encode call for this pass (here and in
    /// `SceneExtrasRenderer`) then uses the matching pipelines. Without this call, or with edge depth off, the pass is
    /// the plain one (no stencil), exactly as before edge depth existed. An enabled, supported pass that cannot get its
    /// stencil stays plain too and is counted in `edgeDepthUsage` with the reason.
    public func configureEdgeDepth(pass: MTLRenderPassDescriptor, frame: inout Frame) {
        frame.isEdgeDepthActive = false
        guard isEdgeDepthEnabled, edgeDepthResources() != nil else { return }
        guard let depth = pass.depthAttachment.texture else {
            countSkippedEdgeDepthPass(.noDepthTexture)
            return
        }
        guard let stencil = edgeDepthStencilTexture(matching: depth) else {
            countSkippedEdgeDepthPass(.stencilAllocationFailed)
            return
        }
        pass.stencilAttachment.texture = stencil
        pass.stencilAttachment.loadAction = .clear
        pass.stencilAttachment.clearStencil = 0
        pass.stencilAttachment.storeAction = .dontCare
        frame.isEdgeDepthActive = true
        edgeDepthUsage.activePasses += 1
    }

    private func countSkippedEdgeDepthPass(_ reason: EdgeDepthSkipReason) {
        edgeDepthUsage.skippedPasses += 1
        edgeDepthUsage.lastSkipReason = reason
    }

    /// A stencil texture shaped like `depth` (size, layers, samples). Memoryless where the device allows it (the stencil
    /// lives only in tile memory during the pass), private otherwise. Cached per shape; a failed allocation is not
    /// cached, so the next pass tries again.
    private func edgeDepthStencilTexture(matching depth: MTLTexture) -> MTLTexture? {
        let key = EdgeDepthStencilKey(width: depth.width, height: depth.height, arrayLength: depth.arrayLength,
                                      sampleCount: depth.sampleCount, textureType: depth.textureType.rawValue)
        if let texture = edgeDepthStencilTextures[key] { return texture }
        let d = MTLTextureDescriptor()
        d.textureType = depth.textureType
        d.pixelFormat = SplatRenderer.edgeDepthStencilFormat
        d.width = depth.width
        d.height = depth.height
        d.arrayLength = depth.arrayLength
        d.sampleCount = depth.sampleCount
        d.usage = .renderTarget
        d.storageMode = .memoryless
        var texture = device.makeTexture(descriptor: d)
        if texture == nil {
            d.storageMode = .private
            texture = device.makeTexture(descriptor: d)
        }
        texture?.label = "edge depth stencil"
        edgeDepthStencilTextures[key] = texture
        return texture
    }

    /// Last step of a pass with edge depth (issue #50): pixels with color (final alpha above `edgeDepthAlphaThreshold`)
    /// but no depth get the view depth of an object centroid — the translucent layer's pixels the layer's, the others
    /// the nearest drawn opaque object's. Pixels that already have depth (room mesh, splat depth pass) keep it. Call
    /// after everything that writes color or depth. Does nothing unless `configureEdgeDepth` turned edge depth on.
    public func encodeEdgeDepth(encoder: MTLRenderCommandEncoder, frame: Frame) {
        guard frame.isEdgeDepthActive, let edgeDepth else { return }
        let groups: [(point: SIMD3<Float>?, stencil: UInt32)] = [
            (frame.edgeDepthOpaquePoint ?? frame.edgeDepthLayerPoint, 0),
            (frame.edgeDepthLayerPoint, SplatRenderer.translucentLayerStencilBit),
        ]
        encoder.pushDebugGroup("Edge depth")
        encoder.setCullMode(.none)
        encoder.setRenderPipelineState(edgeDepth.fill)
        encoder.setDepthStencilState(edgeDepth.fillState)
        encoder.setVertexBuffer(frameUniformBuffers[frame.slot], offset: 0, index: 0)
        for group in groups {
            guard let point = group.point else { continue }
            encodeEdgeDepthTriangle(encoder: encoder, point: point, stencilReference: group.stencil)
        }
        encoder.popDebugGroup()
    }

    /// One full-screen triangle of the edge-depth pipeline at the view depth of `point`.
    private func encodeEdgeDepthTriangle(encoder: MTLRenderCommandEncoder, point: SIMD3<Float>, stencilReference: UInt32) {
        var u = EdgeDepthUniforms(point: SIMD4(point, 1), params: SIMD4(SplatRenderer.edgeDepthAlphaThreshold, 0, 0, 0))
        encoder.setVertexBytes(&u, length: MemoryLayout<EdgeDepthUniforms>.stride, index: 1)
        encoder.setFragmentBytes(&u, length: MemoryLayout<EdgeDepthUniforms>.stride, index: 1)
        encoder.setStencilReferenceValue(stencilReference)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    }

    /// Depth-stencil state for depth-only geometry that should count as "has depth" (the room mesh), for
    /// `SceneExtrasRenderer`. Nil when edge depth is not supported. Use it with `setDepthWrittenStencilReference`.
    var edgeDepthDepthWriteMarkState: MTLDepthStencilState? { edgeDepth?.depthWriteMarkState }

    /// Sets the stencil reference used by the depth-writing draws that follow in a pass with edge depth.
    static func setDepthWrittenStencilReference(encoder: MTLRenderCommandEncoder) {
        encoder.setStencilReferenceValue(depthWrittenStencilBit)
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
        appliedQuality = nil        // known once this frame's splats are drawn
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
        // Edge depth fill points: the drawn object nearest to the eye in each group.
        func nearestCentroid(translucent: Bool) -> SIMD3<Float>? {
            sortedObjectIndices.filter { objects[$0].isTranslucent == translucent }.map { centroids[$0] }
                .min { simd_distance($0, eyeWorld) < simd_distance($1, eyeWorld) }
        }
        return Frame(slot: slot, drawCount: drawCount, sortMilliseconds: sortMs, objectCentroidsWorld: centroids,
                     translucentLayerOpacity: layerOpacity, opaqueDrawCount: opaqueDrawCount,
                     edgeDepthOpaquePoint: nearestCentroid(translucent: false),
                     edgeDepthLayerPoint: nearestCentroid(translucent: true))
    }

    func frameUniformBuffer(for frame: Frame) -> MTLBuffer { frameUniformBuffers[frame.slot] }

    /// What `SplatShadowMap` draws from: the evaluated splats of `frame`, the quad indices and the object uniforms.
    func shadowInputs(for frame: Frame) -> (evalSplats: MTLBuffer, quadIndices: MTLBuffer, objects: MTLBuffer, splatCount: Int)? {
        guard totalSplatCount > 0, let evalBuffer, let quadIndexBuffer else { return nil }
        return (evalBuffer, quadIndexBuffer, objectUniformBuffers[frame.slot], totalSplatCount)
    }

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
    /// The layer is depth-tested against the occluders and never writes depth. With edge depth on, the pixels it left
    /// color on are marked in the stencil, so `encodeEdgeDepth` later gives them the layer's depth (issue #50).
    public func encodeTranslucentLayer(encoder: MTLRenderCommandEncoder, frame: Frame) {
        guard let opacity = frame.translucentLayerOpacity else { return }
        let pipelines = pipelines(for: frame)
        encoder.pushDebugGroup("Translucent layer")
        encoder.setCullMode(.none)
        encodeSplats(encoder: encoder, frame: frame, range: frame.opaqueDrawCount..<frame.drawCount,
                     pipeline: pipelines.color, depthState: colorDepthState)
        encoder.setRenderPipelineState(pipelines.scaleTarget)
        encoder.setDepthStencilState(noDepthState)
        encoder.setBlendColor(red: opacity, green: opacity, blue: opacity, alpha: opacity)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        if frame.isEdgeDepthActive, let edgeDepth, let point = frame.edgeDepthLayerPoint {
            encoder.setRenderPipelineState(edgeDepth.fill)
            encoder.setDepthStencilState(edgeDepth.markLayerState)
            encoder.setVertexBuffer(frameUniformBuffers[frame.slot], offset: 0, index: 0)
            encodeEdgeDepthTriangle(encoder: encoder, point: point, stencilReference: SplatRenderer.translucentLayerStencilBit)
        }
        encoder.popDebugGroup()
    }

    /// Draws the splats of the objects that are not in the translucent layer. The caller has set viewports and vertex
    /// amplification.
    /// - Parameter writeDepth: also run the depth pass (DESIGN.md section 5, step 4).
    public func encodeDraw(encoder: MTLRenderCommandEncoder, frame: Frame, writeDepth: Bool) {
        guard frame.opaqueDrawCount > 0 else { return }
        let pipelines = pipelines(for: frame)
        encoder.pushDebugGroup("Splats")
        encoder.setCullMode(.none)
        let range = 0..<frame.opaqueDrawCount
        encodeSplats(encoder: encoder, frame: frame, range: range, pipeline: pipelines.color, depthState: colorDepthState)
        if writeDepth {
            // With edge depth on, the depth pass also marks the pixels it writes, so they are never filled.
            var depthState = depthWriteState
            if frame.isEdgeDepthActive, let edgeDepth {
                depthState = edgeDepth.depthWriteMarkState
                SplatRenderer.setDepthWrittenStencilReference(encoder: encoder)
            }
            encodeSplats(encoder: encoder, frame: frame, range: range,
                         pipeline: isDepthCullEnabled ? pipelines.depthCull : pipelines.depth, depthState: depthState)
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
