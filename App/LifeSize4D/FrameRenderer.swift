import ARKit
import CompositorServices
import Foundation
import Metal
import SplatCore
import os
import simd

// Frame loop for the Compositor Services immersive space.
//
// The loop structure (query frame -> predict timing -> wait for the optimal input time -> query the
// device anchor at presentation time -> encodePresent) follows Apple's sample "Interacting with
// virtual content blended with passthrough" (Renderer.swift) and the synchronous render-thread
// variant in MetalSplatter's VisionSceneRenderer.swift (MIT). The drawing itself is SplatCore.

private let logger = Logger(subsystem: "LifeSize4D", category: "render")

/// Prints to stdout (visible with `xcrun simctl launch --console-pty` and in the Xcode console)
/// and to the unified log.
func appLog(_ message: String) {
    print("[LifeSize4D] \(message)")
    logger.info("\(message, privacy: .public)")
}

private extension LayerRenderer.Clock.Instant {
    /// Seconds since the clock epoch (same time base as ARKit timestamps).
    var seconds: TimeInterval {
        let d = LayerRenderer.Clock.Instant.epoch.duration(to: self)
        return TimeInterval(d.components.seconds) + TimeInterval(d.components.attoseconds) * 1e-18
    }
}

final class FrameRenderer: @unchecked Sendable {
    private let layerRenderer: LayerRenderer
    private let state: SharedRenderState
    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let splatRenderer: SplatRenderer
    private let extras: SceneExtrasRenderer
    /// Room-light readings from the environment probes (issue #15); applied while 'Auto (room light)' is on.
    private let roomLight: RoomLightTracker
    private let world: WorldSensing

    private let asset: SplatvAsset
    private let grounding: GroundingInfo
    private let realHeightM: Float
    private var playback: Playback

    /// Head pose the window's placement values (`SharedRenderState.placement`: distance, X/Z offsets, yaw) are
    /// relative to. Captured from the first head pose and again on "Place in front of me"
    /// (SharedRenderState.requestPlacement).
    /// TODO(opus): move/rotate with hands (G5, Packages/ScenePath FloorDrag / TwoHandTransform).
    private var placementAnchor: PlacementAnchor?
    /// Holds placement while head tracking is limited (issue #10, TrackingHold.swift).
    private var placementTracking = PlacementTrackingMonitor()
    private var reportRestoredPlacement: (@Sendable (FloorRegistrationLink.RestorePlacement) -> Void)?
    /// Last applied world placement and the source of its floor height.
    private var renderedPlacement = RenderedPlacement()
    private var renderedFloorSource: WorldSensing.FloorSource = .unknown
    private var floorRecovery = FloorRecovery()
    /// Renderer objects: the placed object (the window values) and the translucent ghost of the saved original
    /// (issue #9). The ghost always exists and has opacity 0 while it is off, so the switch never reallocates.
    private static let placedObjectIndex = 0
    private static let ghostObjectIndex = 1
    /// A placement change is logged once the values have stayed the same for this many frames (end of a slider
    /// drag); a switch between original and revision is logged on the frame it is shown.
    private static let placementLogSettleFrames = 30
    private var loggedPlacement: PlacementState?
    private var lastSeenPlacement: PlacementState?
    private var placementStableFrames = 0
    /// Stand-in for furniture so the occlusion path can be checked where there is no room mesh
    /// (simulator). Enabled with the environment variable LS4D_TEST_BOX=1.
    private var testBox: OccluderMesh?
    /// Where the test box stands: the placement without offsets and yaw edit, fixed when the object is
    /// (re)placed, so moving the object with the window can get it out from behind the box.
    private var testBoxPlacement: FloorPlacement?

