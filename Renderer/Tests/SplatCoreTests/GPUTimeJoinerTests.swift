import XCTest
@testable import SplatCore

/// Issue #94: every frame log row gets the GPU time of its own command buffer, once, in row order.
final class GPUTimeJoinerTests: XCTestCase {
    private typealias Joiner = GPUTimeJoiner<String>

    private func names(_ rows: [Joiner.Joined]) -> [String] { rows.map(\.row) }
    private func times(_ rows: [Joiner.Joined]) -> [Double?] { rows.map(\.gpuMs) }

    /// Completions that come late and out of order still reach their own rows, and the rows keep their order.
    func testRowsLeaveInOrderWithTheirOwnGPUTime() {
        var joiner = Joiner(maximumWaitingRows: 10)
        XCTAssertTrue(joiner.add("a", submission: 1).isEmpty)
        XCTAssertTrue(joiner.add("b", submission: 2).isEmpty)
        XCTAssertTrue(joiner.add("skipped", submission: nil).isEmpty, "waits for the rows before it")
        XCTAssertTrue(joiner.complete(2, gpuMs: 5).isEmpty, "a still waits")
        let left = joiner.complete(1, gpuMs: 3)
        XCTAssertEqual(names(left), ["a", "b", "skipped"])
        XCTAssertEqual(times(left), [3, 5, nil])
        XCTAssertEqual(joiner.waitingCount, 0)
    }

    /// The old way gave each row the last GPU time that had come in, so one value could fill several rows and others none.
    /// Here two completions that come in together go to their two rows.
    func testCompletionsThatComeTogetherGoToTheirOwnRows() {
        var joiner = Joiner(maximumWaitingRows: 10)
        _ = joiner.add("a", submission: 1)
        _ = joiner.add("b", submission: 2)
        _ = joiner.add("c", submission: 3)
        let left = joiner.complete(1, gpuMs: 4) + joiner.complete(2, gpuMs: 6)
        XCTAssertEqual(names(left), ["a", "b"])
        XCTAssertEqual(times(left), [4, 6])
        XCTAssertEqual(times(joiner.complete(3, gpuMs: 7)), [7])
    }

    func testRowWithoutSubmissionLeavesAtOnceWhenNothingWaits() {
        var joiner = Joiner(maximumWaitingRows: 10)
        let left = joiner.add("still", submission: nil)
        XCTAssertEqual(names(left), ["still"])
        XCTAssertEqual(times(left), [nil])
    }

    /// A completion is used once; a second one with the same ID and one that no row submitted change nothing.
    func testCompletionIsUsedOnce() {
        var joiner = Joiner(maximumWaitingRows: 10)
        _ = joiner.add("a", submission: 1)
        XCTAssertEqual(times(joiner.complete(1, gpuMs: 2)), [2])
        XCTAssertTrue(joiner.complete(1, gpuMs: 9).isEmpty)
        XCTAssertTrue(joiner.complete(42, gpuMs: 9).isEmpty)
        _ = joiner.add("b", submission: 2)
        XCTAssertTrue(joiner.complete(1, gpuMs: 9).isEmpty, "not given to the next row")
        XCTAssertEqual(joiner.waitingCount, 1)
    }

    /// A completion that never comes holds back at most `maximumWaitingRows` rows; the row then leaves without a time, and
    /// a completion that comes after that is dropped instead of going to a later row.
    func testTooManyWaitingRowsLetTheOldestLeaveWithoutItsTime() {
        var joiner = Joiner(maximumWaitingRows: 2)
        _ = joiner.add("lost", submission: 1)
        _ = joiner.add("b", submission: 2)
        let left = joiner.add("c", submission: 3)
        XCTAssertEqual(names(left), ["lost"])
        XCTAssertEqual(times(left), [nil])
        XCTAssertTrue(joiner.complete(1, gpuMs: 8).isEmpty)
        XCTAssertEqual(times(joiner.complete(2, gpuMs: 5)), [5])
    }

    /// The GPU reported no time (the command buffer failed): the row leaves without one.
    func testCompletionWithoutTimeLetsTheRowLeave() {
        var joiner = Joiner(maximumWaitingRows: 10)
        _ = joiner.add("failed", submission: 1)
        let left = joiner.complete(1, gpuMs: nil)
        XCTAssertEqual(names(left), ["failed"])
        XCTAssertEqual(times(left), [nil])
    }

    /// At the end of a log every row leaves; those still waiting without their time.
    func testFlushLetsEveryRowLeave() {
        var joiner = Joiner(maximumWaitingRows: 10)
        _ = joiner.add("a", submission: 1)
        _ = joiner.add("b", submission: 2)
        _ = joiner.complete(2, gpuMs: 5)
        let left = joiner.flush()
        XCTAssertEqual(names(left), ["a", "b"])
        XCTAssertEqual(times(left), [nil, 5])
        XCTAssertEqual(joiner.waitingCount, 0)
    }
}
