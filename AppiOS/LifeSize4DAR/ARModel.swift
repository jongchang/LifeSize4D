import ARKit
import Observation
import os
import QuartzCore
import RealityKit
import SplatCore
import UIKit

/// State of the app: settings, the running stage, the splat entity, and what gets written to Documents.
@MainActor @Observable final class ARModel {
    /// Splat counts tried by `probeSplatLimit`.
    private static let probedSplatCounts = [100_000, 250_000, 500_000, 1_000_000, 2_000_000, 4_000_000]
    /// The probe holds each splat twice: in the arrays and in RealityKit's buffers.
    private static let probeCopiesInMemory = 2
    private static let bytesPerMegabyte = 1_048_576
    private static let millisecondsPerSecond = 1000.0
    private static let frameRateWindowS = 1.0
    private static let captureTimeout = Duration.seconds(5)
    /// How long ARKit may look for the old room after an interruption before it starts over.
    private static let relocalizationTimeout = Duration.seconds(10)

    /// The framework on screen. Nil for a moment while switching, so that two AR sessions never run together.
    private(set) var framework: ARSettings.Framework?
    var settings = ARSettings() {
        didSet { if settings != oldValue { applyChange(from: oldValue) } }
    }
    private(set) var message = ""
    private(set) var splatCount = 0
    private(set) var renderingStatus = "no event"
    private(set) var framesPerSecond = 0
    private(set) var isCapturing = false
    private(set) var isProbingSplatLimit = false

    @ObservationIgnored let captureStore = CaptureStore()
    /// One session for every framework: its world coordinates stay valid when the framework changes.
    @ObservationIgnored let session = ARSession()
    @ObservationIgnored private let sessionObserver = SessionObserver()
    @ObservationIgnored private var relocalizationTimer: Task<Void, Never>?
    /// Where the object stands in the world. Nil: on the next floor plane that ARKit finds.
    @ObservationIgnored private var standingTransform: simd_float4x4?
    /// False while ARKit starts or looks for the old room: its poses do not fit `standingTransform` then.
    private var isWorldKnown: Bool {
        switch session.currentFrame?.camera.trackingState {
        case nil, .notAvailable, .limited(.initializing), .limited(.relocalizing): return false
        default: return true
        }
    }
    @ObservationIgnored private(set) var stage: (any ARStage)?
    @ObservationIgnored private let tracking = SpatialTrackingSession()
    @ObservationIgnored private var isTrackingRunning = false
    @ObservationIgnored private var penguin: SplatSource?
    @ObservationIgnored private var sortTest: SplatSource?
    @ObservationIgnored private var extraEntity: Entity?
    @ObservationIgnored private var liveSplats: LiveSplats?
    @ObservationIgnored private var sortMarker: SortMarker?
    @ObservationIgnored private var playback = Playback()
    /// The t asked for: the slider while still, the clock while moving.
    @ObservationIgnored private var requestedTime: Float = 0
    /// The t of the splats last handed to the renderer (issue #94). Our renderer draws `requestedTime` in the same frame;
    /// RealityKit shows the update once the GPU has written it, and an update skipped for want of a GPU slot leaves this
    /// behind `requestedTime`. The sort marker, the frame CSV (`t`) and captures follow it.
    @ObservationIgnored private var submittedTime: Float = 0
    @ObservationIgnored private var recorder: FrameRecorder?
    /// Clock and scene time step of the Metal frame being encoded: its CSV row is written once it is encoded.
    @ObservationIgnored private var metalFrameStart: (clock: CFTimeInterval, deltaTime: TimeInterval)?
    @ObservationIgnored private var pendingCaptureName: String?
    @ObservationIgnored private var frameTimes: [CFTimeInterval] = []
    /// Runs the session again when its frames stop while the app draws (`FrameWatchdog`).
    @ObservationIgnored private var frameWatchdog = FrameWatchdog()

    // MARK: - Life cycle

    func start() {
        guard framework == nil, stage == nil else { return }
        UIApplication.shared.isIdleTimerDisabled = true
        AppLog.write("launch \(AppFiles.buildDescription)")
        AppLog.write(ARSettings.supportSummary)
        session.delegate = sessionObserver
        sessionObserver.onWorldRestart = { [weak self] in self?.worldRestarted() }
        sessionObserver.onRelocalizing = { [weak self] in self?.limitRelocalization() }
        do {
            let penguin = try SplatSource.penguin()
            self.penguin = penguin
            playback = Playback(meta: penguin.meta)
            sortTest = try SplatSource.sortTest()
        } catch {
            report("assets failed to load: \(error)")
        }
        framework = .realityView
    }

