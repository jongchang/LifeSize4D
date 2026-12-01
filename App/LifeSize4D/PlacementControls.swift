import SplatCore
import SwiftUI

// Placement editing in the control window (issue #2): distance, X/Z offsets and yaw relative to where the
// object was placed, and an original / revision pair to compare before and after from the same viewpoint, with an
// optional translucent ghost at the original (issue #9).
// TODO(opus): move and rotate with hands instead of sliders (G5, Packages/ScenePath FloorDrag / TwoHandTransform).

// MARK: - Section

struct PlacementControlsView: View {
    static let distanceStepM: Float = 0.05
    static let offsetStepM: Float = 0.01
    static let yawStepDegrees: Float = 1
    private static let rowSpacing: CGFloat = 8

    @Environment(AppModel.self) private var appModel

    var body: some View {
        @Bindable var model = appModel
        let offsetRange = -PlacementPose.offsetLimitM...PlacementPose.offsetLimitM
        VStack(alignment: .leading, spacing: Self.rowSpacing) {
            // Distance moves the object along the direction captured at placement; the button captures
            // the current gaze direction (useful at a desk, where 1.5 m is behind the wall).
            LabeledSlider(title: "Distance", value: $model.placementPose.distanceM, range: PlacementPose.distanceRangeM,
                          step: Self.distanceStepM, valueText: String(format: "%.2f m", model.placementPose.distanceM))
            LabeledSlider(title: "X (right +)", value: $model.placementPose.offsetXM, range: offsetRange,
                          step: Self.offsetStepM, valueText: String(format: "%+.2f m", model.placementPose.offsetXM))
            LabeledSlider(title: "Z (toward you +)", value: $model.placementPose.offsetZM, range: offsetRange,
                          step: Self.offsetStepM, valueText: String(format: "%+.2f m", model.placementPose.offsetZM))
            LabeledSlider(title: "Yaw", value: $model.placementPose.yawDegrees,
                          range: -PlacementPose.yawLimitDegrees...PlacementPose.yawLimitDegrees, step: Self.yawStepDegrees,
                          valueText: String(format: "%+.0f°", model.placementPose.yawDegrees))
            Button("Place in front of me") { appModel.renderState.requestPlacement() }
            PlacementCompareButtonsRow()
            // Translucent copy at the saved original while the revision or an edit is shown (issue #9).
            Toggle("Ghost at original", isOn: $model.isOriginalGhostEnabled)
                .disabled(model.comparison.original == nil && !model.isOriginalGhostEnabled)   // can always turn it off
            Text("Showing: \(appModel.comparison.shown?.rawValue ?? "edit (not saved)")")
                .font(.caption)
        }
        .task { await appModel.runCompareTestIfRequested() }
    }
}

// MARK: - Buttons

/// "Save original", "Save revision" and the switch between them (instant; playback is not touched).
struct PlacementCompareButtonsRow: View {
    @Environment(AppModel.self) private var appModel

    var body: some View {
        HStack {
            Button("Save original") { appModel.savePlacement(as: .original) }
            Button("Save revision") { appModel.savePlacement(as: .revision) }
            Button("Original ↔ Revision") { appModel.toggleVariant() }
                .disabled(!appModel.comparison.canToggle)
        }
    }
}
