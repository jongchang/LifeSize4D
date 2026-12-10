import CoreGraphics
import RealityKit
import SplatCore

/// Every switch of the RealityKit and Metal checks (issues #85 and #87). A change is written to the log, so a screen recording
/// can be matched to it.
struct ARSettings: Equatable {
    /// What draws the scene: one of two RealityKit views, or our Metal renderer.
    enum Framework: String, CaseIterable, Identifiable {
        case realityView = "R1 RealityView"
        case arView = "R2 ARView"
        case metal = "M Metal"
        var id: Self { self }
    }

    enum Content: String, CaseIterable, Identifiable {
        case penguin = "Penguin"
        case sortTest = "Sort test"
        case colorChart = "Color chart"
        var id: Self { self }
    }

    /// How a new t reaches RealityKit. All but `still` evaluate the splats on the GPU on every scene update. For the Metal
    /// renderer they are all the same: it evaluates every frame anyway.
    enum Motion: String, CaseIterable, Identifiable {
        case still = "Still"
        /// Writes into the same buffers (`LowLevelBuffer.replace`). The component is not touched.
        case inPlace = "A in place"
        /// Like `inPlace`, and sets the same component again.
        case inPlaceAndSet = "A2 in place + set"
        /// New buffers, resource and component every time.
        case recreate = "B recreate"
        var id: Self { self }
    }

    enum Sorting: String, CaseIterable, Identifiable {
        case depth, distance
        var id: Self { self }
        var mode: GaussianSplatResource.SortingMode { self == .depth ? .depth : .distance }
    }

    enum Projection: String, CaseIterable, Identifiable {
        case tangential, perspective
        var id: Self { self }
        var mode: GaussianSplatResource.ProjectionMode { self == .tangential ? .tangential : .perspective }
    }

    /// How the file's 8-bit sRGB colors are handed over: as they are, or converted to linear light first.
    enum ColorEncoding: String, CaseIterable, Identifiable {
        case sRGB, linear
        var id: Self { self }
        var isLinear: Bool { self == .linear }
        var colorSpaceName: CFString { isLinear ? CGColorSpace.linearSRGB : CGColorSpace.sRGB }
    }

    /// What hides the splats in the Metal renderer.
    enum OcclusionSource: String, CaseIterable, Identifiable {
        /// The LiDAR depth image of the frame (256x192).
        case depth = "LiDAR depth"
        /// The room mesh that ARKit builds up over time.
        case mesh = "Room mesh"
        var id: Self { self }
    }

    /// Metal only: the floor shadow under the object (issue #88 T5).
    enum ShadowShape: String, CaseIterable, Identifiable {
        /// The visionOS app's round blob under the center.
        case contact = "Round"
        /// The splats' own opacity seen from above, softer where they are higher.
        case splats = "Splat shape"
        var id: Self { self }
    }

    /// Metal only: the drawable's pixels per screen pixel in each direction (issue #88).
    enum RenderScale: String, CaseIterable, Identifiable {
        case full = "1"
        case threeQuarters = "0.75"
        case half = "0.5"
        var id: Self { self }

        var factor: CGFloat {
            switch self {
            case .full: 1
            case .threeQuarters: 0.75
            case .half: 0.5
            }
        }
    }

    /// Metal only: frames per second asked of the view (issue #88). The camera delivers 60 images per second. 30 trades
    /// smoothness for an even pace when a frame takes longer than 16.7 ms, as RealityKit ran on the iPhone (2026-12-10).
    enum FrameRate: String, CaseIterable, Identifiable {
        case sixty = "60"
        case thirty = "30"
        var id: Self { self }

        var framesPerSecond: Int {
            switch self {
            case .sixty: 60
            case .thirty: 30
            }
        }
    }

    static let copyCounts = [1, 2, 4, 8, 16]
    static let occlusionBiasesM: [Float] = [0, 0.03, 0.05, 0.1]

