import ARKit
import Foundation
import SplatCore

// Hand joint log (issue #13): both hands' 27 joints per hand-anchor update, to Documents/hands-<time>-<tags>.csv.
// Data for evaluating thumb micro-gestures after the device is returned. Format: SplatCore/HandJointTelemetry.swift.
//
// Hand tracking runs in its own ARKitSession that exists only while recording, so the app asks for the
// hand-tracking permission on the first "Start" and not at launch. Hand anchors arrive only while the immersive
// space is open.

// MARK: - Recorder

@Observable
final class HandRecorder {
    /// LS4D_HAND_LOG=1 starts recording when the window appears (for testing without tapping; on the simulator it
    /// logs the joint-name check and "not supported").
    static let autoStartEnvironmentKey = "LS4D_HAND_LOG"

    var conditions = HandRecordingConditions()
    private(set) var isRecording = false
    private(set) var isStarting = false
    private(set) var status = "Not recording."

    @ObservationIgnored private var session: ARKitSession?
    @ObservationIgnored private var updatesTask: Task<Void, Never>?
    @ObservationIgnored private var writer: HandCSVWriter?
    @ObservationIgnored private var hasCheckedAutoStart = false
    /// Rows of the last file when it was stopped, so the window keeps showing it.
    private var stoppedRowCount = 0

    /// Rows written so far in the current (or last) file, read by the window once a second.
    var rowCount: Int { writer?.rowCount ?? stoppedRowCount }

    /// "Start": checks the joint order, asks for hand tracking, opens the file and records every hand update.
    @MainActor
    func start() async {
        guard !isRecording, !isStarting else { return }
        isStarting = true
        defer { isStarting = false }

        // The CSV columns follow JointName's declaration order; check it against the SDK header list.
        let names = HandSkeleton.JointName.allCases.map { "\($0)" }
        let mismatched = HandJointCSV.mismatchedJointNames(names)
        appLog(mismatched.isEmpty
               ? "hand log: joint order matches the CSV columns (\(names.count) joints)"
               : "hand log: joint names differ from the CSV columns: \(mismatched.joined(separator: "; "))")
        guard names.count == HandJointCSV.jointNames.count else {
            status = "ARKit reports \(names.count) joints, the CSV expects \(HandJointCSV.jointNames.count)."
            return
        }
        guard HandTrackingProvider.isSupported else {
            appLog("hand log: HandTrackingProvider.isSupported = false, not recording")
            status = "Hand tracking is not supported here (simulator)."
            return
        }

        let session = ARKitSession()
        let authorization = await session.requestAuthorization(for: HandTrackingProvider.requiredAuthorizations)
        guard authorization.values.allSatisfy({ $0 == .allowed }) else {
            appLog("hand log: hand tracking authorization \(authorization)")
            status = "Hand tracking is not allowed (Settings > Privacy)."
            return
        }
        let provider = HandTrackingProvider()
        do {
            try await session.run([provider])
        } catch {
            appLog("hand log: ARKitSession.run failed: \(error)")
            status = "Hand tracking did not start: \(error.localizedDescription)"
            return
        }
        guard let writer = HandCSVWriter.create(conditions: conditions) else {
            session.stop()
            status = "Cannot create the CSV file."
            return
        }
        self.session = session
        self.writer = writer
        stoppedRowCount = 0
        isRecording = true
        status = "Recording \(writer.fileName)"
        appLog("hand log: recording \(writer.fileName) | \(conditions.tag)")
        updatesTask = Task.detached(priority: .utility) { [weak self] in
            for await update in provider.anchorUpdates {
                guard !Task.isCancelled else { return }
                guard update.event != .removed else { continue }
                writer.append(HandJointCSV.row(Self.sample(update)))
            }
            // The updates ended without "Stop" (session stopped by the system, permission revoked).
            guard !Task.isCancelled else { return }
            await self?.updatesEnded()
        }
    }

    /// "Stop": ends the session and closes the file.
    @MainActor
    func stop() {
        guard isRecording else { return }
        updatesTask?.cancel()
        updatesTask = nil
        session?.stop()
        session = nil
        isRecording = false
        guard let writer else { return }
        stoppedRowCount = writer.rowCount
        self.writer = nil
        status = "Stopped: \(writer.fileName)"
        writer.close { [weak self] rows in
            appLog("hand log: stopped, \(rows) rows in \(writer.fileName)")
            // The count read above can miss rows still queued; show the final one.
            Task { @MainActor in self?.stoppedRowCount = rows }
        }
    }

