import ARKit
import Foundation
import SplatCore

/// Writes one CSV row per drawable to the app's Documents folder (issue #4, DESIGN.md section 9).
/// On with `LS4D_CSV=1`; `LS4D_CSV_FRAMES=N` stops each file after N frames. A new file starts when the depth
/// pass or the applied render quality changes (`FrameCSVGate`). Files: `frames-<launch time>-<segment>.csv`.
///
/// Threads: `beginFrame` is called on the render thread only; `append` from Metal completion handlers. Files are
/// opened, written and closed on one serial queue, so the render thread does no file I/O.
final class FrameRecorder: @unchecked Sendable {
    static let enabledEnvironmentKey = "LS4D_CSV"
    static let framesPerFileEnvironmentKey = "LS4D_CSV_FRAMES"
    static let filePrefix = "frames"
    /// Written for an anchor-less frame in the trackingState column.
    static let noAnchorName = "noAnchor"

    private let info: FrameRunInfo
    private let directory: URL
    private let launchStamp: String
    private let queue = DispatchQueue(label: "LifeSize4D.frameCSV", qos: .utility)

    // Render thread only.
    private var gate: FrameCSVGate

    // Serial queue only.
    private var fileHandle: FileHandle?
    private var openSegment = 0
    private var droppedRowCount = 0

    /// Returns nil unless `LS4D_CSV=1`.
    static func fromEnvironment(info: FrameRunInfo,
                                environment: [String: String] = ProcessInfo.processInfo.environment) -> FrameRecorder? {
        guard environment[enabledEnvironmentKey] == "1" else { return nil }
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            appLog("frame CSV: no Documents folder, recording off")
            return nil
        }
        let framesPerFile = environment[framesPerFileEnvironmentKey].flatMap(Int.init)
        return FrameRecorder(info: info, directory: documents, framesPerFile: framesPerFile)
    }

    private init(info: FrameRunInfo, directory: URL, framesPerFile: Int?) {
        self.info = info
        self.directory = directory
        gate = FrameCSVGate(framesPerFile: framesPerFile)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        // Milliseconds: reopening the immersive space starts a new recorder at segment 1, possibly in the same second.
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        launchStamp = formatter.string(from: Date())
        appLog("frame CSV: on, \(directory.path)/\(Self.filePrefix)-\(launchStamp)-<n>.csv, "
               + "frames per file \(gate.framesPerFile.map(String.init) ?? "unlimited")")
    }

    // MARK: - Render thread

    /// Call once per rendered frame. Returns the file number to tag this frame's rows with, or nil to skip the frame.
    func beginFrame(_ conditions: FrameRunConditions) -> Int? {
        switch gate.next(conditions) {
        case .skip:
            return nil
        case let .record(segment, startsNewFile):
            if startsNewFile { openFile(segment: segment, conditions: conditions) }
            return segment
        }
    }

    // MARK: - Any thread

    /// Queues one row. Rows of a file that is no longer open (late completion handlers) are dropped.
    func append(_ sample: FrameSample, segment: Int) {
        queue.async { [self] in
            guard segment == openSegment, let fileHandle else {
                droppedRowCount += 1
                return
            }
            write(FrameCSV.row(sample), to: fileHandle)
        }
    }

    // MARK: - Serial queue

    private func openFile(segment: Int, conditions: FrameRunConditions) {
        let startedAt = Self.isoTimestamp(Date())
        queue.async { [self] in
            closeFile()
            let url = directory.appendingPathComponent("\(Self.filePrefix)-\(launchStamp)-\(segment).csv")
            let header = FrameCSV.header(info: info, conditions: conditions, segment: segment, startedAt: startedAt)
            guard FileManager.default.createFile(atPath: url.path, contents: Data(header.utf8)),
                  let handle = try? FileHandle(forWritingTo: url) else {
                appLog("frame CSV: cannot create \(url.path)")
                return
            }
            do {
                try handle.seekToEnd()
            } catch {
                appLog("frame CSV: \(url.lastPathComponent): \(error)")
                try? handle.close()
                return
            }
            fileHandle = handle
            openSegment = segment
            appLog("frame CSV: file \(segment) \(url.lastPathComponent) depthPass \(conditions.isDepthPassEnabled) "
                   + "depthCull \(conditions.isDepthCullEnabled) "
                   + "quality \(conditions.renderQuality.map { String(format: "%.2f", $0) } ?? "none")")
        }
    }

    private func closeFile() {
        guard let fileHandle else { return }
        try? fileHandle.close()
        self.fileHandle = nil
        if droppedRowCount > 0 {
            appLog("frame CSV: file \(openSegment) closed, \(droppedRowCount) late rows dropped so far")
        }
    }

    private func write(_ line: String, to handle: FileHandle) {
        do {
            try handle.write(contentsOf: Data(line.utf8))
        } catch {
            appLog("frame CSV: write failed (\(error)), recording off")
            try? handle.close()
            fileHandle = nil
            openSegment = 0
        }
    }

    // MARK: - Values

    static func isoTimestamp(_ date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }

    /// Modification time of the app binary. Assumed to be the build time also after install (DESIGN.md section 9).
    static func buildTime() -> String {
        guard let url = Bundle.main.executableURL,
              let date = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate else {
            return "unknown"
        }
        return isoTimestamp(date)
    }

    static func osVersion() -> String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
    }

    /// Hardware model such as `RealityDevice14,1`; in the simulator, the simulated model plus ` simulator`.
    static func deviceModel() -> String {
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] {
            return "\(simulated) simulator"
        }
        var systemInfo = utsname()
        uname(&systemInfo)
        return withUnsafeBytes(of: &systemInfo.machine) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
    }

    static func thermalStateName(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        @unknown default: return "unknown"
        }
    }

    static func trackingStateName(_ anchor: DeviceAnchor?) -> String {
        guard let anchor else { return noAnchorName }
        switch anchor.trackingState {
        case .untracked: return "untracked"
        case .orientationTracked: return "orientationTracked"
        case .tracked: return "tracked"
        @unknown default: return "unknown"
        }
    }
}
