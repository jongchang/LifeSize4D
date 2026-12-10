import ARKit
import MetalKit
import SplatCore

/// M: our own Metal renderer over the camera image (issue #87). One command buffer per frame: 4D evaluation, camera image
/// with LiDAR depth, contact shadow, splats. The CPU sorts the splats from the camera position of the same AR frame.
@MainActor final class MetalStage: NSObject, ARStage, MTKViewDelegate {
    static let rendererConfiguration = SplatRenderer.Configuration(colorFormat: .bgra8Unorm_srgb, depthFormat: .depth32Float,
                                                                   viewCount: 1)
    private static let nearM: Float = 0.1
    /// People farther behind the middle of the object than this are behind all of it.
    private static let objectDepthM: Float = 0.5
    /// ARKit wants a far plane; `SplatMath.reverseZProjection(imageOf:near:)` drops it again.
    private static let unusedFarM: CGFloat = 100

    let framework = ARSettings.Framework.metal
    var standingTransform: simd_float4x4?
    var settings = ARSettings()
    /// 4D time of the next frame.
    var time: Float = 0
    /// Called before every frame with the seconds since the last one.
    var onFrame: ((TimeInterval) -> Void)?
    /// Called after every frame that `onFrame` began, with what that frame cost and the command buffer it submitted.
    /// Empty when the frame was not drawn to the end (issue #94).
    var onEncoded: ((FrameCosts) -> Void)?
    /// Called on every draw call with the clock, also when no AR frame or no GPU slot is there and nothing is drawn, so
    /// that stopped frames are noticed even before the first one (`FrameWatchdog`).
    var onDrawCall: ((CFTimeInterval) -> Void)?

    private let session: ARSession
    private let queue: MTLCommandQueue
    private let splats: SplatRenderer
    private let extras: SceneExtrasRenderer
    /// Built the first time the splat-shaped shadow is chosen (issue #88 T5).
    private var shadowMap: SplatShadowMap?
    /// The map could not be made: the round shadow is drawn instead.
    private var isShadowMapBroken = false
    /// The quality failure of the last frame that was logged, so it is written once each time it starts.
    private var loggedQualityFailure: String?
    private let background: CameraBackground
    private let textures: CameraTextures
    private let captureStore: CaptureStore
    private let gpuWork = GPUWork(name: "Metal frame")
    /// Reference: what ARKit's documentation calls neutral light.
    private var light = AmbientLightEstimator(fixedReference: AmbientLightReading(intensity: 1000, colorTemperatureK: 6500),
                                              exposureEVRange: -3...1)
    private var source: SplatSource?
    private var lastClock: CFTimeInterval?

