import ARKit
import MetalKit
import SplatCore

/// M: our own Metal renderer over the camera image (issue #87). One command buffer per frame: 4D evaluation, camera image
/// with LiDAR depth, contact shadow, splats. The CPU sorts the splats from the camera position of the same AR frame.
@MainActor final class MetalStage: NSObject, ARStage, MTKViewDelegate {
    static let rendererConfiguration = SplatRenderer.Configuration(colorFormat: .bgra8Unorm_srgb, depthFormat: .depth32Float,
                                                                   viewCount: 1)
    private static let nearM: Float = 0.1
    /// ARKit wants a far plane; `SplatMath.reverseZProjection(imageOf:near:)` drops it again.
    private static let unusedFarM: CGFloat = 100

    let framework = ARSettings.Framework.metal
    let session = ARSession()
    private(set) var standingTransform: simd_float4x4?
    var settings = ARSettings()
    /// 4D time of the next frame.
    var time: Float = 0
    /// Costs of the last frame.
    private(set) var costs = FrameCosts()
    /// Called before every frame with the seconds since the last one.
    var onFrame: ((TimeInterval) -> Void)?

    private let queue: MTLCommandQueue
    private let splats: SplatRenderer
    private let extras: SceneExtrasRenderer
    private let background: CameraBackground
    private let textures: CameraTextures
    private let captureStore: CaptureStore
    private let gpuWork = GPUWork(name: "Metal frame")
    private let sessionLogger = SessionLogger()
    private var source: SplatSource?
    private var lastClock: CFTimeInterval?

