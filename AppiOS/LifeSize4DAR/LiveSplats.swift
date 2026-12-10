import Metal
import QuartzCore
import RealityKit
import SplatCore

private let millisecondsPerSecond = 1000.0

/// Moves the splats of one entity: evaluates the asset at a new t on the GPU and hands the result to RealityKit, once per
/// scene update (issue #85, S2). `ARSettings.Motion` says how the result is handed over.
@MainActor final class LiveSplats {
    /// Updates the GPU has not finished yet. Above this an update is skipped instead of queued.
    private static let maximumUpdatesInFlight = 3

    /// CPU time of the last update on the main thread.
    private(set) var lastEncodeMs = 0.0
    private(set) var skippedUpdateCount = 0
    /// GPU time of the last finished evaluation.
    var lastGPUTimeMs: Double { status.lastGPUTimeMs }

    private let source: SplatSource
    private let settings: ARSettings
    private let entity: Entity
    private let buffers: SplatBuffers
    private let status = UpdateStatus()

    /// `buffers` are the ones `entity` already shows.
    init(source: SplatSource, settings: ARSettings, entity: Entity, buffers: SplatBuffers) {
        self.source = source
        self.settings = settings
        self.entity = entity
        self.buffers = buffers
    }

    /// Shows the asset at `time`. Returns without waiting for the GPU.
    func update(time: Float) throws {
        guard status.begin(limit: Self.maximumUpdatesInFlight) else {
            skippedUpdateCount += 1
            return
        }
        let start = CACurrentMediaTime()
        defer { lastEncodeMs = (CACurrentMediaTime() - start) * millisecondsPerSecond }
        guard let commandBuffer = source.updateQueue.makeCommandBuffer() else {
            status.cancel()
            throw SplatSource.SourceError.evaluationFailed
        }
        commandBuffer.label = "4D splat update"
        let status = status
        commandBuffer.addCompletedHandler { status.finish($0) }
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
    }
}

/// Counts updates in flight and keeps the last GPU time. Used from the main thread and Metal's completion thread.
private final class UpdateStatus: @unchecked Sendable {
    private let lock = NSLock()
    private var inFlightCount = 0
    private var gpuTimeMs = 0.0
    private var hasLoggedError = false

    var lastGPUTimeMs: Double { lock.withLock { gpuTimeMs } }

    /// Returns false when `limit` updates are already in flight.
    func begin(limit: Int) -> Bool {
        lock.withLock {
            guard inFlightCount < limit else { return false }
            inFlightCount += 1
            return true
        }
    }

    func cancel() { lock.withLock { inFlightCount -= 1 } }

    func finish(_ commandBuffer: MTLCommandBuffer) {
        let isFirstError = lock.withLock {
            inFlightCount -= 1
            gpuTimeMs = (commandBuffer.gpuEndTime - commandBuffer.gpuStartTime) * millisecondsPerSecond
            guard commandBuffer.error != nil, !hasLoggedError else { return false }
            hasLoggedError = true
            return true
        }
        if isFirstError { AppLog.write("splat update failed on the GPU: \(String(describing: commandBuffer.error))") }
    }
}
