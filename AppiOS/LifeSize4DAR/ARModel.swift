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
    @ObservationIgnored private(set) var stage: ARStage?
    @ObservationIgnored private let tracking = SpatialTrackingSession()
    @ObservationIgnored private var isTrackingRunning = false
    @ObservationIgnored private var penguin: SplatSource?
    @ObservationIgnored private var sortTest: SplatSource?
    @ObservationIgnored private var extraEntity: Entity?
    @ObservationIgnored private var liveSplats: LiveSplats?
    @ObservationIgnored private var sortMarker: SortMarker?
    @ObservationIgnored private var playback = Playback()
    /// The t on screen: the slider while still, the clock while moving.
    @ObservationIgnored private var shownTime: Float = 0
    @ObservationIgnored private var recorder: FrameRecorder?
    @ObservationIgnored private var pendingCaptureName: String?
    @ObservationIgnored private var frameTimes: [CFTimeInterval] = []

    // MARK: - Life cycle

    func start() {
        guard framework == nil, stage == nil else { return }
        UIApplication.shared.isIdleTimerDisabled = true
        AppLog.write("launch \(AppFiles.buildDescription)")
        AppLog.write(ARStage.supportSummary)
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

    /// Stops the current AR session first, then shows the other framework.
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
        stage?.session.pause()
        stage = nil
        framework = next
    }

    /// Called when a framework view is created. Returns the stage it must add to its scene.
    func makeStage(framework: ARSettings.Framework, session: ARSession) -> ARStage {
        let stage = ARStage(framework: framework, session: session)
        self.stage = stage
        renderingStatus = "no event"
        frameTimes = []
        AppLog.write("framework \(framework.rawValue) | \(settings.summary)")
        rebuildContent()
        startRecording()
        return stage
    }

    /// Runs (or re-runs) the AR session of `stage` with the current settings.
    func runSession(of stage: ARStage) async {
        let configuration = ARStage.makeConfiguration(settings: settings)
        stage.session.run(configuration)
        guard stage.framework == .realityView else { return }
        var sceneUnderstanding: Set<SpatialTrackingSession.Configuration.SceneUnderstandingCapability> = []
        if settings.isOcclusionOn { sceneUnderstanding.insert(.occlusion) }
        if settings.isShadowOn { sceneUnderstanding.insert(.shadow) }
        isTrackingRunning = true
        let unavailable = await tracking.run(.init(tracking: [.camera, .plane], sceneUnderstanding: sceneUnderstanding,
                                                   camera: .back),
                                             session: stage.session, arConfiguration: configuration)
        let isUnavailableEmpty = unavailable.map { $0.anchor.isEmpty && $0.sceneUnderstanding.isEmpty } ?? true
        AppLog.write("tracking session: occlusion=\(settings.isOcclusionOn) shadow=\(settings.isShadowOn) "
                     + (isUnavailableEmpty ? "all available" : "unavailable \(String(describing: unavailable))"))
    }

    // MARK: - Actions

    func place() {
        guard let stage else { return }
        if let point = stage.placeAtScreenCenter() {
            report("placed at \(point)")
        } else {
            report("no floor in the middle of the screen")
        }
    }

    func returnToFloorAnchor() {
        stage?.returnToFloorAnchor()
        report("back on the floor anchor")
    }

    func capture() {
        guard !isCapturing, let framework else { return }
        let name = "capture-\(AppFiles.stamp())"
        var conditions = frameDescription()
        conditions["device"] = AppFiles.deviceDescription
        conditions["framework"] = framework.rawValue
        conditions["settings"] = settings.summary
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
            report("capture timed out: RealityKit did not run the post-process step")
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

    /// Called on every scene update.
    func sceneUpdated(deltaTime: TimeInterval) {
        let now = CACurrentMediaTime()
        frameTimes.append(now)
        if let first = frameTimes.first, now - first >= Self.frameRateWindowS {
            framesPerSecond = Int((Double(frameTimes.count - 1) / (now - first)).rounded())
            frameTimes = [now]
        }
        updateMotion(clock: now)
        guard let recorder, let stage else { return }
        recorder.append(clock: now, sceneDeltaTime: deltaTime, frame: stage.session.currentFrame, time: shownTime,
                        splatCount: splatCount, renderingStatus: renderingStatus, liveSplats: liveSplats)
    }

    // MARK: - Private

    private func applyChange(from old: ARSettings) {
        AppLog.write("settings | \(settings.summary)")
        if settings.resourceKey != old.resourceKey || settings.isShadowOn != old.isShadowOn { rebuildContent() }
        startRecording()
    }

    /// Shows new splats for the current settings. The log lines tell how far it got if the app ever stops here.
    private func rebuildContent() {
        guard let stage else { return }
        liveSplats = nil        // first: no update may run while the content changes
        sortMarker = nil
        extraEntity?.removeFromParent()
        extraEntity = nil
        // Motion always starts at t = 0 going forward, so that runs can be compared.
        if settings.motion != .still { playback = Playback(mode: playback.mode, durationS: playback.durationS) }
        shownTime = settings.motion == .still ? settings.time : 0
        splatCount = 0
        AppLog.write("rebuild: old content stopped")

        let splats = stage.splatEntity
        let isLinear = settings.colorEncoding.isLinear
        do {
            let source = showExtras(on: stage)
            guard source != nil || settings.content == .colorChart else { throw SplatSource.SourceError.assetMissing }
            let copyCount = settings.motion == .still && settings.content == .penguin ? settings.copyCount : 1
            let buffers = try SplatBuffers(source?.makeArrays(time: shownTime, copyCount: copyCount, isLinear: isLinear)
                                           ?? ColorChart.makeArrays(isLinear: isLinear))
            AppLog.write("rebuild: buffers filled")
            splats.transform = source.map { Transform(matrix: $0.groundedTransform) } ?? .identity
            splats.components.set(try buffers.makeComponent(settings: settings))
            splats.components.set(GroundingShadowComponent(castsShadow: settings.isShadowOn))
            if let source, settings.motion != .still {
                liveSplats = LiveSplats(source: source, settings: settings, entity: splats, buffers: buffers)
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
    private func showExtras(on stage: ARStage) -> SplatSource? {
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

    /// Advances the 4D clock and the splats, and points the sort marker at the nearer patch.
    private func updateMotion(clock: CFTimeInterval) {
        if let liveSplats {
            shownTime = playback.advance(to: clock)
            do {
                try liveSplats.update(time: shownTime)
            } catch {
                self.liveSplats = nil
                report("splat update failed, motion stopped: \(error)")
            }
        }
        if let sortMarker, let stage, let camera = stage.session.currentFrame?.camera.transform.columns.3 {
            let eye = stage.standingPoint.convert(position: SIMD3(camera.x, camera.y, camera.z), from: nil)
            sortMarker.update(eye: eye, time: shownTime)
        }
    }

    /// Starts a new frame CSV. Called for every change, so that one file has one set of conditions.
    private func startRecording() {
        recorder?.finish()
        recorder = framework.map { FrameRecorder(header: "\(AppFiles.buildDescription) | \($0.rawValue) | \(settings.summary)") }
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

    /// Camera pose and light of the latest AR frame. RealityKit may draw a frame next to it, so compare pixels with
    /// this pose only when the phone stands still.
    private func frameDescription() -> [String: Any] {
        guard let frame = stage?.session.currentFrame, let stage else { return [:] }
        func values(_ matrix: simd_float4x4) -> [Float] { (0..<4).flatMap { column in (0..<4).map { matrix[column][$0] } } }
        let intrinsics = frame.camera.intrinsics
        var description: [String: Any] = [
            "t": shownTime,
            "arTimestamp": frame.timestamp,
            "cameraTransform": values(frame.camera.transform),
            "cameraIntrinsics": (0..<3).flatMap { column in (0..<3).map { intrinsics[column][$0] } },
            "imageResolution": [frame.camera.imageResolution.width, frame.camera.imageResolution.height],
            "standingPoint": values(stage.standingPoint.transformMatrix(relativeTo: nil)),
        ]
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