    // Statistics for the log line.
    /// The log line is written every this many frames: 1 s at 90 Hz, 1.5 s at the simulator's 60 Hz.
    private static let statWindowFrames = 90
    private var frameCount = 0
    private var statFrames = 0
    private var statSortMs = 0.0
    private var statEncodeMs = 0.0
    private var lastPresentation: TimeInterval?
    private var statIntervals = FrameIntervalStats()
    /// The last reason an edge-depth pass was skipped that has its own log line (issue #50 review).
    private var loggedEdgeDepthSkipReason: SplatRenderer.EdgeDepthSkipReason?
    private let gpuLock = NSLock()
    private var statGpuMs = 0.0
    private var statGpuFrames = 0
    private var lastDrawCount = 0

    /// Per-frame CSV (LS4D_CSV=1), nil when off.
    private let recorder: FrameRecorder?
    /// Numbers the command buffers for the CSV and their labels.
    private var nextCommandBufferID = 0

    init(layerRenderer: LayerRenderer, state: SharedRenderState) throws {
        self.layerRenderer = layerRenderer
        self.state = state
        device = layerRenderer.device
        commandQueue = device.makeCommandQueue()!
        world = WorldSensing(device: device)

        let config = SplatRenderer.Configuration(colorFormat: layerRenderer.configuration.colorFormat,
                                                 depthFormat: layerRenderer.configuration.depthFormat,
                                                 viewCount: layerRenderer.properties.viewCount)
        splatRenderer = try SplatRenderer(device: device, configuration: config)
        splatRenderer.colorMode = .linear   // DESIGN.md section 4
        extras = try SceneExtrasRenderer(splatRenderer: splatRenderer)
        roomLight = try RoomLightTracker(splatRenderer: splatRenderer, state: state)
        world.onEnvironmentProbe = { [roomLight] anchor in roomLight.handle(anchor) }

        // TODO(opus): asset picker and multiple objects (G5). One bundled asset for now.
        guard let url = Bundle.main.url(forResource: "penguin_walk", withExtension: "splatv") else {
            throw CocoaError(.fileNoSuchFile)
        }
        asset = try SplatvAsset(url: url)
        let meta = Bundle.main.url(forResource: "penguin_walk.meta", withExtension: "json").flatMap(AssetMeta.load(url:))
        let axis = AxisConvention(meta: meta)
        grounding = GroundingInfo.compute(asset: asset, axis: axis,
                                          solidOpacity: asset.hasUniformTrbf && state.settings.solidTemporalOpacity)
        realHeightM = Float(meta?.realHeightM ?? 1.0)   // TODO: 1.0 m placeholder when the sidecar has no value
        playback = Playback(meta: meta)
        try splatRenderer.setObjects([SplatObject(asset: asset), SplatObject(asset: asset, opacity: 0)])

        let s = grounding.scale(realHeightM: realHeightM)
        appLog("asset \(asset.name): \(asset.count) splats (file has \(asset.sourceCount)), uniform trbf \(asset.hasUniformTrbf)")
        appLog(String(format: "grounding: fileHeight %.4f -> %.3f m (scale %.4f m/unit), grounding offset %.4f units = %.1f mm, "
                      + "floater margin %.1f mm, max foot lift %.1f mm", grounding.fileHeight, realHeightM, s, -grounding.lowestUp,
                      -grounding.lowestUp * s * 1000, (grounding.lowestUp - grounding.rawLowestUp) * s * 1000,
                      ((grounding.lowestUpPerStep.max() ?? grounding.lowestUp) - grounding.lowestUp) * s * 1000))
        appLog("layer: layout \(layerRenderer.configuration.layout) views \(layerRenderer.properties.viewCount) "
               + "color \(layerRenderer.configuration.colorFormat.rawValue) depth \(layerRenderer.configuration.depthFormat.rawValue) "
               + "foveation \(layerRenderer.configuration.isFoveationEnabled)")
        appLog("ARKit support: \(world.support)")

        let runInfo = FrameRunInfo(buildTime: FrameRecorder.buildTime(),
                                   isFoveationEnabled: layerRenderer.configuration.isFoveationEnabled,
                                   layout: Self.layoutName(layerRenderer.configuration.layout),
                                   viewCount: layerRenderer.properties.viewCount, assetName: asset.name,
                                   assetSplatCount: asset.count, osVersion: FrameRecorder.osVersion(),
                                   deviceModel: FrameRecorder.deviceModel())
        recorder = FrameRecorder.fromEnvironment(info: runInfo)
        publishEdgeDepthSupport()
    }

