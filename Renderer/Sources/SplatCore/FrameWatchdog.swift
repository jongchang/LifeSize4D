/// Tells when the camera frames of an AR session have stopped while the app keeps drawing, and how hard to try to get them
/// back (issue #87).
///
/// On an iPhone the session three times delivered no new frame after a few switches between the RealityKit mode and the
/// Metal mode, with no interruption reported, and the screen stood still on the last camera image (2026-12-10). Running it
/// again with the same configuration never brought the frames back (16 tries in two runs); pausing it first did, within
/// 0.4 s, both times. A further try goes one step further. In all other recordings frames stopped only while ARKit reported
/// an interruption or while drawing paused, so those do not count.
public struct FrameWatchdog {
    /// Frames that do not change for this long, while drawing goes on, have stopped.
    public static let stallLimitS = 1.0
    /// Time given to the session after a try, before the next one.
    public static let retryIntervalS = 3.0
    /// A pause in drawing at least this long (the app left the screen) starts the count again.
    public static let drawingGapS = 0.5

    /// What to do to the session, from the lightest to the heaviest. The last one is repeated.
    public enum Step: Int, CaseIterable, Sendable {
        /// `pause`, then `run` with the same configuration.
        case pauseAndRun
        /// `run` with `resetTracking`: a new world, so the object has to be placed again.
        case restartTracking
    }

    public enum Event: Equatable, Sendable {
        /// Frames have stopped for `stalledS` seconds: do `step` now.
        case retry(Step, stalledS: Double)
        /// Frames came back after `step`.
        case recovered(after: Step)
    }

    private var lastTimestamp: Double?
    private var lastChange: Double?
    private var lastUpdate: Double?
    private var lastRetry: Double?
    /// The last step tried since the frames stopped.
    private var lastStep: Step?

    public init() {}

    /// Call once per drawn frame.
    /// - Parameters:
    ///   - clock: now, in seconds.
    ///   - frameTimestamp: timestamp of the session's current frame, nil before the first one.
    ///   - isInterrupted: ARKit reported an interruption that has not ended; frames stop then on purpose.
    /// - Returns: what to do or report now, if anything.
    public mutating func update(clock: Double, frameTimestamp: Double?, isInterrupted: Bool) -> Event? {
        defer { lastUpdate = clock }
        let isDrawingContinuous = lastUpdate.map { clock - $0 < Self.drawingGapS } ?? false
        guard let lastChange, frameTimestamp == lastTimestamp, isDrawingContinuous, !isInterrupted else {
            let recoveredStep = frameTimestamp != lastTimestamp && isDrawingContinuous && !isInterrupted ? lastStep : nil
            lastTimestamp = frameTimestamp
            self.lastChange = clock
            lastRetry = nil
            lastStep = nil
            return recoveredStep.map { .recovered(after: $0) }
        }
        guard clock - lastChange >= Self.stallLimitS else { return nil }
        if let lastRetry, clock - lastRetry < Self.retryIntervalS { return nil }
        let step = lastStep.map { Step(rawValue: $0.rawValue + 1) ?? $0 } ?? .pauseAndRun
        lastRetry = clock
        lastStep = step
        return .retry(step, stalledS: clock - lastChange)
    }
}
