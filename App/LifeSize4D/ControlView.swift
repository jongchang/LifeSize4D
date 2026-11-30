import Combine
import SwiftUI

/// Minimal control window: enough to drive and inspect the renderer.
/// TODO(opus): real UI — asset picker, placement, time scrubber styling, settings screen (G5).
struct ControlView: View {
    @Environment(AppModel.self) private var appModel
    @State private var scrub: Double = 0
    @State private var status = ""
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        @Bindable var model = appModel
        VStack(alignment: .leading, spacing: 12) {
            Text("Life-size 4D").font(.title2)
            Toggle("Immersive space", isOn: $model.showImmersiveSpace)
            Toggle("Pause", isOn: $model.isPaused)
            HStack {
                Text("t")
                Slider(value: $scrub, in: 0...1) { editing in
                    if editing { appModel.isPaused = true }
                }
                .onChange(of: scrub) { _, value in appModel.renderState.scrubT = Float(value) }
            }
            // Placement distance: dragging moves the object along the direction captured at placement;
            // the button captures the current gaze direction (useful at a desk, where 1.5 m is behind the wall).
            HStack {
                Text("Distance")
                Slider(value: $model.settings.placementDistance, in: 0.5...3.0, step: 0.05)
                Text(String(format: "%.2f m", model.settings.placementDistance))
                    .font(.body.monospacedDigit())
                    .frame(width: 70, alignment: .trailing)
            }
            Button("Place in front of me") { appModel.renderState.requestPlacement() }
            Divider()
            ColorAdjustmentSection()
            Divider()
            Toggle("Splat depth pass (reprojection, hand occlusion)", isOn: $model.settings.splatDepthPass)
            Toggle("Room mesh occlusion", isOn: $model.settings.roomMeshOcclusion)
            Toggle("Contact shadow", isOn: $model.settings.contactShadow)
            Toggle("Solid (no fade at clip ends)", isOn: $model.settings.solidTemporalOpacity)
            Toggle("Floor grid", isOn: $model.settings.showFloorGrid)
            Toggle("Room mesh wireframe", isOn: $model.settings.showRoomMeshWireframe)
            HStack {
                Text("Render quality")
                Slider(value: $model.settings.renderQuality, in: 0...1)
            }
            Text(status).font(.caption.monospaced()).lineLimit(4)
        }
        .padding(24)
        .frame(width: 520)
        .onReceive(timer) { _ in status = appModel.renderState.status }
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
            Button("Reset color") { appModel.settings.resetColorAdjustment() }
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
