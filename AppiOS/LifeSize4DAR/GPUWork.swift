import Foundation
import Metal

let millisecondsPerSecond = 1000.0

/// Hands a value that is not Sendable to Metal's completion thread.
struct UncheckedBox<Value>: @unchecked Sendable { let value: Value }

/// Counts command buffers in flight, numbers them, and keeps their GPU times until the frame log takes them (issue #94).
/// Used from the main thread and Metal's completion thread.
final class GPUWork: @unchecked Sendable {
    /// A command buffer that finished: its number from `begin(limit:)` and its GPU time, nil when it failed.
    struct Finished {
        let submission: UInt64
        let gpuMs: Double?
    }

    /// GPU times kept for `takeFinished()`. Older ones are dropped when nobody takes them.
    private static let maximumFinishedCount = 64
    /// Numbers are unique in the app run, so a GPU time never meets a row of another stage or file.
    private static let numbers = SubmissionNumbers()

    private let name: String
    private let lock = NSLock()
    private var inFlightCount = 0
    private var finished: [Finished] = []
    private var hasLoggedError = false

    /// `name` is used in the log.
    init(name: String) { self.name = name }

    /// Returns the number of a new command buffer, or nil when `limit` command buffers are already in flight.
    func begin(limit: Int) -> UInt64? {
        let isFree = lock.withLock {
            guard inFlightCount < limit else { return false }
            inFlightCount += 1
            return true
        }
        return isFree ? Self.numbers.next() : nil
    }

    /// Gives back the slot of a `begin(limit:)` whose command buffer was never made.
    func cancel() { lock.withLock { inFlightCount -= 1 } }

    /// Call from the completed handler of the command buffer numbered `submission`.
    func finish(_ submission: UInt64, _ commandBuffer: MTLCommandBuffer) {
        let isFailed = commandBuffer.error != nil
        let gpuMs = isFailed ? nil : (commandBuffer.gpuEndTime - commandBuffer.gpuStartTime) * millisecondsPerSecond
        let isFirstError = lock.withLock {
            inFlightCount -= 1
            finished.append(Finished(submission: submission, gpuMs: gpuMs))
            if finished.count > Self.maximumFinishedCount { finished.removeFirst(finished.count - Self.maximumFinishedCount) }
            guard isFailed, !hasLoggedError else { return false }
            hasLoggedError = true
            return true
        }
        if isFirstError { AppLog.write("\(name) failed on the GPU: \(String(describing: commandBuffer.error))") }
    }

    /// The command buffers that finished since the last call, in the order they finished.
    func takeFinished() -> [Finished] {
        lock.withLock {
            let taken = finished
            finished = []
            return taken
        }
    }
}

/// Hands out 1, 2, 3, ... from any thread.
private final class SubmissionNumbers: @unchecked Sendable {
    private let lock = NSLock()
    private var last: UInt64 = 0

    func next() -> UInt64 {
        lock.withLock {
            last += 1
            return last
        }
    }
}