    init(captureStore: CaptureStore) throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            throw SplatSource.SourceError.metalUnavailable
        }
        self.queue = queue
        self.captureStore = captureStore
        splats = try SplatRenderer(device: device, configuration: Self.rendererConfiguration)
        extras = try SceneExtrasRenderer(splatRenderer: splats)
        background = try CameraBackground(device: device, configuration: Self.rendererConfiguration)
        textures = try CameraTextures(device: device)
        super.init()
        session.delegate = sessionLogger
    }

    /// Draws `source` from the next frame on; nil draws the camera image only.
    func show(_ source: SplatSource?) throws {
        guard source !== self.source else { return }
        self.source = source
        try splats.setObjects(source.map { [SplatObject(asset: $0.asset, solidOpacity: true)] } ?? [])
    }

    // MARK: - Placement

    func place(at transform: simd_float4x4) { standingTransform = transform }

    func returnToFloorAnchor() { standingTransform = nil }

    /// Stands the object in the middle of the first floor plane, facing the camera. It stays there when the plane grows.
    private func standOnFloor(of frame: ARFrame) {
        let floor = frame.anchors.lazy.compactMap { $0 as? ARPlaneAnchor }.first {
            $0.classification == .floor && $0.planeExtent.width >= minimumFloorBoundsM.x
                && $0.planeExtent.height >= minimumFloorBoundsM.y
        }
        guard let floor else { return }
        let center = floor.transform * SIMD4(floor.center, 1)
        place(at: .standing(at: SIMD3(center.x, center.y, center.z), facing: frame.camera.transform.position))
        AppLog.write("standing on a floor plane at \(center)")
    }

    // MARK: - MTKViewDelegate

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        AppLog.write("Metal view \(Int(size.width))x\(Int(size.height)) px")
    }

    func draw(in view: MTKView) {
        guard gpuWork.begin(limit: SplatRenderer.maxFramesInFlight) else { return }
        guard let frame = session.currentFrame, let commandBuffer = queue.makeCommandBuffer() else {
            gpuWork.cancel()
            return
        }
        let clock = CACurrentMediaTime()
        onFrame?(clock - (lastClock ?? clock))
        lastClock = clock

        commandBuffer.label = "Metal AR frame"
        let gpuWork = gpuWork
        commandBuffer.addCompletedHandler { gpuWork.finish($0) }
        // Committed in every case, so that the count of frames in flight stays right.
        defer { commandBuffer.commit() }
        if standingTransform == nil { standOnFloor(of: frame) }
        encode(frame, in: view, commandBuffer: commandBuffer)
    }

    // MARK: - Drawing

    private func encode(_ frame: ARFrame, in view: MTKView, commandBuffer: MTLCommandBuffer) {
        let start = CACurrentMediaTime()
        let viewportSize = view.drawableSize
        guard viewportSize.width > 0, viewportSize.height > 0,
              let input = textures.makeInput(frame: frame, viewportSize: viewportSize, commandBuffer: commandBuffer) else { return }
        let isCapturing = captureStore.isPending
        // A drawable that can be copied may cost more, so only while a capture is pending.
        if view.framebufferOnly == isCapturing { view.framebufferOnly = !isCapturing }

        let camera = viewUniforms(camera: frame.camera, viewportSize: viewportSize)
        let splatFrame = prepareSplats(eyeWorld: frame.camera.transform.position, commandBuffer: commandBuffer)
        if let splatFrame { splats.updateViews([camera], frame: splatFrame) }

        let waitStart = CACurrentMediaTime()
        guard let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable else { return }
        let waitTime = CACurrentMediaTime() - waitStart
        // The camera image covers every pixel, so nothing has to be loaded or cleared.
        pass.colorAttachments[0].loadAction = .dontCare
        pass.depthAttachment.loadAction = .dontCare
        pass.depthAttachment.storeAction = isCapturing ? .store : .dontCare
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.label = "Camera, shadow, splats"
        background.isImageHidden = settings.isCameraImageHidden
        background.occlusionBiasM = settings.occlusionBiasM
        background.encode(input, encoder: encoder, near: Self.nearM)
        if let splatFrame {
            extras.encodeDecals(contactShadows(frame: splatFrame), encoder: encoder, frame: splatFrame)
            splats.encodeDraw(encoder: encoder, frame: splatFrame, writeDepth: isCapturing)
        }
        encoder.endEncoding()
        if isCapturing, let depth = pass.depthAttachment.texture {
            captureStore.captureIfDue(commandBuffer: commandBuffer, color: drawable.texture, depth: depth,
                                      projection: camera.projectionMatrix, drawn: drawnDescription(frame: frame, camera: camera))
        }
        commandBuffer.present(drawable)
        costs = FrameCosts(frameEncodeMs: (CACurrentMediaTime() - start - waitTime) * millisecondsPerSecond,
                           sortMs: splatFrame?.sortMilliseconds, frameGPUMs: gpuWork.lastGPUTimeMs)
    }

    private func viewUniforms(camera: ARCamera, viewportSize: CGSize) -> ViewUniforms {
        let angle = CameraTextures.portraitAngle
        let projection = camera.projectionMatrix(viewRotationAngle: angle, viewportSize: viewportSize,
                                                 zNear: CGFloat(Self.nearM), zFar: Self.unusedFarM)
        return ViewUniforms(viewMatrix: camera.viewMatrix(viewRotationAngle: angle),
                            projectionMatrix: SplatMath.reverseZProjection(imageOf: projection, near: Self.nearM),
                            viewportSize: SIMD2(Float(viewportSize.width), Float(viewportSize.height)))
    }

    /// Nil when there is nothing to draw or no place to stand.
    private func prepareSplats(eyeWorld: SIMD3<Float>, commandBuffer: MTLCommandBuffer) -> SplatRenderer.Frame? {
        guard let source, let standingTransform else { return nil }
        splats.updateObject(0, model: standingTransform * source.groundedTransform, time: time)
        return splats.prepareFrame(commandBuffer: commandBuffer, eyeWorld: eyeWorld)
    }

    /// The visionOS app's contact shadow: under the center of the splats, on the floor the object stands on.
    private func contactShadows(frame: SplatRenderer.Frame) -> [FloorDecal] {
        guard settings.isShadowOn, let radius = source?.shadowRadiusM, let floorY = standingTransform?.position.y,
              let centroid = frame.objectCentroidsWorld.first else { return [] }
        return [.contactShadow(center: SIMD3(centroid.x, floorY, centroid.z), radius: radius)]
    }

    /// Exactly what the captured frame was drawn with.
    private func drawnDescription(frame: ARFrame, camera: ViewUniforms) -> [String: Any] {
        var description: [String: Any] = ["t": time, "arTimestamp": frame.timestamp, "viewMatrix": camera.viewMatrix.values]
        if let standingTransform, let source {
            description["model"] = (standingTransform * source.groundedTransform).values
        }
        return description
    }
}
