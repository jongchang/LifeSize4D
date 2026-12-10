import XCTest
@testable import SplatCore

/// Drawing at 30 fps, as the Metal mode did on the iPhone when the frames stopped (2026-12-10).
final class FrameWatchdogTests: XCTestCase {
    private typealias Event = FrameWatchdog.Event
    private let frameInterval = 1.0 / 30
    /// A retry lands on the first frame at or after its time, up to a frame late, and the clock sums 1/30 steps.
    private var tolerance: Double { 2 * frameInterval }

    /// Runs `seconds` of drawing from `start` and returns the events with their clocks.
    private func draw(_ watchdog: inout FrameWatchdog, from start: Double, seconds: Double, isInterrupted: Bool = false,
                      timestamp: (Double) -> Double?) -> [(clock: Double, event: Event)] {
        var events: [(clock: Double, event: Event)] = []
        var clock = start
        while clock < start + seconds {
            if let event = watchdog.update(clock: clock, frameTimestamp: timestamp(clock), isInterrupted: isInterrupted) {
                events.append((clock, event))
            }
            clock += frameInterval
        }
        return events
    }

    private func steps(_ events: [(clock: Double, event: Event)]) -> [FrameWatchdog.Step] {
        events.compactMap { if case .retry(let step, _) = $0.event { step } else { nil } }
    }

    func testFramesThatKeepComingNeverRetry() {
        var watchdog = FrameWatchdog()
        XCTAssertTrue(draw(&watchdog, from: 0, seconds: 10) { $0 }.isEmpty)
    }

    /// The freeze: the last frame stays the current frame. Each try goes one step further, and the last step repeats.
    func testStoppedFramesRetryInSteps() {
        var watchdog = FrameWatchdog()
        let events = draw(&watchdog, from: 0, seconds: 10.5) { _ in 109_196.411620 }
        XCTAssertEqual(steps(events), [.pauseAndRun, .restartTracking, .restartTracking, .restartTracking])
        XCTAssertEqual(events[0].clock, FrameWatchdog.stallLimitS, accuracy: tolerance)
        XCTAssertEqual(events[1].clock - events[0].clock, FrameWatchdog.retryIntervalS, accuracy: tolerance)
        if case .retry(_, let stalledS) = events[1].event {
            XCTAssertEqual(stalledS, FrameWatchdog.stallLimitS + FrameWatchdog.retryIntervalS, accuracy: tolerance)
        } else {
            XCTFail("expected a retry")
        }
    }

    func testRecoveryIsReportedAndTheNextStopStartsLight() {
        var watchdog = FrameWatchdog()
        _ = draw(&watchdog, from: 0, seconds: 4.5) { _ in 1 }
        let back = draw(&watchdog, from: 4.5, seconds: 1) { $0 }
        XCTAssertEqual(back.map(\.event), [.recovered(after: .restartTracking)])
        XCTAssertEqual(steps(draw(&watchdog, from: 5.5, seconds: 1.5) { _ in 2 }), [.pauseAndRun])
    }

    func testNoFrameAtAllCountsAsStopped() {
        var watchdog = FrameWatchdog()
        XCTAssertEqual(steps(draw(&watchdog, from: 0, seconds: 1.5) { _ in nil }), [.pauseAndRun])
    }

    func testFramesResumingBeforeTheLimitDoNothing() {
        var watchdog = FrameWatchdog()
        _ = draw(&watchdog, from: 0, seconds: 0.9) { _ in 1 }
        XCTAssertTrue(draw(&watchdog, from: 0.9, seconds: 0.9) { $0 }.isEmpty)
    }

    func testInterruptionDoesNotRetry() {
        var watchdog = FrameWatchdog()
        XCTAssertTrue(draw(&watchdog, from: 0, seconds: 5, isInterrupted: true) { _ in 1 }.isEmpty)
    }

    /// Leaving the app pauses drawing: the time away does not count, and nothing is reported as recovered.
    func testPauseInDrawingStartsTheCountAgain() {
        var watchdog = FrameWatchdog()
        _ = draw(&watchdog, from: 0, seconds: 1.2) { _ in 1 }
        let events = draw(&watchdog, from: 5, seconds: 1.5) { _ in 1 }
        XCTAssertEqual(steps(events), [.pauseAndRun])
        XCTAssertEqual(events[0].clock, 5 + FrameWatchdog.stallLimitS, accuracy: tolerance)
    }
}
