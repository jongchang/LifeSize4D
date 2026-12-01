import SplatCore
import SwiftUI

// "Hand joint log" inside the window's Debug group (issue #13): condition tags, Start / Stop, rows written.
// A data tool, not part of the capture-mode window, so it lives under Debug (issue #3).

// MARK: - Section

struct HandRecordingControls: View {
    private static let rowSpacing: CGFloat = 8

    @Environment(AppModel.self) private var appModel

    var body: some View {
        VStack(alignment: .leading, spacing: Self.rowSpacing) {
            Text("Hand joint log").font(.headline)
            HandConditionPickers()
            HandRecordingButtonRow()
            Text(appModel.handRecorder.status)
                .font(.caption)
        }
    }
}

// MARK: - Rows

/// Lighting, ring and sleeve tags (written in the file name and header). Fixed while recording.
struct HandConditionPickers: View {
    private static let rowSpacing: CGFloat = 6

    @Environment(AppModel.self) private var appModel

    var body: some View {
        @Bindable var recorder = appModel.handRecorder
        VStack(alignment: .leading, spacing: Self.rowSpacing) {
            Picker("Lighting", selection: $recorder.conditions.lighting) {
                ForEach(HandRecordingConditions.Lighting.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            Picker("Ring", selection: $recorder.conditions.ring) {
                ForEach(HandRecordingConditions.Ring.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            Picker("Sleeve", selection: $recorder.conditions.sleeve) {
                ForEach(HandRecordingConditions.Sleeve.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
        }
        .pickerStyle(.segmented)
        .disabled(recorder.isRecording || recorder.isStarting)
    }
}

/// Start / Stop and the row count, refreshed once a second while recording.
struct HandRecordingButtonRow: View {
    private static let refreshInterval: Duration = .seconds(1)

    @Environment(AppModel.self) private var appModel
    @State private var rowCount = 0

    var body: some View {
        let recorder = appModel.handRecorder
        HStack {
            if recorder.isRecording {
                Button("Stop") { recorder.stop() }
            } else {
                Button("Start") { Task { await recorder.start() } }
                    .disabled(recorder.isStarting)
            }
            // While recording: polled once a second. Stopped: the final count (observed).
            Text("\(recorder.isRecording ? rowCount : recorder.rowCount) rows")
                .font(.body.monospacedDigit())
        }
        .task(id: recorder.isRecording) {
            while !Task.isCancelled {
                rowCount = recorder.rowCount
                guard recorder.isRecording else { return }
                try? await Task.sleep(for: Self.refreshInterval)
            }
        }
    }
}
