import ARKit
import Foundation
import SplatCore

/// What one frame cost. Nil: nothing ran, or the framework does not tell. A RealityKit frame's own GPU time is in neither
/// group; use Instruments for it. Every value is of the frame of its row: a GPU time comes in a few frames later and is put
/// into the row of the frame that submitted the command buffer (`FrameRecorder`, issue #94).
struct FrameCosts {
    /// The command buffer a frame submitted, numbered by `GPUWork.begin(limit:)`.
    enum Submission {
        /// The 4D update handed to RealityKit (`LiveSplats`). Its GPU time goes into `updateGPUMs`.
        case update(UInt64)
        /// A whole frame of the Metal renderer (`MetalStage`). Its GPU time goes into `frameGPUMs`.
        case frame(UInt64)

        var number: UInt64 {
            switch self {
            case .update(let number), .frame(let number): return number
            }
        }
    }

    // The 4D update that is handed to RealityKit.
    var updateEncodeMs: Double?
    var updateGPUMs: Double?
    var skippedUpdateCount: Int?
    // A whole frame of the Metal renderer, CPU time without the wait for a drawable.
    var frameEncodeMs: Double?
    var sortMs: Double?
    var frameGPUMs: Double?
    var submission: Submission?
    /// How the Metal renderer drew the splats: the quality options it applied (`SplatRenderer.appliedQuality`). It differs
    /// from the chosen ones when their pipelines failed to build. Nil when no splats were drawn (issue #94).
    var appliedQuality: SplatQuality?

    /// Puts the GPU time of `submission` into its column.
    mutating func setSubmissionGPUTime(_ milliseconds: Double?) {
        switch submission {
        case .update: updateGPUMs = milliseconds
        case .frame: frameGPUMs = milliseconds
        case nil: break
        }
    }

    static let csvColumns = "updateEncode_ms,updateGPU_ms,skippedUpdates,frameEncode_ms,sort_ms,frameGPU_ms"

    var csvFields: String {
        func text(_ milliseconds: Double?) -> String { milliseconds.map { String(format: "%.3f", $0) } ?? "" }
        return [text(updateEncodeMs), text(updateGPUMs), skippedUpdateCount.map(String.init) ?? "", text(frameEncodeMs), text(sortMs),
                text(frameGPUMs)].joined(separator: ",")
    }
}

/// Writes one CSV row per RealityKit scene update or Metal frame to Documents (`frames-<time>.csv`). One file = one set of settings.
/// Recording is automatic; a file stops after `maximumFrameCount` rows.
///
/// A row that submitted a command buffer waits until its GPU time is in (usually two or three frames), so rows reach the
/// file a little late but in order. When the file closes, the rows still waiting are written without their GPU time.
@MainActor final class FrameRecorder {
    private static let columns = "frame,clock_s,clockDt_ms,sceneDt_ms,arTimestamp_s,tracking,camX,camY,camZ,quatX,quatY,quatZ,"
        + "quatW,ambientIntensity,ambientTemperature_K,grainIntensity,t,splats,renderingStatus,thermal,"
        + FrameCosts.csvColumns + ",requestedT,submission,appliedQuality"
    private static let maximumFrameCount = 3600      // one minute at 60 fps
    /// How many rows may wait for a GPU time: one second at 60 fps. At most three command buffers are in flight, so a row
    /// normally waits two or three frames; this only keeps a time that never comes from holding the file back.
    private static let maximumWaitingRows = 60

    /// A row whose GPU time may still come in.
    private struct PendingRow {
        /// The columns before the costs.
        let leading: String
        var costs: FrameCosts
        /// The columns after the costs.
        let trailing: String
    }

    let fileName = "frames-\(AppFiles.stamp()).csv"
    private let writer: LineWriter
    private var frameIndex = 0
    private var lastClock: CFTimeInterval?
    private var joiner = GPUTimeJoiner<PendingRow>(maximumWaitingRows: FrameRecorder.maximumWaitingRows)

    init(header: String) {
        writer = LineWriter(name: fileName)
        writer.write("# \(header)")
        writer.write(Self.columns)
    }

    /// `time`: the t of the splats handed to the renderer (column `t`). `requestedTime`: the t the clock or slider asked for
    /// (`requestedT`); they differ in a RealityKit row whose update was skipped (issue #94). `costs` are this frame's own.
    func append(clock: CFTimeInterval, sceneDeltaTime: TimeInterval, frame: ARFrame?, time: Float, requestedTime: Float,
                splatCount: Int, renderingStatus: String, costs: FrameCosts) {
        guard frameIndex < Self.maximumFrameCount else { return }
        let clockDelta = lastClock.map { (clock - $0) * millisecondsPerSecond } ?? 0
        lastClock = clock
        let position = frame?.camera.transform.columns.3 ?? .zero
        let rotation = frame.map { simd_quatf($0.camera.transform).vector } ?? .zero
        let light = frame?.lightEstimate
        let leading: [String] = [
            "\(frameIndex)", String(format: "%.6f", clock), String(format: "%.3f", clockDelta),
            String(format: "%.3f", sceneDeltaTime * millisecondsPerSecond), String(format: "%.6f", frame?.timestamp ?? 0 as Double),
            Self.name(of: frame?.camera.trackingState),
            String(format: "%.5f,%.5f,%.5f", position.x, position.y, position.z),
            String(format: "%.6f,%.6f,%.6f,%.6f", rotation.x, rotation.y, rotation.z, rotation.w),
            String(format: "%.1f,%.0f", Double(light?.ambientIntensity ?? 0), Double(light?.ambientColorTemperature ?? 0)),
            String(format: "%.3f", Double(frame?.cameraGrainIntensity ?? 0)),
            String(format: "%.5f", time), "\(splatCount)", renderingStatus.replacingOccurrences(of: ",", with: ""),
            Self.name(of: ProcessInfo.processInfo.thermalState),
        ]
        let trailing = [String(format: "%.5f", requestedTime), costs.submission.map { String($0.number) } ?? "",
                        costs.appliedQuality?.description ?? ""]
        let row = PendingRow(leading: leading.joined(separator: ","), costs: costs, trailing: trailing.joined(separator: ","))
        write(joiner.add(row, submission: costs.submission?.number))
        frameIndex += 1
    }

    /// The command buffers that finished since the last call (`GPUWork.takeFinished()`). Rows whose GPU time is now in are
    /// written.
    func addGPUTimes(_ finished: [GPUWork.Finished]) {
        for item in finished { write(joiner.complete(item.submission, gpuMs: item.gpuMs)) }
    }

    func finish() {
        write(joiner.flush())
        writer.close()
    }

    private func write(_ rows: [GPUTimeJoiner<PendingRow>.Joined]) {
        for joined in rows {
            var costs = joined.row.costs
            costs.setSubmissionGPUTime(joined.gpuMs)
            writer.write([joined.row.leading, costs.csvFields, joined.row.trailing].joined(separator: ","))
        }
    }

    private static func name(of state: ARCamera.TrackingState?) -> String {
        switch state {
        case .normal: return "normal"
        case .limited: return "limited"
        case .notAvailable: return "notAvailable"
        case nil: return "noFrame"
        }
    }

    private static func name(of state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        @unknown default: return "unknown"
        }
    }
}
