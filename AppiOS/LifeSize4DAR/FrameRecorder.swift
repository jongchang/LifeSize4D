import ARKit
import Foundation

/// Writes one CSV row per RealityKit scene update to Documents (`frames-<time>.csv`). One file = one set of settings.
/// Recording is automatic; a file stops after `maximumFrameCount` rows.
@MainActor final class FrameRecorder {
    private static let columns = "frame,clock_s,clockDt_ms,sceneDt_ms,arTimestamp_s,tracking,camX,camY,camZ,quatX,quatY,quatZ,"
        + "quatW,ambientIntensity,ambientTemperature_K,t,splats,renderingStatus,thermal,"
        + "updateEncode_ms,updateGPU_ms,skippedUpdates"
    private static let millisecondsPerSecond = 1000.0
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

    func append(clock: CFTimeInterval, sceneDeltaTime: TimeInterval, frame: ARFrame?, time: Float, splatCount: Int,
                renderingStatus: String, liveSplats: LiveSplats?) {
        guard frameIndex < Self.maximumFrameCount else { return }
        let clockDelta = lastClock.map { (clock - $0) * Self.millisecondsPerSecond } ?? 0
        lastClock = clock
        let position = frame?.camera.transform.columns.3 ?? .zero
        let rotation = frame.map { simd_quatf($0.camera.transform).vector } ?? .zero
        let light = frame?.lightEstimate
        let fields: [String] = [
            "\(frameIndex)", String(format: "%.6f", clock), String(format: "%.3f", clockDelta),
            String(format: "%.3f", sceneDeltaTime * Self.millisecondsPerSecond), String(format: "%.6f", frame?.timestamp ?? 0),
            Self.name(of: frame?.camera.trackingState),
            String(format: "%.5f,%.5f,%.5f", position.x, position.y, position.z),
            String(format: "%.6f,%.6f,%.6f,%.6f", rotation.x, rotation.y, rotation.z, rotation.w),
            String(format: "%.1f,%.0f", light?.ambientIntensity ?? 0, light?.ambientColorTemperature ?? 0),
            String(format: "%.5f", time), "\(splatCount)", renderingStatus.replacingOccurrences(of: ",", with: ""),
            Self.name(of: ProcessInfo.processInfo.thermalState),
            String(format: "%.3f,%.3f", liveSplats?.lastEncodeMs ?? 0, liveSplats?.lastGPUTimeMs ?? 0),
            "\(liveSplats?.skippedUpdateCount ?? 0)",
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
