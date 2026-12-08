import SwiftUI

/// The AR view with a small status text and the buttons over it.
struct ContentView: View {
    @Bindable var model: ARModel
    @State private var isShowingSettings = false
    /// Hides everything except the AR image, for screen recordings. A tap brings the controls back.
    @State private var isClean = false

    var body: some View {
        ZStack(alignment: .bottom) {
            FrameworkView(model: model)
                .ignoresSafeArea()
                .onTapGesture {
                    isClean = false
                    isShowingSettings = false
                }
            if isShowingSettings {
                SettingsPanel(model: model, isShowing: $isShowingSettings)
            } else if !isClean {
                ControlPanel(model: model, isShowingSettings: $isShowingSettings, isClean: $isClean)
            }
        }
        .onAppear { model.start() }
    }
}

/// The settings over the lower half of the AR image. Not a system sheet: that looked hazy on the iPhone, and the object has to
/// stay clearly visible while a switch is changed.
private struct SettingsPanel: View {
    private static let heightFraction = 0.5
    private static let backgroundOpacity = 0.05

    let model: ARModel
    @Binding var isShowing: Bool

    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            Button("Done") { isShowing = false }
                .bold()
                .padding()
            SettingsView(model: model)
        }
        .containerRelativeFrame(.vertical) { height, _ in height * Self.heightFraction }
        .background(.black.opacity(Self.backgroundOpacity))
        .environment(\.colorScheme, .dark)
    }
}

/// The framework that is on; black while switching.
struct FrameworkView: View {
    let model: ARModel

    var body: some View {
        switch model.framework {
        case .realityView: RealityViewScreen(model: model, settings: model.settings, isCapturing: model.isCapturing)
        case .arView: ARViewScreen(model: model, settings: model.settings, isCapturing: model.isCapturing)
        case .metal: MetalScreen(model: model, sessionKey: model.settings.sessionKey)
        case nil: Color.black
        }
    }
}

struct ControlPanel: View {
    let model: ARModel
    @Binding var isShowingSettings: Bool
    @Binding var isClean: Bool

    var body: some View {
        VStack(alignment: .leading) {
            StatusText(model: model)
            ControlButtons(model: model, isShowingSettings: $isShowingSettings, isClean: $isClean)
        }
        .padding()
        .background(.thinMaterial, in: .rect(cornerRadius: 20))
        .padding()
    }
}

struct StatusText: View {
    let model: ARModel

    var body: some View {
        Text("""
            \(model.framework?.rawValue ?? "switching") · \(model.splatCount) splats · \(model.framesPerSecond) fps
            status: \(model.renderingStatus)
            \(model.message)
            """)
            .font(.caption.monospacedDigit())
    }
}

struct ControlButtons: View {
    let model: ARModel
    @Binding var isShowingSettings: Bool
    @Binding var isClean: Bool

    var body: some View {
        HStack {
            Button("Place", action: model.place)
            Button("Capture", action: model.capture).disabled(model.isCapturing)
            Button("Hide") { isClean = true }
            Button("Settings") { isShowingSettings.toggle() }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }
}
