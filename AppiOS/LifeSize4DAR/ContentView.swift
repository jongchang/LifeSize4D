import SwiftUI

/// The AR view with a small status text and the buttons over it.
struct ContentView: View {
    private static let sheetOpacity = 0.35

    @Bindable var model: ARModel
    @State private var isShowingSettings = false
    /// Hides everything except the AR image, for screen recordings. A tap brings the controls back.
    @State private var isClean = false

    var body: some View {
        ZStack(alignment: .bottom) {
            FrameworkView(model: model)
                .ignoresSafeArea()
                .onTapGesture { isClean = false }
            if !isClean {
                ControlPanel(model: model, isShowingSettings: $isShowingSettings, isClean: $isClean)
            }
        }
        .onAppear { model.start() }
        .sheet(isPresented: $isShowingSettings) {
            SettingsView(model: model)
                // Always half height and see-through, so that the object stays in view while a switch is changed.
                .presentationDetents([.medium])
                .presentationContentInteraction(.scrolls)
                .presentationBackgroundInteraction(.enabled)
                .presentationBackground(.black.opacity(Self.sheetOpacity))
                .environment(\.colorScheme, .dark)
        }
    }
}

/// The framework that is on; black while switching.
struct FrameworkView: View {
    let model: ARModel

    var body: some View {
        switch model.framework {
        case .realityView: RealityViewScreen(model: model, settings: model.settings, isCapturing: model.isCapturing)
        case .arView: ARViewScreen(model: model, settings: model.settings, isCapturing: model.isCapturing)
        case .metal: MetalScreen(model: model, sessionKey: model.settings.sessionKey, renderScale: model.settings.renderScale,
                                 frameRate: model.settings.frameRate)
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