    /// Takes the current framework off the screen first, then shows the other one.
    func switchFramework(to next: ARSettings.Framework) async {
        guard let current = framework, current != next else { return }
        recorder?.finish()
        recorder = nil
        captureStore.cancelCapture()
        pendingCaptureName = nil     // a capture that already left finishes without touching the next one
        isCapturing = false
        framework = nil
        if isTrackingRunning {
            await tracking.stop()
            isTrackingRunning = false
        }
        stage = nil
        framework = next
    }

    /// Called when a RealityKit view is created. Returns the stage it must add to its scene.
    func makeStage(framework: ARSettings.Framework) -> RealityKitStage {
        let stage = RealityKitStage(framework: framework)
        begin(stage)
        return stage
    }

    /// Called when the Metal view is created. Returns the stage that draws into it, or nil when Metal setup fails.
    func makeMetalStage() -> MetalStage? {
        do {
            let stage = try MetalStage(session: session, captureStore: captureStore)
            stage.onFrame = { [weak self] in self?.sceneUpdated(deltaTime: $0) }
            stage.onEncoded = { [weak self] in self?.metalFrameEncoded($0) }
            stage.onDrawCall = { [weak self] in self?.restartStoppedFrames(clock: $0) }
            begin(stage)
            return stage
        } catch {
            report("Metal renderer failed to start: \(error)")
            return nil
        }
    }

    private func begin(_ stage: any ARStage) {
        self.stage = stage
        renderingStatus = stage.framework == .metal ? "own renderer" : "no event"
        frameTimes = []
        frameWatchdog = FrameWatchdog()
        AppLog.write("framework \(stage.framework.rawValue) | \(settings.summary(for: stage.framework))")
        rebuildContent()
        startRecording()
    }

    /// Runs (or re-runs) the AR session of `stage` with the current settings.
    func runSession(of stage: any ARStage) async {
        let configuration = settings.makeConfiguration()
        session.run(configuration)
        AppLog.write("session run: mesh=\(configuration.sceneReconstruction == .mesh) "
                     + "depth=\(configuration.frameSemantics.contains(.smoothedSceneDepth)) "
                     + "people=\(configuration.frameSemantics.contains(.personSegmentationWithDepth)) "
                     + "environment=\(configuration.environmentTexturing == .automatic)")
        guard stage.framework == .realityView else { return }
        var sceneUnderstanding: Set<SpatialTrackingSession.Configuration.SceneUnderstandingCapability> = []
        if settings.isOcclusionOn { sceneUnderstanding.insert(.occlusion) }
        if settings.isShadowOn { sceneUnderstanding.insert(.shadow) }
        isTrackingRunning = true
        let unavailable = await tracking.run(.init(tracking: [.camera, .plane], sceneUnderstanding: sceneUnderstanding,
                                                   camera: .back),
                                             session: session, arConfiguration: configuration)
        let isUnavailableEmpty = unavailable.map { $0.anchor.isEmpty && $0.sceneUnderstanding.isEmpty } ?? true
        AppLog.write("tracking session: occlusion=\(settings.isOcclusionOn) shadow=\(settings.isShadowOn) "
                     + (isUnavailableEmpty ? "all available" : "unavailable \(String(describing: unavailable))"))
    }

    // MARK: - Actions

    func place() {
        guard isWorldKnown else {
            report("ARKit is looking for the room: move the phone slowly around the old place")
            return
        }
        guard let point = session.floorPointInView(isLevelSurfaceAllowed: true), let frame = session.currentFrame else {
            report("no floor or table found yet: point the phone at one and move it slowly")
            return
        }
        stand(at: point)
        let eye = frame.camera.transform.position
        let distance = simd_length(SIMD2(point.x - eye.x, point.z - eye.z))
        let isOnFloor = frame.floorCenter != nil
        report("placed \(String(format: "%.1f", distance)) m away" + (isOnFloor ? "" : " on the surface in view: no floor found"))
        AppLog.write("placed at \(point) on \(isOnFloor ? "the floor" : "a level surface without a floor plane"), eye \(eye)")
    }

    func returnToFloorPlane() { standingTransform = nil }

    /// Stands the object at `point`, facing the camera.
    private func stand(at point: SIMD3<Float>) {
        guard let camera = session.currentFrame?.camera.transform else { return }
        standingTransform = .standing(at: point, facing: camera.position)
    }

    private func worldRestarted() {
        relocalizationTimer?.cancel()
        standingTransform = nil
        report("AR tracking started over: place the object again")
    }

