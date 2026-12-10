import Metal
import QuartzCore
import RealityKit
import SplatCore

/// Moves the splats of one entity: evaluates the asset at a new t on the GPU and hands the result to RealityKit, once per
/// scene update (issue #85, S2). `ARSettings.Motion` says how the result is handed over.
@MainActor final class LiveSplats {
    /// Updates the GPU has not finished yet. Above this an update is skipped instead of queued.
    private static let maximumUpdatesInFlight = 3

    /// What the last `update(time:)` cost: CPU time on the main thread and the command buffer it submitted, whose GPU time
    /// comes later (`takeFinishedGPUTimes()`). Neither when it was skipped.
    private(set) var costs = FrameCosts()
    /// The t of the splats last handed to RealityKit. They are on screen once that update's command buffer completes. An
    /// update skipped for want of a GPU slot leaves it behind the t that was asked for (issue #94).
    private(set) var submittedTime: Float

    private let source: SplatSource
    private let settings: ARSettings
    private let entity: Entity
    private let buffers: SplatBuffers
    private let gpuWork = GPUWork(name: "splat update")
    private var skippedUpdateCount = 0

    /// `buffers` are the ones `entity` already shows, filled at `time`.
    init(source: SplatSource, settings: ARSettings, entity: Entity, buffers: SplatBuffers, time: Float) {
        self.source = source
        submittedTime = time
        self.settings = settings
        self.entity = entity
        self.buffers = buffers
    }

    /// Shows the asset at `time`, or skips it when the GPU is behind (`submittedTime` then stays). Returns without waiting
    /// for the GPU.
    func update(time: Float) throws {
        guard let submission = gpuWork.begin(limit: Self.maximumUpdatesInFlight) else {
            skippedUpdateCount += 1
            costs = FrameCosts(skippedUpdateCount: skippedUpdateCount)
            return
        }
        costs = FrameCosts(skippedUpdateCount: skippedUpdateCount)
        let start = CACurrentMediaTime()
        // Declared before the commit below, so it runs after it: the CPU time includes the commit, as before issue #94.
        defer { costs.updateEncodeMs = (CACurrentMediaTime() - start) * millisecondsPerSecond }
        guard let commandBuffer = source.updateQueue.makeCommandBuffer() else {
            gpuWork.cancel()
            throw SplatSource.SourceError.evaluationFailed
        }
        commandBuffer.label = "4D splat update"
        let gpuWork = gpuWork
        commandBuffer.addCompletedHandler { gpuWork.finish(submission, $0) }
        // Committed in every case: RealityKit waits for this command buffer once `replace` was called with it.
        defer { commandBuffer.commit() }

        let target = settings.motion == .recreate ? try SplatBuffers(sameColorsAs: buffers) : buffers
        // The encoder before `replace`: the replacing buffers are uninitialized (RealityFoundation documentation) and
        // RealityKit shows them once this command buffer completes, so nothing may fail between the two. Apple's
        // `LowLevelTexture` example makes its encoder first in the same way.
        guard let encoder = commandBuffer.makeComputeCommandEncoder() else { throw SplatSource.SourceError.evaluationFailed }
        encoder.label = "export splat attributes"
        source.encode(encoder: encoder, time: time, outputs: target.replace(using: commandBuffer))
        encoder.endEncoding()
        switch settings.motion {
        case .still, .inPlace:
            break
        case .inPlaceAndSet:
            if let component = entity.components[GaussianSplatComponent.self] { entity.components.set(component) }
        case .recreate:
            entity.components.set(try target.makeComponent(settings: settings))
        }
        submittedTime = time
        costs.submission = .update(submission)
    }

    /// GPU times of the updates that finished since the last call.
    func takeFinishedGPUTimes() -> [GPUWork.Finished] { gpuWork.takeFinished() }
}
