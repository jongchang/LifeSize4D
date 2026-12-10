/// Tells when the camera frames of an AR session have stopped while the app keeps drawing (issue #87).
///
/// On an iPhone the session twice delivered no new frame after the RealityKit mode handed it to the Metal mode, with no
/// interruption reported, and the screen stood still on the last camera image (2026-12-10). In all other recordings frames
/// stopped only while ARKit reported an interruption or while drawing paused, so those do not count here.
public struct FrameWatchdog {
    /// Frames that do not change for this long, while drawing goes on, have stopped.
    public static let stallLimitS = 1.0
    /// Time given to the session after it was run again, before the next try.
    public static let retryIntervalS = 3.0
    /// A pause in drawing at least this long (the app left the screen) starts the count again.
    public static let drawingGapS = 0.5

    private var lastTimestamp: Double?
    private var lastChange: Double?
    private var lastUpdate: Double?
    private var lastRetry: Double?

    public init() {}

    /// Call once per drawn frame.
    /// - Parameters:
    ///   - clock: now, in seconds.
    ///   - frameTimestamp: timestamp of the session's current frame, nil before the first one.
    ///   - isInterrupted: ARKit reported an interruption that has not ended; frames stop then on purpose.
    /// - Returns: true when the session should be run again now.
    public mutating func update(clock: Double, frameTimestamp: Double?, isInterrupted: Bool) -> Bool {
        defer { lastUpdate = clock }
        let isDrawingContinuous = lastUpdate.map { clock - $0 < Self.drawingGapS } ?? false
        guard let lastChange, frameTimestamp == lastTimestamp, isDrawingContinuous, !isInterrupted else {
            lastTimestamp = frameTimestamp
            lastChange = clock
            return false
        }
        guard clock - lastChange >= Self.stallLimitS else { return false }
        if let lastRetry, clock - lastRetry < Self.retryIntervalS { return false }
        lastRetry = clock
        return true
    }

    /// Seconds since the frame last changed, 0 before the first update.
    public func stalledSeconds(at clock: Double) -> Double {
        lastChange.map { clock - $0 } ?? 0
    }
}