    /// Tries to get the session's frames back when they have stopped, one step further each time (`FrameWatchdog`). The
    /// first step keeps the world and the standing point; the last one starts a new world. RealityView mode is left out:
    /// there `SpatialTrackingSession` runs the session.
    private func restartStoppedFrames(clock: CFTimeInterval) {
        guard let framework, framework != .realityView else { return }
        let event = frameWatchdog.update(clock: clock, frameTimestamp: session.currentFrame?.timestamp,
                                         isInterrupted: sessionObserver.isInterrupted)
        switch event {
        case nil:
            return
        case .recovered(let step):
            AppLog.write("AR frames came back after \(step)")
        case .retry(let step, let stalledS):
            AppLog.write("AR frames stopped for \(String(format: "%.1f", stalledS)) s without an interruption: \(step)")
            let configuration = settings.makeConfiguration()
            switch step {
            case .pauseAndRun:
                sessionObserver.expectOwnRestart()
                session.pause()
                session.run(configuration)
            case .restartTracking:
                session.run(configuration, options: [.resetTracking, .removeExistingAnchors])
                worldRestarted()
            }
        }
    }

    /// Starts over when ARKit does not find the old room in time.
    private func limitRelocalization() {
        relocalizationTimer?.cancel()
        relocalizationTimer = Task {
            try? await Task.sleep(for: Self.relocalizationTimeout)
            guard !Task.isCancelled, framework != nil, case .limited(.relocalizing) = session.currentFrame?.camera.trackingState else {
                return
            }
            session.run(settings.makeConfiguration(), options: [.resetTracking, .removeExistingAnchors])
            worldRestarted()
        }
    }

    func capture() {
        guard !isCapturing, let framework else { return }
        let name = "capture-\(AppFiles.stamp())"
        var conditions = frameDescription()
        conditions["device"] = AppFiles.deviceDescription
        conditions["framework"] = framework.rawValue
        conditions["settings"] = settings.summary(for: framework)
        conditions["splats"] = splatCount
        let conditionsJSON = Self.json(conditions)
        captureStore.requestCapture(name: name) { [weak self] description in
            var all = description
            all["conditions"] = (try? JSONSerialization.jsonObject(with: conditionsJSON)) ?? [:]
            let errors = description["errors"] as? [String] ?? []
            let result = Result { try Self.json(all).write(to: AppFiles.documents.appendingPathComponent("\(name).json")) }
                .flatMap { errors.isEmpty ? .success(()) : .failure(CaptureError(reasons: errors)) }
            Task { @MainActor in self?.finishCapture(name: name, result: result) }
        }
        pendingCaptureName = name
        isCapturing = true
        Task {
            try? await Task.sleep(for: Self.captureTimeout)
            guard pendingCaptureName == name, captureStore.cancelCapture() else { return }
            pendingCaptureName = nil
            isCapturing = false
            report("capture timed out: no frame was taken")
        }
    }

    /// Finds where RealityKit refuses a splat resource. Nothing is drawn. The arrays are made off the main thread, and the
    /// probe stops before a step that needs more memory than the app has left (`os_proc_available_memory`).
    func probeSplatLimit() async {
        guard !isProbingSplatLimit else { return }
        isProbingSplatLimit = true
        defer { isProbingSplatLimit = false }
        for count in Self.probedSplatCounts {
            let neededBytes = count * SplatArrays.bytesPerSplat * Self.probeCopiesInMemory
            let availableBytes = os_proc_available_memory()     // 0 where the app has no memory limit
            if availableBytes > 0, neededBytes >= availableBytes {
                report("splat limit: stopped before \(count): needs about \(neededBytes / Self.bytesPerMegabyte) MB, "
                       + "\(availableBytes / Self.bytesPerMegabyte) MB left")
                return
            }
            report("splat limit: trying \(count)")
            let start = CACurrentMediaTime()
            let arrays = await Task.detached(priority: .userInitiated) { SplatArrays.probe(count: count) }.value
            do {
                _ = try SplatBuffers(arrays).makeComponent(settings: settings)
                let elapsedMs = Int((CACurrentMediaTime() - start) * Self.millisecondsPerSecond)
                AppLog.write("splat limit: \(count) accepted in \(elapsedMs) ms, "
                             + "\(os_proc_available_memory() / Self.bytesPerMegabyte) MB left")
            } catch {
                report("splat limit: \(count) refused: \(error)")
                return
            }
        }
        report("splat limit: all accepted up to \(Self.probedSplatCounts.last ?? 0)")
    }

    // MARK: - Events from the framework views

