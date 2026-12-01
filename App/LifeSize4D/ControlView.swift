import SplatCore
import SwiftUI

/// Capture-mode window (issue #3): only what a demo shot needs — pause and t, placement and the original /
/// revision switch, color. The developer switches are folded into "Debug" (DebugControls.swift).
/// TODO(opus): asset picker, hand placement, settings screen (G5).
struct ControlView: View {
    private static let sectionSpacing: CGFloat = 12
    private static let windowPadding: CGFloat = 24
    /// Wide enough for the three original / revision buttons in one row (PlacementCompareButtonsRow).
    private static let windowWidth: CGFloat = 520

    var body: some View {
        VStack(alignment: .leading, spacing: Self.sectionSpacing) {
            Text("Life-size 4D").font(.title2)
            ReopenImmersiveSpaceButton()
            PlaybackControls()
            Divider()
            PlacementControlsView()
            Divider()
            ColorAdjustmentSection()
            Divider()
            FloorRegistrationSection()
            Divider()
            DebugSection()
        }
        .padding(Self.windowPadding)
        .frame(width: Self.windowWidth)
    }
}

// MARK: - Immersive space

/// Shown only while the immersive space is closed (closed from Debug, or it failed to open), so that a shoot
/// can recover without opening "Debug". The toggle itself stays in Debug.
struct ReopenImmersiveSpaceButton: View {
    @Environment(AppModel.self) private var appModel

    var body: some View {
        if !appModel.showImmersiveSpace {
            Button("Open immersive space") { appModel.showImmersiveSpace = true }
        }
    }
}

// MARK: - Playback

/// Pause and the time scrubber.
struct PlaybackControls: View {
    private static let rowSpacing: CGFloat = 12

    @Environment(AppModel.self) private var appModel

    var body: some View {
        @Bindable var model = appModel
        VStack(alignment: .leading, spacing: Self.rowSpacing) {
            Toggle("Pause", isOn: $model.isPaused)
            TimeScrubberRow()
        }
    }
}

/// t in [0, 1]. Dragging pauses playback; the render thread takes the value on its next frame.
struct TimeScrubberRow: View {
    private static let timeRange: ClosedRange<Double> = 0...1

    @Environment(AppModel.self) private var appModel
    @State private var scrub: Double = 0

    var body: some View {
        HStack {
            Text("t")
            Slider(value: $scrub, in: Self.timeRange) { isEditing in
                if isEditing { appModel.isPaused = true }
            }
            .onChange(of: scrub) { _, value in appModel.renderState.scrubT = Float(value) }
        }
    }
}

// MARK: - Color adjustment

/// Exposure, white balance and saturation of the object, to match it to the room lighting (issue #1).
/// Changes the splat color only; alpha, depth, shadow and grid are untouched.
struct ColorAdjustmentSection: View {
    @Environment(AppModel.self) private var appModel

    private static let exposureStepEV: Float = 0.1
    private static let colorTemperatureStep: Float = 0.05
    private static let saturationStep: Float = 0.05
    private static let rowSpacing: CGFloat = 12

    var body: some View {
        @Bindable var model = appModel
        VStack(alignment: .leading, spacing: Self.rowSpacing) {
            LabeledSlider(title: "Exposure", value: $model.settings.exposureEV, range: RenderSettings.exposureEVRange,
                          step: Self.exposureStepEV, valueText: String(format: "%+.1f EV", model.settings.exposureEV))
            // Positive = warmer (more red, less blue).
            LabeledSlider(title: "Temperature", value: $model.settings.colorTemperature,
                          range: RenderSettings.colorTemperatureRange, step: Self.colorTemperatureStep,
                          valueText: String(format: "%+.2f", model.settings.colorTemperature))
            LabeledSlider(title: "Saturation", value: $model.settings.saturation, range: RenderSettings.saturationRange,
                          step: Self.saturationStep, valueText: String(format: "×%.2f", model.settings.saturation))
            AutoLightRow()
            Button("Reset color") { appModel.settings.resetColorAdjustment() }
        }
    }
}

/// 'Auto (room light)' (issue #15): adds exposure and white balance that follow the room light, relative to the room
/// it was turned on in, on top of the sliders. Disabled where the device cannot estimate the light (simulator).
struct AutoLightRow: View {
    private static let refreshInterval: Duration = .seconds(1)
    private static let rowSpacing: CGFloat = 4

    @Environment(AppModel.self) private var appModel
    @State private var detail = ""

    /// The line under the toggle.
    static func detailText(isSupported: Bool, isEnabled: Bool, hasReading: Bool, correction: AutoLightCorrection) -> String {
        guard isSupported else { return "Room light estimation is not available here" }
        guard hasReading else { return "Waiting for the room light" }
        let values = String(format: "%+.1f EV, temperature %+.2f", correction.exposureEV, correction.temperature)
        return isEnabled ? "Adding \(values)" : "Off (would add \(values))"
    }

    var body: some View {
        @Bindable var model = appModel
        VStack(alignment: .leading, spacing: Self.rowSpacing) {
            Toggle("Auto (room light)", isOn: $model.settings.isAutoLightEnabled)
                .disabled(!WorldSensing.isLightEstimationSupported && !model.settings.isAutoLightEnabled)
            Text(detail)
                .font(.caption)
        }
        .task {
            while !Task.isCancelled {
                let state = appModel.renderState
                detail = Self.detailText(isSupported: WorldSensing.isLightEstimationSupported,
                                         isEnabled: appModel.settings.isAutoLightEnabled,
                                         hasReading: state.hasRoomLightReading, correction: state.roomLightCorrection)
                try? await Task.sleep(for: Self.refreshInterval)
            }
        }
    }
}

/// One row: title, slider, current value. Values are snapped to the step grid, so that dragging back to a
/// default (0 or 1, both on the grid) gives exactly that value: the shader then skips the adjustment.
struct LabeledSlider: View {
    private static let valueWidth: CGFloat = 70

    /// Nearest multiple of `step`. `+ 0` turns -0 into +0 so the label never reads "-0.00".
    static func snapped(_ value: Float, step: Float) -> Float {
        (value / step).rounded() * step + 0
    }

    let title: String
    @Binding var value: Float
    let range: ClosedRange<Float>
    let step: Float
    let valueText: String

    var body: some View {
        HStack {
            Text(title)
            Slider(value: Binding(get: { value }, set: { value = Self.snapped($0, step: step) }), in: range, step: step)
            Text(valueText)
                .font(.body.monospacedDigit())
                .frame(width: Self.valueWidth, alignment: .trailing)
        }
    }
}