    @MainActor
    private func updatesEnded() {
        guard isRecording else { return }
        appLog("hand log: hand updates ended without Stop (session stopped or permission revoked)")
        stop()
        status = "Hand tracking stopped. " + status
    }

    /// Simulator / hands-free hook: LS4D_HAND_LOG=1 starts once per launch.
    @MainActor
    func startIfRequested() async {
        guard !hasCheckedAutoStart else { return }
        hasCheckedAutoStart = true
        guard ProcessInfo.processInfo.environment[Self.autoStartEnvironmentKey] == "1" else { return }
        appLog("hand log: starting (\(Self.autoStartEnvironmentKey)=1)")
        await start()
    }

    // MARK: Sample

    private static func sample(_ update: AnchorUpdate<HandAnchor>) -> HandJointSample {
        let anchor = update.anchor
        let joints = anchor.handSkeleton.map { skeleton in
            HandSkeleton.JointName.allCases.map { name in
                let joint = skeleton.joint(name)
                return (transform: joint.anchorFromJointTransform, isTracked: joint.isTracked)
            }
        }
        var fidelity = ""
        if #available(visionOS 26.0, *) { fidelity = "\(anchor.fidelity)" }
        return HandJointSample(timestamp: update.timestamp, hand: anchor.chirality == .left ? "left" : "right",
                               isHandTracked: anchor.isTracked, fidelity: fidelity,
                               originFromAnchor: anchor.originFromAnchorTransform, jointTransforms: joints)
    }
}

// MARK: - File writer

/// One hand CSV file. Rows are written on a serial queue so the ARKit update loop does no file I/O.
final class HandCSVWriter: @unchecked Sendable {
    let fileName: String
    private let queue = DispatchQueue(label: "LifeSize4D.handCSV", qos: .utility)
    private let lock = NSLock()
    /// Serial queue only.
    private var handle: FileHandle?
    private var _rowCount = 0

    var rowCount: Int { lock.withLock { _rowCount } }

    /// Creates `Documents/hands-<time>-<tags>.csv` with its header, or returns nil.
    static func create(conditions: HandRecordingConditions) -> HandCSVWriter? {
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            appLog("hand log: no Documents folder")
            return nil
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        // Milliseconds: Stop and Start in the same second must not reuse (and overwrite) the file name.
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        let name = HandJointCSV.fileName(stamp: formatter.string(from: Date()), conditions: conditions)
        let url = documents.appendingPathComponent(name)
        let header = HandJointCSV.header(conditions: conditions, startedAt: FrameRecorder.isoTimestamp(Date()),
                                         build: FrameRecorder.buildTime(), os: FrameRecorder.osVersion(),
                                         device: FrameRecorder.deviceModel())
        guard FileManager.default.createFile(atPath: url.path, contents: Data(header.utf8)),
              let handle = try? FileHandle(forWritingTo: url) else {
            appLog("hand log: cannot create \(url.path)")
            return nil
        }
        do {
            try handle.seekToEnd()
        } catch {
            appLog("hand log: \(name): \(error)")
            try? handle.close()
            return nil
        }
        return HandCSVWriter(fileName: name, handle: handle)
    }

    private init(fileName: String, handle: FileHandle) {
        self.fileName = fileName
        self.handle = handle
    }

    /// Queues one row (newline included). Rows after `close` are dropped.
    func append(_ line: String) {
        queue.async { [self] in
            guard let handle else { return }
            do {
                try handle.write(contentsOf: Data(line.utf8))
                lock.withLock { _rowCount += 1 }
            } catch {
                appLog("hand log: write failed (\(error)), recording off")
                try? handle.close()
                self.handle = nil
            }
        }
    }

    /// Closes the file after the queued rows and reports how many rows it has.
    func close(completion: @escaping @Sendable (Int) -> Void) {
        queue.async { [self] in
            try? handle?.close()
            handle = nil
            completion(rowCount)
        }
    }
}