    private static func layoutName(_ layout: LayerRenderer.Layout) -> String {
        switch layout {
        case .dedicated: return "dedicated"
        case .shared: return "shared"
        case .layered: return "layered"
        @unknown default: return "rawValue \(layout.rawValue)"
        }
    }

    /// `builtIn` (what the wearer sees) or `capture` (recording, AirPlay). Before visionOS 26 there is one drawable.
    private static func targetName(_ drawable: LayerRenderer.Drawable) -> String {
        guard #available(visionOS 26.0, *) else { return "builtIn" }
        switch drawable.target {
        case .builtIn: return "builtIn"
        case .capture: return "capture"
        @unknown default: return "rawValue \(drawable.target.rawValue)"
        }
    }

    /// Starts ARKit and the render loop on a dedicated thread.
    func start() {
        Task {
            await world.start()
            if let error = world.runError { appLog("ARKit: \(error)") }
            let thread = Thread { [self] in renderLoop() }
            thread.name = "LifeSize4D render"
            thread.qualityOfService = .userInteractive
            thread.start()
        }
    }

    private func renderLoop() {
        while true {
            if layerRenderer.state == .invalidated {
                appLog("layer invalidated, render loop ends")
                state.placementTracking = PlacementTrackingStatus()   // the window must not show a stale state
                reportRestoredPlacement?(.interrupted)
                world.stop()
                return
            } else if layerRenderer.state == .paused {
                layerRenderer.waitUntilRunning()
                // The pause is not a frame interval: the first frame after it has none, like the first of a run.
                lastPresentation = nil
            } else {
                autoreleasepool { renderFrame() }
            }
        }
    }