    func renderingChanged(_ event: GaussianSplatEvents.RenderingChanged) {
        renderingStatus = "\(event.renderingStatus)\(event.isRenderingLimited ? ", limited" : "")"
        AppLog.write("RenderingChanged \(renderingStatus)")
    }

    /// Called on every RealityKit scene update and before every Metal frame.
    func sceneUpdated(deltaTime: TimeInterval) {
        let now = CACurrentMediaTime()
        frameTimes.append(now)
        if let first = frameTimes.first, now - first >= Self.frameRateWindowS {
            framesPerSecond = Int((Double(frameTimes.count - 1) / (now - first)).rounded())
            frameTimes = [now]
        }
        // Metal calls it on every draw call instead (`MetalStage.onDrawCall`), also when there is no AR frame.
        if !(stage is MetalStage) { restartStoppedFrames(clock: now) }
        let isWorldKnown = isWorldKnown
        if standingTransform == nil, isWorldKnown, let point = session.floorPointInView() {
            stand(at: point)
            AppLog.write("standing on the floor at \(point)")
        }
        stage?.standingTransform = isWorldKnown ? standingTransform : nil
        updateMotion(clock: now)
        if stage is MetalStage {
            metalFrameStart = (now, deltaTime)      // the row follows in `metalFrameEncoded`, with this frame's costs
        } else {
            recordFrame(clock: now, deltaTime: deltaTime, costs: liveSplats?.costs ?? FrameCosts(),
                        finished: liveSplats?.takeFinishedGPUTimes() ?? [])
        }
    }

    /// Called after our renderer encoded the frame that `sceneUpdated` began.
    private func metalFrameEncoded(_ costs: FrameCosts) {
        guard let start = metalFrameStart, let stage = stage as? MetalStage else { return }
        metalFrameStart = nil
        recordFrame(clock: start.clock, deltaTime: start.deltaTime, costs: costs, finished: stage.takeFinishedGPUTimes())
    }

    /// Writes the CSV row of this frame. `costs` are this frame's own; `finished` are the GPU times that came in since the
    /// last row, which go into the rows of the frames that submitted them (issue #94).
    private func recordFrame(clock: CFTimeInterval, deltaTime: TimeInterval, costs: FrameCosts, finished: [GPUWork.Finished]) {
        guard let recorder else { return }
        recorder.append(clock: clock, sceneDeltaTime: deltaTime, frame: session.currentFrame, time: submittedTime,
                        requestedTime: requestedTime, splatCount: splatCount, renderingStatus: renderingStatus, costs: costs)
        recorder.addGPUTimes(finished)
    }

    // MARK: - Private

    private func applyChange(from old: ARSettings) {
        if let framework { AppLog.write("settings | \(settings.summary(for: framework))") }
        (stage as? MetalStage)?.settings = settings
        if settings.resourceKey != old.resourceKey || settings.isShadowOn != old.isShadowOn { rebuildContent() }
        startRecording()
    }

    /// Shows new splats for the current settings.
    private func rebuildContent() {
        liveSplats = nil        // first: no update may run while the content or the framework changes
        sortMarker = nil
        extraEntity?.removeFromParent()
        extraEntity = nil
        // Motion always starts at t = 0 going forward, so that runs can be compared.
        if settings.motion != .still { playback = Playback(mode: playback.mode, durationS: playback.durationS) }
        requestedTime = settings.motion == .still ? settings.time : 0
        submittedTime = requestedTime
        splatCount = 0
        if let stage = stage as? RealityKitStage { rebuildContent(of: stage) }
        if let stage = stage as? MetalStage { rebuildContent(of: stage) }
    }

    private func rebuildContent(of stage: MetalStage) {
        let source = settings.content == .penguin ? penguin : settings.content == .sortTest ? sortTest : nil
        stage.settings = settings
        do {
            try stage.show(source)
            splatCount = source?.asset.count ?? 0
        } catch {
            report("splat buffers failed: \(error)")
        }
    }

