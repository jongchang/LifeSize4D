import SplatCore
import SwiftUI

// Placement editing in the control window (issue #2): distance, X/Z offsets and yaw relative to where the
// object was placed, and an original / revision pair to compare before and after from the same viewpoint.
// TODO(opus): move and rotate with hands instead of sliders (G5, Packages/ScenePath FloorDrag / TwoHandTransform).

// MARK: - Section

struct PlacementControlsView: View {
    static let distanceStepM: Float = 0.05
    static let offsetStepM: Float = 0.01
    static let yawStepDegrees: Float = 1

    @Environment(AppModel.self) private var appModel

    var body: some View {
        @Bindable var model = appModel
        let offsetRange = -PlacementPose.offsetLimitM...PlacementPose.offsetLimitM
        VStack(alignment: .leading, spacing: 8) {
            // Distance moves the object along the direction captured at placement; the button captures
            // the current gaze direction (useful at a desk, where 1.5 m is behind the wall).
            PlacementSliderRow(title: "Distance", value: $model.placementPose.distanceM,
                               range: PlacementPose.distanceRangeM, step: Self.distanceStepM, format: "%.2f m")
            PlacementSliderRow(title: "X (right +)", value: $model.placementPose.offsetXM,
                               range: offsetRange, step: Self.offsetStepM, format: "%+.2f m")
            PlacementSliderRow(title: "Z (toward you +)", value: $model.placementPose.offsetZM,
                               range: offsetRange, step: Self.offsetStepM, format: "%+.2f m")
            PlacementSliderRow(title: "Yaw", value: $model.placementPose.yawDegrees,
                               range: -PlacementPose.yawLimitDegrees...PlacementPose.yawLimitDegrees,
                               step: Self.yawStepDegrees, format: "%+.0f°")
            Button("Place in front of me") { appModel.renderState.requestPlacement() }
            PlacementCompareButtonsRow()
            Text("Showing: \(appModel.comparison.shown?.rawValue ?? "edit (not saved)")")
                .font(.caption)
        }
        .task { await appModel.runCompareTestIfRequested() }
    }
}

// MARK: - Rows

/// Title, slider and current value on one line.
struct PlacementSliderRow: View {
    static let titleWidth: CGFloat = 150
    static let valueWidth: CGFloat = 80

    let title: String
    @Binding var value: Float
    let range: ClosedRange<Float>
    let step: Float
    /// printf-style format for the value, e.g. "%.2f m".
    let format: String

    var body: some View {
        HStack {
            Text(title)
                .frame(width: Self.titleWidth, alignment: .leading)
            Slider(value: $value, in: range, step: step)
            Text(String(format: format, value))
                .font(.body.monospacedDigit())
                .frame(width: Self.valueWidth, alignment: .trailing)
        }
    }
}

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