    var content = Content.penguin
    var motion = Motion.still
    /// 4D time in [0, 1] while `motion` is `still`.
    var time: Float = 0
    /// Copies of the penguin inside one splat resource, to load the renderer. Only while `motion` is `still`.
    var copyCount = 1

    // Splat resource. The first three values are RealityKit's defaults.
    var sorting = Sorting.depth
    var projection = Projection.tangential
    var colorEncoding = ColorEncoding.sRGB

    // Blending with the real world.
    var isOcclusionOn = true
    /// Metal only. RealityKit always uses the room mesh.
    var occlusionSource = OcclusionSource.depth
    /// Metal only: how far the real world is pushed back, so that measurement noise does not cut off the feet.
    var occlusionBiasM: Float = 0.05
    var isShadowOn = true
    var isPersonOcclusionOn = true
    /// Metal only: exposure and white balance follow ARKit's light estimate.
    var isLightMatchingOn = true
    var isGrainOn = true
    var isMotionBlurOn = true
    /// Black instead of the camera image, to separate the virtual layer.
    var isCameraImageHidden = false

    // Metal render quality candidates (issue #88), all off by default like in the visionOS app.
    var shadowShape = ShadowShape.contact
    /// T2: Mip-Splatting's 2D filter, against the shimmer of splats smaller than a pixel.
    var isMipFilterOn = false
    /// T1: splats projected onto the plane facing the eye, without the stretch near the screen edges.
    var isTangentPlaneOn = false
    /// Fewer pixels to fill near the object, at the cost of a softer image, camera included. 0.75 and 30 frames per second
    /// by default (owner's choice, 2026-12-11): on an iPhone 15 Pro Max, 1 and 60 made the phone hot (`serious`) within
    /// 42 s, and the GPU was then about 1.7 times slower; 0.75 and 30 stayed close to 30 frames per second at about 1 m.
    var renderScale = RenderScale.threeQuarters
    var frameRate = FrameRate.thirty

    var splatQuality: SplatQuality {
        var quality: SplatQuality = []
        if isMipFilterOn { quality.insert(.mipFilter) }
        if isTangentPlaneOn { quality.insert(.tangentPlane) }
        return quality
    }

    /// The part that needs a new splat resource when it changes.
    var resourceKey: ResourceKey {
        ResourceKey(content: content, motion: motion, time: time, copyCount: copyCount, sorting: sorting, projection: projection,
                    colorEncoding: colorEncoding)
    }

    struct ResourceKey: Equatable {
        var content: Content
        var motion: Motion
        var time: Float
        var copyCount: Int
        var sorting: Sorting
        var projection: Projection
        var colorEncoding: ColorEncoding
    }

    /// The part that needs the AR session to run again when it changes.
    var sessionKey: SessionKey {
        SessionKey(isOcclusionOn: isOcclusionOn, occlusionSource: occlusionSource, isShadowOn: isShadowOn, isPersonOcclusionOn: isPersonOcclusionOn)
    }

    struct SessionKey: Equatable {
        var isOcclusionOn: Bool
        var occlusionSource: OcclusionSource
        var isShadowOn: Bool
        var isPersonOcclusionOn: Bool
    }

    /// One line for the log, the CSV header and the capture metadata, with the switches that `framework` uses.
    func summary(for framework: Framework) -> String {
        let shared = "content=\(content.rawValue) motion=\(motion) t=\(time) occlusion=\(isOcclusionOn) shadow=\(isShadowOn) "
            + "person=\(isPersonOcclusionOn) grain=\(isGrainOn) cameraHidden=\(isCameraImageHidden)"
        guard framework != .metal else {
            return "\(shared) occlusionSource=\(occlusionSource) occlusionBiasM=\(occlusionBiasM) lightMatching=\(isLightMatchingOn) "
                + "shadowShape=\(shadowShape) quality=\(splatQuality) renderScale=\(renderScale.rawValue) fps=\(frameRate.rawValue)"
        }
        return "\(shared) copies=\(copyCount) sorting=\(sorting) projection=\(projection) color=\(colorEncoding) "
            + "motionBlur=\(isMotionBlurOn)"
    }
}
