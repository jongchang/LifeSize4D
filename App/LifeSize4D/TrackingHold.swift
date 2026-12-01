import ARKit
import Foundation
import SplatCore
import SwiftUI

// Placement while head tracking is limited (issue #10, DESIGN.md section 6). The decision is SplatCore's
// `PlacementHold`; this file maps ARKit's device anchor to it, logs hold and recovery, shows the state in the
// window and has the simulator test hook.

// MARK: - Device anchor

extension PlacementTracking {
    /// `tracked` only when both position and orientation are tracked. Assumption: `isTracked` alone may stay true
    /// with orientation-only tracking, so both are checked (DESIGN.md section 6).
    init(deviceAnchor: DeviceAnchor?, isWorldTrackingSupported: Bool) {
        guard isWorldTrackingSupported else {
            self = .notSupported
            return
        }
        guard let deviceAnchor else {
            self = .noAnchor
            return
        }
        self = deviceAnchor.isTracked && deviceAnchor.trackingState == .tracked ? .tracked : .limited
    }
}

// MARK: - State shown in the window

/// What the window shows about placement and tracking. Published by the render thread when it changes.
struct PlacementTrackingStatus: Equatable, Sendable {
    /// nil until the first frame.
    var tracking: PlacementTracking?
    /// A placement (the first one, or a held "Place in front of me") is waiting for tracking.
    var isWaiting = false

    var text: String {
        guard let tracking else { return "Tracking: starting" }
        switch tracking {
        case .tracked: return "Tracking: tracked"
        case .notSupported: return "Tracking: not supported (fixed pose)"
        case .limited, .noAnchor:
            return isWaiting ? "Tracking: \(tracking.rawValue) — placement on hold"
                             : "Tracking: \(tracking.rawValue) — keeping the last placement"
        }
    }
}

// MARK: - Render thread

/// Render-thread side of issue #10: tracking for this frame, the hold decision, logs and the window status.
struct PlacementTrackingMonitor {
    struct Step {
        var tracking: PlacementTracking
        /// nil = keep the current placement.
        var placeReason: PlacementHold.PlaceReason?
    }

    /// A tracking change is logged at most this often, so a flickering state does not flood the console.
    private static let trackingLogIntervalS: TimeInterval = 0.5

    private var hold = PlacementHold()
    private var testHook = TrackingTestHook.fromEnvironment()
    private var loggedTracking: PlacementTracking?
    private var lastTrackingLogTime = -TimeInterval.infinity
    private var unloggedTrackingChangeCount = 0

    /// `requested`: "Place in front of me" was pressed since the last frame. `time`: presentation time (s).
    mutating func step(deviceAnchor: DeviceAnchor?, isWorldTrackingSupported: Bool, requested: Bool,
                       time: TimeInterval, state: SharedRenderState) -> Step {
        var tracking = PlacementTracking(deviceAnchor: deviceAnchor, isWorldTrackingSupported: isWorldTrackingSupported)
        var isRequested = requested
        if let forced = testHook?.step(time: time) {
            tracking = forced.tracking ?? tracking
            isRequested = isRequested || forced.shouldRequestPlacement
        }
        let step = hold.step(tracking: tracking, requested: isRequested)
        if step.hasTrackingChanged { unloggedTrackingChangeCount += 1 }
        if tracking != loggedTracking, time - lastTrackingLogTime >= Self.trackingLogIntervalS {
            let flicker = unloggedTrackingChangeCount > 1 ? " (after \(unloggedTrackingChangeCount) changes)" : ""
            appLog("tracking: \(tracking.rawValue)" + (tracking.canAnchorPlacement ? "" : " — placement on hold") + flicker)
            loggedTracking = tracking
            lastTrackingLogTime = time
            unloggedTrackingChangeCount = 0
        }
        if step.isRequestHeld {
            appLog("placement: request held (tracking \(tracking.rawValue)), keeping the last placement")
        }
        if step.placeReason == .heldRequest {
            appLog("placement: tracking recovered, placing the held request")
        }
        if step.hasTrackingChanged || step.isRequestHeld || step.placeReason != nil {
            state.placementTracking = PlacementTrackingStatus(tracking: tracking, isWaiting: hold.isWaiting)
        }
        return Step(tracking: tracking, placeReason: step.placeReason)
    }

    /// A restored layout replaced the placement this frame (issue #11): drop a held request (issue #39) with one log
    /// line, and refresh the window status, which no longer waits.
    /// `overridesPlacement`: a placement was taken this same frame and the restore replaces it.
    mutating func acceptRestoredPlacement(state: SharedRenderState, overridesPlacement: Bool) {
        if hold.acceptRestoredPlacement() {
            appLog("placement: held request dropped, the restored layout stays (tracking \(hold.tracking?.rawValue ?? "unknown"))")
        }
        if overridesPlacement {
            appLog("placement: a placement from this frame was replaced by the restored layout")
        }
        state.placementTracking = PlacementTrackingStatus(tracking: hold.tracking, isWaiting: hold.isWaiting)
    }
}

// MARK: - Simulator test hook

/// The simulator always tracks, so with LS4D_TRACKING_TEST=<seconds> tracking is forced to `limited` in every
/// other period of that length, and "Place in front of me" is pressed once at the start of each limited period.
/// Expected log: tracking: limited → placement: request held → tracking: tracked → tracking recovered → placement.
struct TrackingTestHook {
    static let environmentKey = "LS4D_TRACKING_TEST"

    struct Forced {
        /// nil = use the real tracking.
        var tracking: PlacementTracking?
        var shouldRequestPlacement: Bool
    }

    let periodS: TimeInterval
    private var startTime: TimeInterval?
    private var lastPeriodIndex = -1

    static func fromEnvironment() -> TrackingTestHook? {
        guard let text = ProcessInfo.processInfo.environment[environmentKey],
              let periodS = TimeInterval(text), periodS > 0 else { return nil }
        appLog("tracking test: limited every other \(text) s, with a placement request each time (\(environmentKey))")
        return TrackingTestHook(periodS: periodS)
    }

    mutating func step(time: TimeInterval) -> Forced {
        let start = startTime ?? time
        startTime = start
        let periodIndex = Int((time - start) / periodS)
        let isLimited = periodIndex % 2 == 1
        let isNewPeriod = periodIndex != lastPeriodIndex
        lastPeriodIndex = periodIndex
        return Forced(tracking: isLimited ? .limited : nil, shouldRequestPlacement: isLimited && isNewPeriod)
    }
}

// MARK: - Window

/// One line under "Place in front of me": tracking state and whether a placement is on hold.
struct TrackingStatusRow: View {
    private static let refreshInterval: Duration = .milliseconds(500)

    @Environment(AppModel.self) private var appModel
    @State private var status = PlacementTrackingStatus()

    var body: some View {
        Text(status.text)
            .font(.caption)
            .task {
                while !Task.isCancelled {
                    status = appModel.renderState.placementTracking
                    try? await Task.sleep(for: Self.refreshInterval)
                }
            }
    }
}
