/// Checks large floor-height changes around the transition out of a tracking hold.
public struct FloorRecovery: Sendable {
    public enum Decision: Equatable, Sendable {
        case accept
        case hold
        case deferLargeChange
    }

    private static let largeChangeM: Float = 0.10
    private static let stabilityToleranceM: Float = 0.03
    private static let stabilityDurationS: Double = 1.5

    private var wasHeld = false
    private var recoveryUntil: Double?
    private var candidate: (height: Float, since: Double)?

    public init() {}

    /// Returns whether to use the sensed floor, keep the previous floor, or log the start of a deferral.
    public mutating func step(tracking: PlacementTracking, sensedY: Float, renderedY: Float,
                              hadDetectedFloor: Bool, time: Double) -> Decision {
        guard tracking.canAnchorPlacement else {
            wasHeld = true
            recoveryUntil = nil
            candidate = nil
            return .hold
        }
        if wasHeld {
            wasHeld = false
            if hadDetectedFloor { recoveryUntil = time + Self.stabilityDurationS }
        }

        let isRecovering = recoveryUntil.map { time < $0 } ?? false
        guard (isRecovering || candidate != nil), abs(sensedY - renderedY) > Self.largeChangeM else {
            candidate = nil
            return .accept
        }

        if let candidate, abs(sensedY - candidate.height) <= Self.stabilityToleranceM {
            guard time - candidate.since >= Self.stabilityDurationS else { return .hold }
            self.candidate = nil
            recoveryUntil = nil
            return .accept
        }

        let shouldLog = candidate == nil
        candidate = (sensedY, time)
        return shouldLog ? .deferLargeChange : .hold
    }
}
