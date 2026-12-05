import SwiftUI

// "Floor marks" in the control window (issue #11): mark two tape points on the floor, then save the layout in their
// frame or restore a saved one. Folded by default so the capture-mode window (issue #3) stays short.

// MARK: - Section

/// Collapsed "Floor marks" group. Starts expanded when the simulator test hook (LS4D_MARKS) is set, so the
/// state can be captured there.
struct FloorRegistrationSection: View {
    static var startsExpanded: Bool {
        ProcessInfo.processInfo.environment[AppModel.floorMarksTestEnvironmentKey] != nil
    }

    @Environment(AppModel.self) private var appModel
    @State private var isExpanded = FloorRegistrationSection.startsExpanded

    var body: some View {
        DisclosureGroup("Floor marks", isExpanded: $isExpanded) {
            FloorRegistrationControlsView()
        }
        .task {
            appModel.refreshSavedLayoutState()
            await appModel.runFloorMarkTestIfRequested()
        }
    }
}

/// Input choice, mark / save / restore buttons, the dots switch and the status line.
struct FloorRegistrationControlsView: View {
    private static let rowSpacing: CGFloat = 8

    @Environment(AppModel.self) private var appModel

    var body: some View {
        VStack(alignment: .leading, spacing: Self.rowSpacing) {
            FloorMarkInputPicker()
            FloorMarkButtonsRow()
            FloorLayoutButtonsRow()
            Toggle("Show marks on the floor", isOn: Binding(get: { appModel.floorRegistration.showsMarks },
                                                            set: { appModel.setShowsFloorMarks($0) }))
            Text(appModel.floorRegistration.status)
                .font(.caption)
            if appModel.floorRegistration.isRestoreWaitingForTracking {
                Text("Position will update when tracking recovers.")
                    .font(.caption)
            }
        }
    }
}

// MARK: - Rows

/// Pinch (look at the mark and pinch) or head ray + "Mark here" (the fallback when the pinch ray is off).
struct FloorMarkInputPicker: View {
    @Environment(AppModel.self) private var appModel

    var body: some View {
        Picker("Input", selection: Binding(get: { appModel.floorRegistration.inputMode },
                                           set: { appModel.setFloorMarkInput($0) })) {
            ForEach(FloorRegistrationModel.InputMode.allCases) { mode in
                Text(mode.title).tag(mode)
            }
        }
        .pickerStyle(.segmented)
    }
}

/// "Mark floor points" / "Cancel", and "Mark here" while capturing with the head ray.
struct FloorMarkButtonsRow: View {
    @Environment(AppModel.self) private var appModel

    var body: some View {
        let registration = appModel.floorRegistration
        HStack {
            if registration.capture.isArmed {
                Button("Cancel") { appModel.cancelFloorMarks() }
                if registration.inputMode == .headRay {
                    Button("Mark here") { appModel.markFloorWithHeadRay() }
                }
            } else {
                Button("Mark floor points") { appModel.startFloorMarks() }
            }
        }
    }
}

/// Save the layout in the marks' frame, or restore the saved one (both need marks set in this run).
struct FloorLayoutButtonsRow: View {
    @Environment(AppModel.self) private var appModel

    var body: some View {
        let registration = appModel.floorRegistration
        HStack {
            Button("Save layout") { appModel.saveLayout() }
                .disabled(registration.frame == nil)
            Button("Restore layout") { appModel.restoreLayout() }
                .disabled(registration.frame == nil || !registration.hasSavedLayout)
        }
    }
}
