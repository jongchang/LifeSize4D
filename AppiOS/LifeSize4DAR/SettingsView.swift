import SwiftUI

/// Every switch of the RealityKit checks (issue #85).
struct SettingsView: View {
    @Bindable var model: ARModel

    var body: some View {
        Form {
            FrameworkSection(model: model)
            ContentSection(model: model)
            SplatSection(settings: $model.settings)
            WorldSection(settings: $model.settings)
        }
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
            .disabled(model.settings.motion != .still)
            Button("Find splat limit") { Task { await model.probeSplatLimit() } }
                .disabled(model.isProbingSplatLimit)
            Button("Back to floor anchor", action: model.returnToFloorAnchor)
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

private struct WorldSection: View {
    @Binding var settings: ARSettings

    var body: some View {
        Section("Real world") {
            Toggle("Occlusion (LiDAR mesh)", isOn: $settings.isOcclusionOn)
            Toggle("Grounding shadow", isOn: $settings.isShadowOn)
            Toggle("People occlusion", isOn: $settings.isPersonOcclusionOn)
            Toggle("Camera grain", isOn: $settings.isGrainOn)
            Toggle("Motion blur", isOn: $settings.isMotionBlurOn)
            Toggle("Hide camera image", isOn: $settings.isCameraImageHidden)
        }
    }
}