    init(session: ARSession, captureStore: CaptureStore) throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            throw SplatSource.SourceError.metalUnavailable
        }
        self.session = session
        self.queue = queue
        self.captureStore = captureStore
        splats = try SplatRenderer(device: device, configuration: Self.rendererConfiguration)
        extras = try SceneExtrasRenderer(splatRenderer: splats)
        background = try CameraBackground(device: device, configuration: Self.rendererConfiguration)
        textures = try CameraTextures(device: device)
        super.init()
    }

    /// Draws `source` from the next frame on; nil draws the camera image only.
    func show(_ source: SplatSource?) throws {
        guard source !== self.source else { return }
        self.source = source
        try splats.setObjects(source.map { [SplatObject(asset: $0.asset, solidOpacity: true)] } ?? [])
    }

    // MARK: - MTKViewDelegate

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        AppLog.write("Metal view \(Int(size.width))x\(Int(size.height)) px")
    }

    func draw(in view: MTKView) {
        let clock = CACurrentMediaTime()
        onDrawCall?(clock)
        guard let submission = gpuWork.begin(limit: SplatRenderer.maxFramesInFlight) else { return }
        guard let frame = session.currentFrame, let commandBuffer = queue.makeCommandBuffer() else {
            gpuWork.cancel()
            return
        }
        onFrame?(clock - (lastClock ?? clock))
        lastClock = clock

        commandBuffer.label = "Metal AR frame"
        let gpuWork = gpuWork
        commandBuffer.addCompletedHandler { gpuWork.finish(submission, $0) }
        // Committed in every case, so that the count of frames in flight stays right.
        defer { commandBuffer.commit() }
        // Only a frame drawn to the end gets its GPU time: part of a frame would read as a cheap frame.
        var costs = encode(frame, in: view, commandBuffer: commandBuffer)
        costs?.submission = .frame(submission)
        onEncoded?(costs ?? FrameCosts())
    }

    /// GPU times of the frames that finished since the last call.
    func takeFinishedGPUTimes() -> [GPUWork.Finished] { gpuWork.takeFinished() }

    // MARK: - Drawing

    /// Returns what the frame cost, or nil when it was not drawn to the end.
    private func encode(_ frame: ARFrame, in view: MTKView, commandBuffer: MTLCommandBuffer) -> FrameCosts? {
        let start = CACurrentMediaTime()
        let viewportSize = view.drawableSize
        guard viewportSize.width > 0, viewportSize.height > 0,
              let input = textures.makeInput(frame: frame, viewportSize: viewportSize, commandBuffer: commandBuffer) else {
            return nil
        }
        let isCapturing = captureStore.isPending
        // A drawable that can be copied may cost more, so only while a capture is pending.
        if view.framebufferOnly == isCapturing { view.framebufferOnly = !isCapturing }

        followLight(of: frame)
        let camera = viewUniforms(camera: frame.camera, viewportSize: viewportSize)
        let splatFrame = prepareSplats(eyeWorld: frame.camera.transform.position, commandBuffer: commandBuffer)
        if let splatFrame { splats.updateViews([camera], frame: splatFrame) }
        let splatShadow = splatFrame.flatMap { encodeSplatShadowMap(frame: $0, commandBuffer: commandBuffer) }

        let waitStart = CACurrentMediaTime()
        guard let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable else { return nil }
        let waitTime = CACurrentMediaTime() - waitStart
        // The camera image covers every pixel, so nothing has to be loaded or cleared.
        pass.colorAttachments[0].loadAction = .dontCare
        pass.depthAttachment.loadAction = .dontCare
        pass.depthAttachment.storeAction = isCapturing ? .store : .dontCare
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        encoder.label = "Camera, shadow, splats"
        background.isImageHidden = settings.isCameraImageHidden
        background.occlusionBiasM = settings.occlusionBiasM
        background.encode(input, encoder: encoder, near: Self.nearM)
        if let splatFrame {
            if settings.isOcclusionOn, settings.occlusionSource == .mesh {
                extras.occluderBiasM = settings.occlusionBiasM
                extras.encodeOccluders(frame.anchors.compactMap { ($0 as? ARMeshAnchor)?.occluder }, encoder: encoder, frame: splatFrame)
            }
            if let splatShadow {
                extras.encodeSplatShadow(splatShadow.map, center: splatShadow.center, encoder: encoder, frame: splatFrame)
            } else {
                extras.encodeDecals(contactShadows(frame: splatFrame), encoder: encoder, frame: splatFrame)
            }
            splats.encodeDraw(encoder: encoder, frame: splatFrame, writeDepth: isCapturing || input.people != nil)
            if settings.isGrainOn, let noise = frame.cameraGrainTexture {
                background.encodeGrain(input, noise: noise, intensity: frame.cameraGrainIntensity,
                                       offset: .random(in: 0..<1), encoder: encoder)
            }
            let centroid = SIMD4(splatFrame.objectCentroidsWorld.first ?? .zero, 1)
            background.encodePeople(input, encoder: encoder, near: Self.nearM,
                                    farthestM: Self.objectDepthM - (camera.viewMatrix * centroid).z)
        }
        encoder.endEncoding()
        logQualityFailure()
        // Without a splat frame the renderer's value is of an earlier frame.
        let appliedQuality = splatFrame == nil ? nil : splats.appliedQuality
        if isCapturing, let depth = pass.depthAttachment.texture {
            let drawn = drawnDescription(frame: frame, camera: camera, appliedQuality: appliedQuality)
            captureStore.captureIfDue(commandBuffer: commandBuffer, color: drawable.texture, depth: depth,
                                      projection: camera.projectionMatrix, drawn: drawn, grain: frame.cameraGrainTexture)
        }
        commandBuffer.present(drawable)
        return FrameCosts(frameEncodeMs: (CACurrentMediaTime() - start - waitTime) * millisecondsPerSecond,
                          sortMs: splatFrame?.sortMilliseconds, appliedQuality: appliedQuality)
    }

    /// The visionOS app's method (issue #15) with the phone's light estimate and a fixed reference: with the first room as
    /// the reference, an object placed in the dark kept its full brightness.
    private func followLight(of frame: ARFrame) {
        guard settings.isLightMatchingOn else {
            light.reset()
            return
        }
        guard let estimate = frame.lightEstimate,
              let reading = AmbientLightReading(intensity: Float(estimate.ambientIntensity),
                                                colorTemperatureK: Float(estimate.ambientColorTemperature)) else { return }
        light.add(reading, time: frame.timestamp)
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
        splats.quality = settings.splatQuality
        splats.updateObject(0, model: standingTransform * source.groundedTransform, time: time,
                            colorAdjustment: light.correction.applied(toExposureEV: 0, temperature: 0, saturation: 1))
        return splats.prepareFrame(commandBuffer: commandBuffer, eyeWorld: eyeWorld)
    }

    /// The visionOS app's contact shadow: under the center of the splats, on the floor the object stands on.
    private func contactShadows(frame: SplatRenderer.Frame) -> [FloorDecal] {
        guard settings.isShadowOn, let radius = source?.shadowRadiusM, let floorY = standingTransform?.position.y,
              let centroid = frame.objectCentroidsWorld.first else { return [] }
        return [.contactShadow(center: SIMD3(centroid.x, floorY, centroid.z), radius: radius)]
    }

    /// Issue #88 T5: fills the splat shadow map before the frame's pass when the splat-shaped shadow is on. Returns the map
    /// and the floor point it is centered on, or nil for the round contact shadow (or none).
    private func encodeSplatShadowMap(frame: SplatRenderer.Frame,
                                      commandBuffer: MTLCommandBuffer) -> (map: SplatShadowMap, center: SIMD3<Float>)? {
        guard settings.isShadowOn, settings.shadowShape == .splats, !isShadowMapBroken,
              let floorY = standingTransform?.position.y, let centroid = frame.objectCentroidsWorld.first else { return nil }
        if shadowMap == nil {
            do {
                shadowMap = try SplatShadowMap(splatRenderer: splats)
            } catch {
                AppLog.write("splat shadow map failed, drawing the round shadow: \(error)")
                isShadowMapBroken = true
                return nil
            }
        }
        guard let shadowMap,
              shadowMap.encode(commandBuffer: commandBuffer, frame: frame, center: SIMD2(centroid.x, centroid.z), floorY: floorY)
        else { return nil }
        return (shadowMap, SIMD3(centroid.x, floorY, centroid.z))
    }

    /// Logs a quality failure when it starts: again each time a combination that failed is chosen again (issue #94).
    private func logQualityFailure() {
        let failure = splats.qualityFailure
        guard failure != loggedQualityFailure else { return }
        loggedQualityFailure = failure
        if let failure { AppLog.write("quality \(splats.quality) failed, drawing without it: \(failure)") }
    }

    /// Exactly what the captured frame was drawn with. `appliedQuality`: the quality options of its splats, nil when none
    /// were drawn; the chosen ones are in the settings of the conditions.
    private func drawnDescription(frame: ARFrame, camera: ViewUniforms, appliedQuality: SplatQuality?) -> [String: Any] {
        var description: [String: Any] = ["t": time, "arTimestamp": frame.timestamp, "viewMatrix": camera.viewMatrix.values,
                                          "lightEV": light.correction.exposureEV, "lightTemperature": light.correction.temperature,
                                          "cameraGrainIntensity": frame.cameraGrainIntensity]
        if let standingTransform, let source {
            description["model"] = (standingTransform * source.groundedTransform).values
        }
        if let appliedQuality { description["appliedQuality"] = appliedQuality.description }
        return description
    }
}

private extension ARMeshAnchor {
    var occluder: OccluderMesh {
        let (vertices, faces) = (geometry.vertices, geometry.faces)
        return OccluderMesh(vertexBuffer: vertices.buffer, vertexOffset: vertices.offset, vertexStride: vertices.stride,
                            indexBuffer: faces.buffer, indexCount: faces.count * faces.indexCountPerPrimitive,
                            indexType: faces.bytesPerIndex == MemoryLayout<UInt32>.size ? .uint32 : .uint16, transform: transform)
    }
}
