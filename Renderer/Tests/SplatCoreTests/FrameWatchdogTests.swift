import XCTest
@testable import SplatCore

/// Drawing at 30 fps, as the Metal mode did on the iPhone when the frames stopped (2026-12-10).
final class FrameWatchdogTests: XCTestCase {
    private let frameInterval = 1.0 / 30

    /// Runs `seconds` of drawing from `start` and returns the clocks at which the watchdog asked for a new run.
    private func draw(_ watchdog: inout FrameWatchdog, from start: Double, seconds: Double, isInterrupted: Bool = false,
                      timestamp: (Double) -> Double?) -> [Double] {
        var retries: [Double] = []
        var clock = start
        while clock < start + seconds {
            if watchdog.update(clock: clock, frameTimestamp: timestamp(clock), isInterrupted: isInterrupted) {
                retries.append(clock)
            }
            clock += frameInterval
        }
        return retries
    }

    func testFramesThatKeepComingNeverRetry() {
        var watchdog = FrameWatchdog()
        XCTAssertEqual(draw(&watchdog, from: 0, seconds: 10) { $0 }, [])
    }

    /// The freeze: the last frame of the RealityKit mode stays the current frame.
    func testStoppedFramesRetryAfterTheLimitAndThenSlowly() {
        var watchdog = FrameWatchdog()
        let retries = draw(&watchdog, from: 0, seconds: 7.5) { _ in 103_082.041 }
        XCTAssertEqual(retries.count, 3)
        XCTAssertEqual(retries[0], FrameWatchdog.stallLimitS, accuracy: frameInterval)
        XCTAssertEqual(retries[1] - retries[0], FrameWatchdog.retryIntervalS, accuracy: frameInterval)
    }

    func testNoFrameAtAllCountsAsStopped() {
        var watchdog = FrameWatchdog()
        XCTAssertEqual(draw(&watchdog, from: 0, seconds: 1.5) { _ in nil }.count, 1)
    }

    func testFramesResumingEndTheCount() {
        var watchdog = FrameWatchdog()
        _ = draw(&watchdog, from: 0, seconds: 0.9) { _ in 1 }
        XCTAssertEqual(draw(&watchdog, from: 0.9, seconds: 0.9) { $0 }, [])
    }

    func testInterruptionDoesNotRetry() {
        var watchdog = FrameWatchdog()
        XCTAssertEqual(draw(&watchdog, from: 0, seconds: 5, isInterrupted: true) { _ in 1 }, [])
    }

    /// Leaving the app pauses drawing: the time away does not count.
    func testPauseInDrawingStartsTheCountAgain() {
        var watchdog = FrameWatchdog()
        _ = draw(&watchdog, from: 0, seconds: 0.5) { _ in 1 }
        let retries = draw(&watchdog, from: 5, seconds: 1.5) { _ in 1 }
        XCTAssertEqual(retries.count, 1)
        XCTAssertEqual(retries[0], 5 + FrameWatchdog.stallLimitS, accuracy: frameInterval)
    }
}
