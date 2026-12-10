import ARKit
import Foundation

/// What one frame cost. Nil: nothing ran, or the framework does not tell. A RealityKit frame's own GPU time is in neither
/// group; use Instruments for it.
struct FrameCosts {
    // The 4D update that is handed to RealityKit.
    var updateEncodeMs: Double?
    var updateGPUMs: Double?
    var skippedUpdateCount: Int?
    // A whole frame of the Metal renderer, CPU time without the wait for a drawable. The GPU time is of an earlier frame.
    var frameEncodeMs: Double?
    var sortMs: Double?
    var frameGPUMs: Double?

    static let csvColumns = "updateEncode_ms,updateGPU_ms,skippedUpdates,frameEncode_ms,sort_ms,frameGPU_ms"

    var csvFields: String {
        func text(_ milliseconds: Double?) -> String { milliseconds.map { String(format: "%.3f", $0) } ?? "" }
        return [text(updateEncodeMs), text(updateGPUMs), skippedUpdateCount.map(String.init) ?? "", text(frameEncodeMs), text(sortMs),
                text(frameGPUMs)].joined(separator: ",")
    }
}

/// Writes one CSV row per RealityKit scene update or Metal frame to Documents (`frames-<time>.csv`). One file = one set of settings.
/// Recording is automatic; a file stops after `maximumFrameCount` rows.
@MainActor final class FrameRecorder {
    private static let columns = "frame,clock_s,clockDt_ms,sceneDt_ms,arTimestamp_s,tracking,camX,camY,camZ,quatX,quatY,quatZ,"
        + "quatW,ambientIntensity,ambientTemperature_K,grainIntensity,t,splats,renderingStatus,thermal,"
        + FrameCosts.csvColumns + ",requestedT"
    private static let maximumFrameCount = 3600      // one minute at 60 fps

    let fileName = "frames-\(AppFiles.stamp()).csv"
    private let writer: LineWriter
    private var frameIndex = 0
    private var lastClock: CFTimeInterval?

    init(header: String) {
        writer = LineWriter(name: fileName)
        writer.write("# \(header)")
        writer.write(Self.columns)
    }

    /// `time`: the t of the splats handed to the renderer (column `t`). `requestedTime`: the t the clock or slider asked for
    /// (`requestedT`); they differ in a RealityKit row whose update was skipped (issue #94).
    func append(clock: CFTimeInterval, sceneDeltaTime: TimeInterval, frame: ARFrame?, time: Float, requestedTime: Float,
                splatCount: Int, renderingStatus: String, costs: FrameCosts) {
        guard frameIndex < Self.maximumFrameCount else { return }
        let clockDelta = lastClock.map { (clock - $0) * millisecondsPerSecond } ?? 0
        lastClock = clock
        let position = frame?.camera.transform.columns.3 ?? .zero
        let rotation = frame.map { simd_quatf($0.camera.transform).vector } ?? .zero
        let light = frame?.lightEstimate
        let fields: [String] = [
            "\(frameIndex)", String(format: "%.6f", clock), String(format: "%.3f", clockDelta),
            String(format: "%.3f", sceneDeltaTime * millisecondsPerSecond), String(format: "%.6f", frame?.timestamp ?? 0 as Double),
            Self.name(of: frame?.camera.trackingState),
            String(format: "%.5f,%.5f,%.5f", position.x, position.y, position.z),
            String(format: "%.6f,%.6f,%.6f,%.6f", rotation.x, rotation.y, rotation.z, rotation.w),
            String(format: "%.1f,%.0f", Double(light?.ambientIntensity ?? 0), Double(light?.ambientColorTemperature ?? 0)),
            String(format: "%.3f", Double(frame?.cameraGrainIntensity ?? 0)),
            String(format: "%.5f", time), "\(splatCount)", renderingStatus.replacingOccurrences(of: ",", with: ""),
            Self.name(of: ProcessInfo.processInfo.thermalState),
            costs.csvFields,
            String(format: "%.5f", requestedTime),
        ]
        writer.write(fields.joined(separator: ","))
        frameIndex += 1
    }

    func finish() { writer.close() }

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
