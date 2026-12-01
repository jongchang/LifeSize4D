import Foundation
import SplatCore

// MARK: - State handed to the render thread

/// Placement read by the render thread each frame: the window values, which saved placement they are and where the
/// ghost of the original goes. Published as one value so a switch never shows the new pose under the old variant name
/// or with the old ghost (or the reverse).
struct PlacementState: Equatable, Sendable {
    var pose: PlacementPose
    /// nil = unsaved edit (or nothing saved yet).
    var variant: PlacementVariant?
    /// Where to draw the translucent ghost of the saved original (issue #9); nil = no ghost (switch off, no original
    /// saved, or the original itself is shown).
    var ghostPose: PlacementPose? = nil

    /// Name used in logs and the window.
    var variantName: String { variant?.rawValue ?? "edit" }
}

// MARK: - Launch-time overrides

extension PlacementPose {
    /// Starting window values from the environment, for testing without the UI, e.g. in the simulator:
    /// `SIMCTL_CHILD_LS4D_OFFSET_X=0.6 xcrun simctl launch booted com.example.LifeSize4D`.
    /// LS4D_DISTANCE (m), LS4D_OFFSET_X (m, + = right), LS4D_OFFSET_Z (m, + = toward you), LS4D_YAW (degrees).
    static func fromEnvironment() -> PlacementPose {
        let environment = ProcessInfo.processInfo.environment
        func value(_ name: String) -> Float? { environment[name].flatMap(Float.init) }
        var pose = PlacementPose()
        if let distance = value("LS4D_DISTANCE") { pose.distanceM = distance }
        if let offsetX = value("LS4D_OFFSET_X") { pose.offsetXM = offsetX }
        if let offsetZ = value("LS4D_OFFSET_Z") { pose.offsetZM = offsetZ }
        if let yaw = value("LS4D_YAW") { pose.yawDegrees = yaw }
        return pose
    }

    /// One-line description for logs.
    var logDescription: String {
        let clamp = isForwardDistanceClamped ? String(format: " (front clamped to %.2f m)", PlacementPose.minimumDistanceM) : ""
        return String(format: "distance %.2f m, offset x %+.2f z %+.2f m, yaw %+.0f°", distanceM, offsetXM, offsetZM, yawDegrees)
            + clamp
    }
}

// MARK: - Original / revision actions

extension AppModel {
    /// Environment variable of the simulator test hook (see `runCompareTestIfRequested`).
    static let compareTestEnvironmentKey = "LS4D_COMPARE_TEST"
    /// LS4D_GHOST=1 starts with "Ghost at original" on (testing without the UI, e.g. with LS4D_COMPARE_TEST).
    static let originalGhostEnvironmentKey = "LS4D_GHOST"

    /// Starting value of `isOriginalGhostEnabled`.
    static func isOriginalGhostEnabledFromEnvironment() -> Bool {
        ProcessInfo.processInfo.environment[originalGhostEnvironmentKey] == "1"
    }

    /// Saves the current window values as `variant` ("Save original" / "Save revision").
    func savePlacement(as variant: PlacementVariant) {
        comparison.save(placementPose, as: variant)
        publishPlacement()
        appLog("compare: saved \(variant.rawValue) = \(placementPose.logDescription)")
    }

    /// Shows the other saved placement ("Original ↔ Revision"). Playback time and pause are not touched.
    func toggleVariant() {
        var next = comparison
        guard let pose = next.toggle() else { return }
        comparison = next
        appLog("compare: switch to \(next.shown?.rawValue ?? "edit") = \(pose.logDescription)")
        placementPose = pose   // didSet publishes pose and variant together
    }

    /// Simulator test hook (the visionOS simulator does not take taps from the automation tools):
    /// with LS4D_COMPARE_TEST=<seconds>, saves the starting values without offsets and yaw as the original,
    /// the starting values as the revision, then presses "Original ↔ Revision" every <seconds>.
    /// Main actor: it changes observed window state. Runs once per launch even if the window reappears.
    @MainActor
    func runCompareTestIfRequested() async {
        guard !hasStartedCompareTest,
              let text = ProcessInfo.processInfo.environment[Self.compareTestEnvironmentKey],
              let intervalS = Double(text), intervalS > 0 else { return }
        hasStartedCompareTest = true
        appLog("compare test: toggling every \(text) s (\(Self.compareTestEnvironmentKey))")
        let start = placementPose
        placementPose = start.base
        savePlacement(as: .original)
        placementPose = start
        savePlacement(as: .revision)
        while true {
            do {
                try await Task.sleep(for: .seconds(intervalS))
            } catch {
                return   // window task cancelled
            }
            toggleVariant()
        }
    }

    /// Hands the current values, and the ghost of the original when the switch is on, to the render thread.
    func publishPlacement() {
        let ghostPose = isOriginalGhostEnabled ? comparison.ghostPose(current: placementPose) : nil
        renderState.placement = PlacementState(pose: placementPose, variant: comparison.shown, ghostPose: ghostPose)
    }
}
