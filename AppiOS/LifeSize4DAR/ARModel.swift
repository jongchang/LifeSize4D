import ARKit
import Observation
import os
import QuartzCore
import RealityKit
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
    private(set) var isRecording = false
    private(set) var isProbingSplatLimit = false

    @ObservationIgnored let captureStore = CaptureStore()
    @ObservationIgnored private(set) var stage: ARStage?
    @ObservationIgnored private let tracking = SpatialTrackingSession()
    @ObservationIgnored private var isTrackingRunning = false
    @ObservationIgnored private var penguin: PenguinSource?
    @ObservationIgnored private var contentEntity: Entity?
    @ObservationIgnored private var recorder: FrameRecorder?
    @ObservationIgnored private var pendingCaptureName: String?
    @ObservationIgnored private var frameTimes: [CFTimeInterval] = []

    // MARK: - Life cycle

    func start() {
        guard framework == nil, stage == nil else { return }
        UIApplication.shared.isIdleTimerDisabled = true
        AppLog.write("launch \(AppFiles.deviceDescription)")
        AppLog.write(ARStage.supportSummary)
        do { penguin = try PenguinSource() } catch { report("penguin failed to load: \(error)") }
        framework = .realityView
    }

    /// Stops the current AR session first, then shows the other framework.
    func switchFramework(to next: ARSettings.Framework) async {
        guard let current = framework, current != next else { return }
        stopRecording()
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

    func toggleRecording() {
        if isRecording {
            stopRecording()
        } else if let framework {
            let recorder = FrameRecorder(header: "\(AppFiles.deviceDescription) | \(framework.rawValue) | \(settings.summary)")
            self.recorder = recorder
            isRecording = true
            report("recording \(recorder.fileName)")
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
                _ = try arrays.makeComponent(settings: settings)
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
        guard let recorder, let stage else { return }
        recorder.append(clock: now, sceneDeltaTime: deltaTime, frame: stage.session.currentFrame, time: settings.time,
                        splatCount: splatCount, renderingStatus: renderingStatus)
    }

    // MARK: - Private

    private func applyChange(from old: ARSettings) {
        AppLog.write("settings | \(settings.summary)")
        if settings.resourceKey != old.resourceKey || settings.isShadowOn != old.isShadowOn { rebuildContent() }
        if isRecording { stopRecording() }      // one CSV = one set of conditions
    }

    /// Makes a new splat entity for the current settings and puts it on the standing point.
    private func rebuildContent() {
        guard let stage else { return }
        contentEntity?.removeFromParent()
        contentEntity = nil
        splatCount = 0
        let content = Entity()
        let splats = Entity()
        content.addChild(splats)
        let isLinear = settings.colorEncoding.isLinear
        do {
            let arrays: SplatArrays
            switch settings.content {
            case .penguin:
                guard let penguin else { return }
                arrays = try penguin.makeArrays(time: settings.time, copyCount: settings.copyCount, isLinear: isLinear)
                splats.transform = Transform(matrix: penguin.groundedTransform)
            case .colorChart:
                arrays = ColorChart.makeArrays(isLinear: isLinear)
                content.addChild(ColorChart.makeReferences())
            }
            splats.components.set(try arrays.makeComponent(settings: settings))
            splats.components.set(GroundingShadowComponent(castsShadow: settings.isShadowOn))
            splatCount = arrays.count
            AppLog.write("splats \(arrays.count)")
        } catch {
            report("splat resource failed: \(error)")
        }
        stage.standingPoint.addChild(content)
        contentEntity = content
    }

    private func stopRecording() {
        guard let recorder else { return }
        recorder.finish()
        self.recorder = nil
        isRecording = false
        report("saved \(recorder.fileName)")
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
