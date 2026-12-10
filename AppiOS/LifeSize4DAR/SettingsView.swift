import SwiftUI

/// Every switch of the RealityKit and Metal checks. What the Metal renderer does not use is disabled while it is on.
struct SettingsView: View {
    @Bindable var model: ARModel

    var body: some View {
        Form {
            Group {
                FrameworkSection(model: model)
                ContentSection(model: model)
                WorldSection(settings: $model.settings, isMetal: model.framework == .metal)
                MetalQualitySection(settings: $model.settings)
                    .disabled(model.framework != .metal)
                SplatSection(settings: $model.settings)
                    .disabled(model.framework == .metal)
            }
            .listRowBackground(Color.clear)
        }
        .scrollContentBackground(.hidden)
    }
}

private struct FrameworkSection: View {
    let model: ARModel

    var body: some View {
        Section("Framework") {
            ForEach(ARSettings.Framework.allCases) { framework in
                Button(framework.rawValue) { Task { await model.switchFramework(to: framework) } }
                    .disabled(model.framework == framework)
            }
        }
    }
}

private struct ContentSection: View {
    @Bindable var model: ARModel
    /// The slider value while dragging; the splats are rebuilt when the drag ends.
    @State private var time: Float = 0

    var body: some View {
        Section("Content") {
            Picker("Show", selection: $model.settings.content) {
                ForEach(ARSettings.Content.allCases) { Text($0.rawValue) }
            }
            Picker("Motion", selection: $model.settings.motion) {
                ForEach(ARSettings.Motion.allCases) { Text($0.rawValue) }
            }
            LabeledContent("t \(time.formatted(.number.precision(.fractionLength(2))))") {
                Slider(value: $time, in: 0...1) { isEditing in
                    if !isEditing { model.settings.time = time }
                }
            }
            .disabled(model.settings.motion != .still)
            Picker("Copies", selection: $model.settings.copyCount) {
                ForEach(ARSettings.copyCounts, id: \.self) { Text("\($0)") }
            }
            .disabled(model.settings.motion != .still || model.framework == .metal)
            Button("Find splat limit") { Task { await model.probeSplatLimit() } }
                .disabled(model.framework == .metal || model.isProbingSplatLimit)
            Button("Back to floor plane", action: model.returnToFloorPlane)
        }
        .onAppear { time = model.settings.time }
    }
}

private struct SplatSection: View {
    @Binding var settings: ARSettings

    var body: some View {
        Section("Splats") {
            Picker("Sorting", selection: $settings.sorting) {
                ForEach(ARSettings.Sorting.allCases) { Text($0.rawValue) }
            }
            Picker("Projection", selection: $settings.projection) {
                ForEach(ARSettings.Projection.allCases) { Text($0.rawValue) }
            }
            Picker("Color", selection: $settings.colorEncoding) {
                ForEach(ARSettings.ColorEncoding.allCases) { Text($0.rawValue) }
            }
        }
    }
}

/// Issue #88: render quality candidates of the Metal renderer, to compare on the phone. All off by default.
private struct MetalQualitySection: View {
    @Binding var settings: ARSettings

    var body: some View {
        Section("Metal quality") {
            Picker("Shadow shape", selection: $settings.shadowShape) {
                ForEach(ARSettings.ShadowShape.allCases) { Text($0.rawValue) }
            }
            .disabled(!settings.isShadowOn)
            Toggle("2D Mip filter", isOn: $settings.isMipFilterOn)
            Toggle("Tangent-plane projection", isOn: $settings.isTangentPlaneOn)
            Picker("Render scale", selection: $settings.renderScale) {
                ForEach(ARSettings.RenderScale.allCases) { Text($0.rawValue) }
            }
            Picker("Frame rate", selection: $settings.frameRate) {
                ForEach(ARSettings.FrameRate.allCases) { Text($0.rawValue) }
            }
        }
    }
}

private struct WorldSection: View {
    @Binding var settings: ARSettings
    let isMetal: Bool

    var body: some View {
        Section("Real world") {
            Toggle("Occlusion", isOn: $settings.isOcclusionOn)
            Picker("Occlusion from", selection: $settings.occlusionSource) {
                ForEach(ARSettings.OcclusionSource.allCases) { Text($0.rawValue) }
            }
            .disabled(!isMetal)
            Picker("Occlusion margin", selection: $settings.occlusionBiasM) {
                ForEach(ARSettings.occlusionBiasesM, id: \.self) { Text("\(Int(($0 * 100).rounded())) cm") }
            }
            .disabled(!isMetal)
            Toggle("People occlusion", isOn: $settings.isPersonOcclusionOn)
            Toggle("Floor shadow", isOn: $settings.isShadowOn)
            Toggle("Match room light", isOn: $settings.isLightMatchingOn)
                .disabled(!isMetal)
            Toggle("Hide camera image", isOn: $settings.isCameraImageHidden)
            Toggle("Camera grain", isOn: $settings.isGrainOn)
            Toggle("Motion blur", isOn: $settings.isMotionBlurOn)
                .disabled(isMetal)
        }
    }
}
