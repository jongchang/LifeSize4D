import Foundation
import Metal

let millisecondsPerSecond = 1000.0

/// Hands a value that is not Sendable to Metal's completion thread.
struct UncheckedBox<Value>: @unchecked Sendable { let value: Value }

/// Counts command buffers in flight and keeps the last GPU time. Used from the main thread and Metal's completion thread.
final class GPUWork: @unchecked Sendable {
    private let name: String
    private let lock = NSLock()
    private var inFlightCount = 0
    private var gpuTimeMs: Double?
    private var hasLoggedError = false

    /// GPU time of the last finished command buffer.
    var lastGPUTimeMs: Double? { lock.withLock { gpuTimeMs } }

    /// `name` is used in the log.
    init(name: String) { self.name = name }

    /// Returns false when `limit` command buffers are already in flight.
    func begin(limit: Int) -> Bool {
        lock.withLock {
            guard inFlightCount < limit else { return false }
            inFlightCount += 1
            return true
        }
    }

    func cancel() { lock.withLock { inFlightCount -= 1 } }

    /// Call from the completed handler.
    func finish(_ commandBuffer: MTLCommandBuffer) {
        let isFirstError = lock.withLock {
            inFlightCount -= 1
            gpuTimeMs = (commandBuffer.gpuEndTime - commandBuffer.gpuStartTime) * millisecondsPerSecond
            guard commandBuffer.error != nil, !hasLoggedError else { return false }
            hasLoggedError = true
            return true
        }
        if isFirstError { AppLog.write("\(name) failed on the GPU: \(String(describing: commandBuffer.error))") }
    }
}