    /// The log lines tell how far it got if the app ever stops here.
    private func rebuildContent(of stage: RealityKitStage) {
        AppLog.write("rebuild: old content stopped")

        let splats = stage.splatEntity
        let isLinear = settings.colorEncoding.isLinear
        do {
            let source = showExtras(on: stage)
            guard source != nil || settings.content == .colorChart else { throw SplatSource.SourceError.assetMissing }
            let copyCount = settings.motion == .still && settings.content == .penguin ? settings.copyCount : 1
            let buffers = try SplatBuffers(source?.makeArrays(time: submittedTime, copyCount: copyCount, isLinear: isLinear)
                                           ?? ColorChart.makeArrays(isLinear: isLinear))
            AppLog.write("rebuild: buffers filled")
            splats.transform = source.map { Transform(matrix: $0.groundedTransform) } ?? .identity
            splats.components.set(try buffers.makeComponent(settings: settings))
            splats.components.set(GroundingShadowComponent(castsShadow: settings.isShadowOn))
            if let source, settings.motion != .still {
                liveSplats = LiveSplats(source: source, settings: settings, entity: splats, buffers: buffers, time: submittedTime)
            }
            splatCount = buffers.count
            AppLog.write("rebuild: done, splats \(buffers.count)")
        } catch {
            splats.components.remove(GaussianSplatComponent.self)
            report("splat resource failed: \(error)")
        }
    }

    /// Adds the meshes that go with the content (sort marker, color references). Returns the 4D source of the content,
    /// or nil when it has none.
    private func showExtras(on stage: RealityKitStage) -> SplatSource? {
        let extra: Entity?
        let source: SplatSource?
        switch settings.content {
        case .penguin:
            (extra, source) = (nil, penguin)
        case .sortTest:
            let marker = SortMarker()
            sortMarker = marker
            (extra, source) = (marker.entity, sortTest)
        case .colorChart:
            (extra, source) = (ColorChart.makeReferences(), nil)
        }
        if let extra { stage.standingPoint.addChild(extra) }
        extraEntity = extra
        return source
    }

    /// Advances the 4D clock and the splats, and points the sort marker at the nearer patch of the splats handed over.
    private func updateMotion(clock: CFTimeInterval) {
        if let stage = stage as? MetalStage {
            if settings.motion != .still { requestedTime = playback.advance(to: clock) }
            stage.time = requestedTime      // drawn in this frame (`MetalStage.draw(in:)`)
            submittedTime = requestedTime
        }
        if let liveSplats {
            requestedTime = playback.advance(to: clock)
            do {
                try liveSplats.update(time: requestedTime)
            } catch {
                self.liveSplats = nil
                report("splat update failed, motion stopped: \(error)")
            }
            submittedTime = liveSplats.submittedTime
        }
        if let sortMarker, let stage = stage as? RealityKitStage, let camera = session.currentFrame?.camera.transform {
            let eye = stage.standingPoint.convert(position: camera.position, from: nil)
            sortMarker.update(eye: eye, time: submittedTime)
        }
    }

    /// Starts a new frame CSV. Called for every change, so that one file has one set of conditions.
    private func startRecording() {
        recorder?.finish()
        recorder = framework.map { FrameRecorder(header: "\(AppFiles.buildDescription) | \($0.rawValue) | \(settings.summary(for: $0))") }
    }

    /// Only the capture still waited for changes the state; one that finishes after a framework switch is only logged.
    private func finishCapture(name: String, result: Result<Void, Error>) {
        let outcome: String
        switch result {
        case .success: outcome = "saved \(name)"
        case .failure(let error): outcome = "capture \(name) failed: \(error)"
        }
        guard pendingCaptureName == name else {
            AppLog.write("\(outcome) (after it was given up)")
            return
        }
        pendingCaptureName = nil
        isCapturing = false
        report(outcome)
    }

    private func report(_ text: String) {
        message = text
        AppLog.write(text)
    }

    /// Camera pose and light of the latest AR frame. The captured frame is drawn a little later, so compare pixels with
    /// this pose only when the phone stands still. A Metal capture also has the exact values ("drawn").
    private func frameDescription() -> [String: Any] {
        guard let frame = session.currentFrame else { return [:] }
        let intrinsics = frame.camera.intrinsics
        var description: [String: Any] = [
            "t": submittedTime,
            "requestedT": requestedTime,
            "arTimestamp": frame.timestamp,
            "cameraTransform": frame.camera.transform.values,
            "cameraIntrinsics": (0..<3).flatMap { column in (0..<3).map { intrinsics[column][$0] } },
            "imageResolution": [frame.camera.imageResolution.width, frame.camera.imageResolution.height],
        ]
        if let standingTransform { description["standingPoint"] = standingTransform.values }
        if let light = frame.lightEstimate {
            description["ambientIntensity"] = light.ambientIntensity
            description["ambientColorTemperature"] = light.ambientColorTemperature
        }
        return description
    }

    nonisolated private static func json(_ object: [String: Any]) -> Data {
        // Checked first: JSONSerialization raises an exception, not a Swift error, for values such as NaN.
        guard JSONSerialization.isValidJSONObject(object) else { return Data("{}".utf8) }
        return (try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])) ?? Data("{}".utf8)
    }
}