    private func drawables(for frame: LayerRenderer.Frame) -> [LayerRenderer.Drawable] {
        if #available(visionOS 26.0, *) {
            return frame.queryDrawables()
        } else {
            return frame.queryDrawable().map { [$0] } ?? []
        }
    }

    /// " (re-placed)" after "Place in front of me" (also when it was held for tracking), as before issue #10.
    private static func placeLogSuffix(_ reason: PlacementHold.PlaceReason?) -> String {
        switch reason {
        case .requested: return " (re-placed)"
        case .heldRequest: return " (re-placed after tracking recovered)"
        case .first, nil: return ""
        }
    }

    /// Returns true when the placement line should be logged this frame: on (re)placement, when the shown variant
    /// changes (save or switch, logged on the frame it takes effect), or when edited values have settled.
    private func shouldLogPlacement(_ placement: PlacementState, reanchored: Bool) -> Bool {
        if placement == lastSeenPlacement {
            placementStableFrames += 1
        } else {
            lastSeenPlacement = placement
            placementStableFrames = 0
        }
        guard let logged = loggedPlacement else { return true }
        if reanchored || placement.variant != logged.variant { return true }
        return placement != logged && placementStableFrames >= Self.placementLogSettleFrames
    }

    private func renderFrame() {
        guard let frame = layerRenderer.queryNextFrame() else { return }
        let settings = state.settings

        frame.startUpdate()
        var appliedRenderQuality: Float?
        if #available(visionOS 26.0, *), layerRenderer.configuration.isFoveationEnabled {
            // The per-frame quality cannot exceed the configured maximum. Render quality is only valid with
            // foveation (see LayerConfiguration in LifeSize4DApp.swift).
            let maxQuality = layerRenderer.configuration.maxRenderQuality.rawValue
            let qualityValue = min(max(settings.renderQuality, 0), maxQuality)
            appliedRenderQuality = qualityValue
            let quality = LayerRenderer.RenderQuality(qualityValue)
            if layerRenderer.renderQuality != quality { layerRenderer.renderQuality = quality }
        }
        frame.endUpdate()

        guard let timing = frame.predictTiming() else { return }
        LayerRenderer.Clock().wait(until: timing.optimalInputTime)

        let drawables = drawables(for: frame)
        guard !drawables.isEmpty else { return }

        frame.startSubmission()
        let frameID = frameCount
        let presentation = drawables[0].frameTiming.presentationTime.seconds
        let intervalMs = lastPresentation.map { (presentation - $0) * 1000 }
        lastPresentation = presentation
        if let intervalMs { statIntervals.add(intervalMs) }
        let deviceAnchor = world.queryDeviceAnchor(atTimestamp: presentation)
        let headTransform = deviceAnchor?.originFromAnchorTransform ?? matrix_identity_float4x4
        let head = SIMD3(headTransform.columns.3.x, headTransform.columns.3.y, headTransform.columns.3.z)
        let csvSegment = recorder?.beginFrame(FrameRunConditions(isDepthPassEnabled: settings.splatDepthPass,
                                                                 renderQuality: appliedRenderQuality,
                                                                 isDepthCullEnabled: settings.isDepthCullEnabled))

        // Time: based on the presentation time, not the wall clock (DESIGN.md section 8).
        playback.isPaused = state.isPaused
        if let scrub = state.takeScrub() { playback.scrub(to: scrub) }
        let t = playback.advance(to: presentation)

        // Placement: the window values (distance, X/Z offsets, yaw) relative to the head pose captured at the
        // first valid pose or on request, on the floor. Only the placement changes here; playback is untouched.
        // Issue #10: only a fully tracked head pose places the object or sets the fake floor; a request made
        // while tracking is limited is held until it recovers.
        let tracking = placementTracking.step(deviceAnchor: deviceAnchor,
                                              isWorldTrackingSupported: world.support.worldTracking,
                                              requested: state.takePlacementRequest(), time: presentation, state: state)
        let sensedFloor = world.floorY(headPosition: tracking.tracking == .tracked ? head : nil)
        let canApplyPlacement = tracking.tracking.canAnchorPlacement
        var placement = state.placement
        var reanchored = false
        if tracking.placeReason != nil {
            let anchor = PlacementAnchor(headTransform: headTransform)
            placementAnchor = anchor
            reanchored = true
            if testBox == nil, ProcessInfo.processInfo.environment["LS4D_TEST_BOX"] == "1" {
                testBox = SceneExtrasRenderer.makeBox(device: device, min: SIMD3(0.05, 0, 0.25), max: SIMD3(0.6, 0.45, 0.45))
                appLog("test box occluder enabled (LS4D_TEST_BOX=1)")
            }
            testBoxPlacement = placement.pose.base.resolved(in: anchor)
        }
        // A layout anchor comes from world-space floor marks, so accepting it does not need head tracking.
        let restored = state.floorRegistration.takeAnchorRequest()
        if let restored {
            placementAnchor = restored.anchor
            placement = restored.placement
            reanchored = true
            reportRestoredPlacement = restored.reportPlacement
            if !canApplyPlacement { restored.reportPlacement(.waitingForTracking) }
            // A held "Place in front of me" is dropped (#39); one placed this same frame is overridden, and said so.
            placementTracking.acceptRestoredPlacement(state: state, overridesPlacement: tracking.placeReason != nil)
        }
        let floorDecision = floorRecovery.step(tracking: tracking.tracking, sensedY: sensedFloor.y,
                                               renderedY: renderedPlacement.floorY,
                                               hadDetectedFloor: renderedFloorSource == .planeDetection, time: presentation)
        if floorDecision == .deferLargeChange {
            appLog(String(format: "floor: deferring recovery height %.3f m (keeping %.3f m)",
                          sensedFloor.y, renderedPlacement.floorY))
        }
        let applyFloor = floorDecision == .accept
        let didResumePlacement = renderedPlacement.update(tracking: tracking.tracking, anchor: placementAnchor,
                                                           pose: placement.pose, ghostPose: placement.ghostPose,
                                                           floorY: applyFloor ? sensedFloor.y : renderedPlacement.floorY)
        if applyFloor { renderedFloorSource = sensedFloor.source }
        let floor = (y: renderedPlacement.floorY, source: renderedFloorSource)
        let place = renderedPlacement.object
        let ghostPlace = renderedPlacement.ghost
        // Keep the simulator's furniture and floor marks on the same height as the object during a hold.
        if let testBoxPlacement { testBox?.transform = testBoxPlacement.transform(floorY: floor.y) }
        if canApplyPlacement, placementAnchor != nil,
           shouldLogPlacement(placement, reanchored: reanchored || didResumePlacement) {
            loggedPlacement = placement
            let ghostText = ghostPlace.map { String(format: "(%.2f, %.2f) yaw %.1f°", $0.x, $0.z, $0.yawDegreesWrapped) }
            appLog(String(format: "placement: variant %@ | object (%.2f, %.2f, %.2f) yaw %.1f° | %@ | ghost %@ "
                          + "| head (%.2f, %.2f, %.2f) | floor y %.3f (%@) | deviceAnchor %@ | frame %d t %.3f paused %@%@",
                          placement.variantName, place.x, floor.y, place.z, place.yawDegreesWrapped,
                          placement.pose.logDescription, ghostText ?? "off", head.x, head.y, head.z, floor.y,
                          floor.source.rawValue, deviceAnchor.map { "tracked=\($0.isTracked)" } ?? "nil", frameCount, t,
                          playback.isPaused ? "true" : "false", Self.placeLogSuffix(tracking.placeReason)))
        }
        let floorMarkDecals = state.floorRegistration.publish(
            .init(headTransform: deviceAnchor?.originFromAnchorTransform, isTracked: tracking.tracking.canAnchorPlacement,
                  floorY: floor.y, floorSource: floor.source.rawValue, anchor: placementAnchor, placement: place, t: t,
                  assetName: asset.name, realHeightM: realHeightM))
        let grounded = grounding.groundedTransform(realHeightM: realHeightM)
        // Manual color, plus the room-light correction while 'Auto (room light)' is on (issue #15); the ghost uses
        // the same color.
        let colorAdjustment = settings.isAutoLightEnabled
            ? settings.colorAdjustment(adding: state.roomLightCorrection) : settings.colorAdjustment
        let solidOpacity = asset.hasUniformTrbf && settings.solidTemporalOpacity
        splatRenderer.updateObject(Self.placedObjectIndex, model: place.transform(floorY: floor.y) * grounded, time: t,
                                   solidOpacity: solidOpacity, colorAdjustment: colorAdjustment)
        // Same asset, t and color at the original placement, composited at PlacementComparison.ghostOpacity under
        // everything else (encodeTranslucentLayer below); opacity 0 = off (not evaluated, sorted or drawn).
        splatRenderer.updateObject(Self.ghostObjectIndex, model: ghostPlace.map { $0.transform(floorY: floor.y) * grounded },
                                   time: t, solidOpacity: solidOpacity, colorAdjustment: colorAdjustment,
                                   opacity: ghostPlace != nil ? PlacementComparison.ghostOpacity : 0)
        splatRenderer.lowPassPx2 = settings.lowPassPx2
        splatRenderer.depthAlphaThreshold = settings.depthAlphaThreshold
        splatRenderer.isDepthCullEnabled = settings.isDepthCullEnabled
        splatRenderer.isEdgeDepthEnabled = settings.isEdgeDepthEnabled
        extras.showOccluderWireframe = settings.showRoomMeshWireframe

        var occluders = settings.roomMeshOcclusion ? world.occluderMeshes() : []
        if settings.roomMeshOcclusion, let testBox {
            occluders.append(testBox)
            extras.occluderBiasM = world.support.sceneReconstruction ? 0.03 : 0
        }
        let layered = layerRenderer.configuration.layout == .layered
        // Per-frame CSV values, read only while recording.
        let trackingState = csvSegment != nil ? FrameRecorder.trackingStateName(deviceAnchor) : ""
        let thermalState = csvSegment != nil ? FrameRecorder.thermalStateName(ProcessInfo.processInfo.thermalState) : ""

        for (drawableIndex, drawable) in drawables.enumerated() {
            drawable.deviceAnchor = deviceAnchor
            // Layered (device): one pass, both eyes with vertex amplification.
            // Dedicated (one texture per view): one pass per view.
            let passes: [[Int]] = layered ? [Array(drawable.views.indices)] : drawable.views.indices.map { [$0] }
            guard let commandBuffer = commandQueue.makeCommandBuffer() else { continue }
            let commandBufferID = nextCommandBufferID
            nextCommandBufferID += 1
            commandBuffer.label = "LifeSize4D frame \(frameID) drawable \(drawableIndex)"
            var drawableSortMs = 0.0
            var drawableEncodeMs = 0.0
            var drawableSplatCount = 0
            for (passIndex, viewIndices) in passes.enumerated() {
                let encodeStart = DispatchTime.now().uptimeNanoseconds
                guard var splatFrame = splatRenderer.prepareFrame(commandBuffer: commandBuffer, eyeWorld: head) else { continue }
                lastDrawCount = splatFrame.drawCount
                drawableSplatCount = splatFrame.drawCount

                let views: [ViewUniforms] = viewIndices.map { i in
                    let view = drawable.views[i]
                    let viewMatrix = (headTransform * view.transform).inverse
                    let projection = drawable.computeProjection(convention: .rightUpBack, viewIndex: i)
                    // Logical (pre-foveation) size when a rasterization rate map is in use.
                    let rateMaps = drawable.rasterizationRateMaps
                    let size: SIMD2<Float>
                    if i < rateMaps.count {
                        size = SIMD2(Float(rateMaps[i].screenSize.width), Float(rateMaps[i].screenSize.height))
                    } else {
                        size = SIMD2(Float(view.textureMap.viewport.width), Float(view.textureMap.viewport.height))
                    }
                    return ViewUniforms(viewMatrix: viewMatrix, projectionMatrix: projection, viewportSize: size)
                }
                splatRenderer.updateViews(views, frame: splatFrame)

                let textureIndex = layered ? 0 : min(viewIndices[0], drawable.colorTextures.count - 1)
                let pass = MTLRenderPassDescriptor()
                pass.colorAttachments[0].texture = drawable.colorTextures[textureIndex]
                pass.colorAttachments[0].loadAction = .clear
                pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
                pass.colorAttachments[0].storeAction = .store
                pass.depthAttachment.texture = drawable.depthTextures[textureIndex]
                pass.depthAttachment.loadAction = .clear
                pass.depthAttachment.clearDepth = 0   // reverse-Z
                pass.depthAttachment.storeAction = .store
                let rateMaps = drawable.rasterizationRateMaps
                if !rateMaps.isEmpty { pass.rasterizationRateMap = rateMaps[min(textureIndex, rateMaps.count - 1)] }
                if layered { pass.renderTargetArrayLength = drawable.views.count }
                // Edge depth (issue #50): a memoryless stencil, shaped like the depth texture, marks what has depth.
                splatRenderer.configureEdgeDepth(pass: pass, frame: &splatFrame)
                logEdgeDepthSkip()

                guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { continue }
                encoder.label = "LifeSize4D pass \(passIndex)"
                let viewports = viewIndices.map { drawable.views[$0].textureMap.viewport }
                encoder.setViewports(viewports)
                if viewIndices.count > 1 {
                    var mappings = viewIndices.indices.map {
                        MTLVertexAmplificationViewMapping(viewportArrayIndexOffset: UInt32($0),
                                                          renderTargetArrayIndexOffset: UInt32(layered ? $0 : 0))
                    }
                    encoder.setVertexAmplificationCount(viewIndices.count, viewMappings: &mappings)
                }

                // DESIGN.md section 5: occluders -> translucent layer (ghost, issue #9) -> wireframe -> decals ->
                // splat color -> splat depth -> edge depth (issue #50). The layer must come before anything else writes
                // color, and edge depth after everything that writes color or depth.
                extras.encodeOccluders(occluders, encoder: encoder, frame: splatFrame)
                splatRenderer.encodeTranslucentLayer(encoder: encoder, frame: splatFrame)
                extras.encodeOccluderWireframe(occluders, encoder: encoder, frame: splatFrame)
                var decals: [FloorDecal] = []
                let showGrid = settings.showFloorGrid || floor.source != .planeDetection
                if showGrid {
                    decals.append(.debugGrid(center: SIMD3(place.x, floor.y, place.z)))
                }
                if settings.contactShadow, let centroid = splatFrame.objectCentroidsWorld.first {
                    let radius = max(grounding.footprintRMS * grounding.scale(realHeightM: realHeightM) * 2, 0.05)
                    decals.append(.contactShadow(center: SIMD3(centroid.x, floor.y, centroid.z), radius: radius))
                }
                decals.append(contentsOf: floorMarkDecals)
                extras.encodeDecals(decals, encoder: encoder, frame: splatFrame,
                                    shouldDrawUnderExistingColor: splatFrame.translucentLayerOpacity != nil)
                splatRenderer.encodeDraw(encoder: encoder, frame: splatFrame, writeDepth: settings.splatDepthPass)
                splatRenderer.encodeEdgeDepth(encoder: encoder, frame: splatFrame)
                encoder.endEncoding()

                drawableSortMs += splatFrame.sortMilliseconds
                drawableEncodeMs += Double(DispatchTime.now().uptimeNanoseconds - encodeStart) / 1e6 - splatFrame.sortMilliseconds
            }
            statSortMs += drawableSortMs
            statEncodeMs += drawableEncodeMs
            // GPU times are only known in the completion handler; the row carries its frameID there.
            let pendingSample = csvSegment.map { _ in
                FrameSample(frameID: frameID, drawableIndex: drawableIndex, target: Self.targetName(drawable),
                            commandBufferID: commandBufferID, intervalMs: intervalMs, sortMs: drawableSortMs,
                            encodeMs: drawableEncodeMs, splats: drawableSplatCount, trackingState: trackingState,
                            t: t, thermalState: thermalState)
            }
            commandBuffer.addCompletedHandler { [weak self] buffer in
                guard let self else { return }
                self.gpuLock.withLock {
                    self.statGpuMs += (buffer.gpuEndTime - buffer.gpuStartTime) * 1000
                    self.statGpuFrames += 1
                }
                if var sample = pendingSample, let csvSegment, let recorder = self.recorder {
                    if buffer.status == .completed, buffer.gpuEndTime > buffer.gpuStartTime {
                        sample.gpuStartS = buffer.gpuStartTime
                        sample.gpuEndS = buffer.gpuEndTime
                    }
                    recorder.append(sample, segment: csvSegment)
                }
            }
            drawable.encodePresent(commandBuffer: commandBuffer)
            commandBuffer.commit()
        }
        frame.endSubmission()
        if canApplyPlacement, let reportRestoredPlacement {
            self.reportRestoredPlacement = nil
            reportRestoredPlacement(restored == nil && tracking.placeReason != nil ? .placedInFront : .applied)
        }

        // Log every statWindowFrames frames. The interval mean divides by the intervals actually measured
        // (one fewer than the frames only in the first window).
        frameCount += 1
        statFrames += 1
        if statFrames >= Self.statWindowFrames {
            let n = Double(statFrames)
            let gpu: Double = gpuLock.withLock {
                defer { statGpuMs = 0; statGpuFrames = 0 }
                return statGpuFrames > 0 ? statGpuMs / Double(statGpuFrames) : 0
            }
            // Drawn / splats of the objects on screen (the placed object, plus the ghost while it is shown).
            let shownSplatCount = splatRenderer.objects.reduce(0) { $0 + ($1.isDrawn ? $1.asset.count : 0) }
            let line = String(format: "frame %d | interval avg %.2f ms max %.2f ms | cpu sort %.2f ms encode %.2f ms | gpu %.2f ms | "
                              + "splats %d/%d | t %.2f | floor %.3f (%@) planes %d meshes %d | head (%.2f, %.2f, %.2f) %@ | depthPass %@ "
                              + "| edgeDepth %@",
                              frameCount, statIntervals.meanMs, statIntervals.maxMs, statSortMs / n, statEncodeMs / n, gpu,
                              lastDrawCount, shownSplatCount, t, floor.y, floor.source.rawValue, world.floorPlaneCount,
                              world.meshAnchorCount, head.x, head.y, head.z,
                              deviceAnchor.map { $0.isTracked ? "tracked" : "untracked" } ?? "no-anchor",
                              settings.splatDepthPass ? (settings.isDepthCullEnabled ? "on, culled" : "on") : "off",
                              edgeDepthLogText(isEnabled: settings.isEdgeDepthEnabled))
            appLog(line)
            state.status = line
            publishEdgeDepthSupport()
            statFrames = 0; statSortMs = 0; statEncodeMs = 0; statIntervals.reset()
        }
    }

    /// Tells the window whether edge depth can run (issue #50) and logs when that changes. The renderer builds the
    /// edge-depth pipelines the first time edge depth is used, so a failure shows up only then.
    private func publishEdgeDepthSupport() {
        let isSupported = splatRenderer.isEdgeDepthSupported
        guard state.isEdgeDepthSupported != isSupported else { return }
        state.isEdgeDepthSupported = isSupported
        appLog(isSupported ? "edge depth: available"
               : "edge depth: not supported (\(splatRenderer.edgeDepthUnsupportedReason ?? "unknown")), drawing without it")
    }

    /// One log line when an enabled, supported edge-depth pass first draws without its fill for a given reason (for
    /// example the stencil allocation failed), so the device log tells the fallback from edge depth that ran.
    private func logEdgeDepthSkip() {
        guard let reason = splatRenderer.edgeDepthUsage.lastSkipReason, reason != loggedEdgeDepthSkipReason else { return }
        loggedEdgeDepthSkipReason = reason
        appLog("edge depth: pass skipped (\(reason.rawValue)), drawing it without the fill")
    }

    /// The `edgeDepth` field of the frame log line: unsupported, off, on, or on with the passes of this window that ran
    /// without the fill. Starts a new count and tells the window the latest skip reason (nil when none).
    private func edgeDepthLogText(isEnabled: Bool) -> String {
        let usage = splatRenderer.takeEdgeDepthUsage()
        state.edgeDepthSkipReason = usage.skippedPasses > 0 ? usage.lastSkipReason?.rawValue : nil
        guard splatRenderer.isEdgeDepthSupported else { return "unsupported" }
        guard isEnabled else { return "off" }
        guard usage.skippedPasses > 0, let reason = usage.lastSkipReason else { return "on" }
        return "on, skipped \(usage.skippedPasses)/\(usage.activePasses + usage.skippedPasses) passes (\(reason.rawValue))"
    }
}
