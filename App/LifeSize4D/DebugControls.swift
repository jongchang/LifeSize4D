import Foundation
import SwiftUI

// Developer switches of the control window, folded into "Debug" so that the capture-mode window shows only
// what a demo shot needs (issue #3). The switches themselves are unchanged (RenderSettings.swift).

// MARK: - Section

/// Collapsed "Debug" group. Starts expanded with LS4D_SHOW_DEBUG=1 (the visionOS simulator does not take
/// taps from the automation tools, so this is how the expanded state is captured there).
struct DebugSection: View {
    static let showDebugEnvironmentKey = "LS4D_SHOW_DEBUG"
    static var startsExpanded: Bool { ProcessInfo.processInfo.environment[showDebugEnvironmentKey] == "1" }

    @Environment(AppModel.self) private var appModel
    @State private var isExpanded = DebugSection.startsExpanded

    var body: some View {
        DisclosureGroup("Debug", isExpanded: $isExpanded) {
            DebugSwitchesView()
        }
        // Here and not in the folded content, so LS4D_HAND_LOG=1 starts even with Debug closed (issue #13).
        .task { await appModel.handRecorder.startIfRequested() }
    }
}

// MARK: - Switches

/// Immersive space, render switches (DESIGN.md section 9), render quality and the last frame log line.
struct DebugSwitchesView: View {
    private static let rowSpacing: CGFloat = 12

    @Environment(AppModel.self) private var appModel

    var body: some View {
        @Bindable var model = appModel
        VStack(alignment: .leading, spacing: Self.rowSpacing) {
            Toggle("Immersive space", isOn: $model.showImmersiveSpace)
            Toggle("Splat depth pass (reprojection, hand occlusion)", isOn: $model.settings.splatDepthPass)
            Toggle("Depth pass culling (same depth, fewer pixels)", isOn: $model.settings.isDepthCullEnabled)
                .disabled(!model.settings.splatDepthPass)
            EdgeDepthRow()
            Toggle("Room mesh occlusion", isOn: $model.settings.roomMeshOcclusion)
            Toggle("Contact shadow", isOn: $model.settings.contactShadow)
            Toggle("Solid (no fade at clip ends)", isOn: $model.settings.solidTemporalOpacity)
            Toggle("Floor grid", isOn: $model.settings.showFloorGrid)
            Toggle("Room mesh wireframe", isOn: $model.settings.showRoomMeshWireframe)
            // Room light (issue #15): the current room becomes the one 'Auto (room light)' adds nothing in.
            Button("Use this room as reference") {
                appModel.renderState.useCurrentRoomLightAsReference()
                appLog("room light: reference set from the window")
            }
            RenderQualityRow()
            StatusLine()
            Divider()
            HandRecordingControls()
        }
    }
}

/// 'Edge depth' (issue #50): gives the faint rim and the ghost a depth so the compositor keeps them. Disabled with a
/// note where the GPU cannot run it, and noted while it is on but some passes draw without it (for example the stencil
/// could not be allocated). The renderer finds both out while drawing, so the row checks once a second.
struct EdgeDepthRow: View {
    private static let refreshInterval: Duration = .seconds(1)
    private static let rowSpacing: CGFloat = 4

    @Environment(AppModel.self) private var appModel
    @State private var isSupported: Bool?
    @State private var skipReason: String?

    /// The caption under the toggle, or nil when edge depth runs as set.
    private var note: String? {
        if isSupported == false { return "Not supported here (see the edge depth log line)" }
        if let skipReason { return "On, but some passes drew without it: \(skipReason)" }
        return nil
    }

    var body: some View {
        @Bindable var model = appModel
        VStack(alignment: .leading, spacing: Self.rowSpacing) {
            Toggle("Edge depth (faint rim, ghost)", isOn: $model.settings.isEdgeDepthEnabled)
                .disabled(isSupported == false)
            if let note {
                Text(note)
                    .font(.caption)
            }
        }
        .task {
            while !Task.isCancelled {
                isSupported = appModel.renderState.isEdgeDepthSupported
                skipReason = appModel.renderState.edgeDepthSkipReason
                try? await Task.sleep(for: Self.refreshInterval)
            }
        }
    }
}

/// Compositor render quality (only takes effect with foveation, see FrameRenderer.swift). Continuous, as before.
struct RenderQualityRow: View {
    @Environment(AppModel.self) private var appModel

    var body: some View {
        @Bindable var model = appModel
        HStack {
            Text("Render quality")
            Slider(value: $model.settings.renderQuality, in: RenderSettings.renderQualityRange)
        }
    }
}

/// Last frame log line from the render thread, refreshed once a second while the group is open.
/// The refresh loop lives in `.task`, so it is tied to the view's lifetime and not restarted when the parent
/// re-renders (e.g. while a debug slider is dragged).
struct StatusLine: View {
    private static let refreshInterval: Duration = .seconds(1)
    private static let maxLines = 4

    @Environment(AppModel.self) private var appModel
    @State private var status = ""

    var body: some View {
        Text(status)
            .font(.caption.monospaced())
            .lineLimit(Self.maxLines)
            .task {
                while !Task.isCancelled {
                    status = appModel.renderState.status
                    try? await Task.sleep(for: Self.refreshInterval)
                }
            }
    }
}
