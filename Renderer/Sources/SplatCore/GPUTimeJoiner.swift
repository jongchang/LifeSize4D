/// Gives each row of a frame log the GPU time of the command buffer that row submitted (issue #94). A GPU time is known only
/// when its command buffer completes, a few frames later, so rows wait here and leave in their order: a row leaves once its
/// own command buffer has completed (or it submitted none) and every row before it has left. Each GPU time goes to exactly
/// one row, so no value is repeated or lands on another frame's row.
///
/// When more than `maximumWaitingRows` rows wait, the oldest leaves without its GPU time, so a completion that never comes
/// cannot hold the log back. Completions of command buffers that no waiting row submitted are dropped.
public struct GPUTimeJoiner<Row> {
    /// A row that left, with the GPU time of its own command buffer in milliseconds. Nil: the row submitted none, it had to
    /// leave before its command buffer completed, or the GPU reported no time for it.
    public struct Joined {
        public let row: Row
        public let gpuMs: Double?
    }

    private struct Waiting {
        let row: Row
        let submission: UInt64?
        var isComplete: Bool
        var gpuMs: Double?
    }

    public let maximumWaitingRows: Int
    private var waiting: [Waiting] = []

    /// Rows that have not left yet.
    public var waitingCount: Int { waiting.count }

    public init(maximumWaitingRows: Int) {
        precondition(maximumWaitingRows > 0, "a row must be able to wait for its GPU time")
        self.maximumWaitingRows = maximumWaitingRows
    }

    /// Adds the next row. `submission`: the ID of the command buffer the row submitted, or nil. Returns the rows that leave
    /// now, oldest first.
    public mutating func add(_ row: Row, submission: UInt64?) -> [Joined] {
        waiting.append(Waiting(row: row, submission: submission, isComplete: submission == nil, gpuMs: nil))
        return leave()
    }

    /// Records that the command buffer `submission` completed. `gpuMs`: its GPU time, nil when the GPU reported none.
    /// Returns the rows that leave now, oldest first.
    public mutating func complete(_ submission: UInt64, gpuMs: Double?) -> [Joined] {
        guard let index = waiting.firstIndex(where: { $0.submission == submission && !$0.isComplete }) else { return [] }
        waiting[index].isComplete = true
        waiting[index].gpuMs = gpuMs
        return leave()
    }

    /// Lets every waiting row leave, oldest first; a row whose command buffer has not completed leaves without its GPU time.
    /// For the end of a log.
    public mutating func flush() -> [Joined] {
        defer { waiting.removeAll() }
        return waiting.map { Joined(row: $0.row, gpuMs: $0.gpuMs) }
    }

    private mutating func leave() -> [Joined] {
        var count = 0
        while count < waiting.count, waiting[count].isComplete || waiting.count - count > maximumWaitingRows {
            count += 1
        }
        let left = waiting.prefix(count).map { Joined(row: $0.row, gpuMs: $0.gpuMs) }
        waiting.removeFirst(count)
        return left
    }
}
