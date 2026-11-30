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
