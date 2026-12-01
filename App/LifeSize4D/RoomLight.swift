import ARKit
import Foundation
import Metal
import SplatCore

/// Turns ARKit environment probes into room-light readings (issue #15, DESIGN.md section 4 'Room light'): the cube
/// texture is reduced to its mean color on the GPU (`EnvironmentCubeAverager`), and the reading goes to the estimator in
/// `SharedRenderState`, which the render thread reads while 'Auto (room light)' is on. Readings are taken whether
/// Auto is on or not (one 16 x 16 x 6 reduction per probe update, at most every `minimumIntervalS`), so that the
/// reference is the current room the moment Auto is turned on.
final class RoomLightTracker: @unchecked Sendable {
    /// Probe updates closer together than this are skipped.
    private static let minimumIntervalS: TimeInterval = 0.25
    /// The room-light log line is written at most this often.
    private static let logIntervalS: TimeInterval = 1

    private let averager: EnvironmentCubeAverager
    private let commandQueue: MTLCommandQueue
    private let state: SharedRenderState
    private let lock = NSLock()
    private var isReducing = false
    private var lastStartTime: TimeInterval?
    private var lastLogTime: TimeInterval?
    private var hasLoggedMissingTexture = false

    init(splatRenderer: SplatRenderer, state: SharedRenderState) throws {
        averager = try EnvironmentCubeAverager(splatRenderer: splatRenderer)
        guard let queue = splatRenderer.device.makeCommandQueue() else {
            throw SplatRenderer.RendererError.allocationFailed
        }
        queue.label = "LifeSize4D room light"
        commandQueue = queue
        self.state = state
    }

    /// Takes one probe (from the WorldSensing task). Returns at once; the reading lands when the GPU is done.
    func handle(_ anchor: EnvironmentProbeAnchor) {
        let now = ProcessInfo.processInfo.systemUptime
        let shouldStart: Bool = lock.withLock {
            if isReducing { return false }
            if let lastStartTime, now - lastStartTime < Self.minimumIntervalS { return false }
            isReducing = true
            lastStartTime = now
            return true
        }
        guard shouldStart else { return }
        // The texture is nil when the room is too dark (ARKit); keep the last reading.
        guard let texture = anchor.environmentTexture, let commandBuffer = commandQueue.makeCommandBuffer(),
              let output = averager.encodeMean(of: texture, commandBuffer: commandBuffer) else {
            let shouldLog = lock.withLock {
                isReducing = false
                defer { hasLoggedMissingTexture = true }
                return !hasLoggedMissingTexture
            }
            if shouldLog { appLog("room light: probe without a usable cube texture (too dark?); keeping the last reading") }
            return
        }
        let scale = anchor.cameraScaleReference
        commandBuffer.addCompletedHandler { [self] buffer in
            // The texture lives as long as its anchor: keep the anchor until the GPU has read it.
            withExtendedLifetime(anchor) {}
            defer { lock.withLock { isReducing = false } }
            // A failed command buffer leaves the output undefined: no reading.
            guard buffer.status == .completed else {
                appLog("room light: reduction failed (\(buffer.error.map { "\($0)" } ?? "status \(buffer.status.rawValue)"))")
                return
            }
            guard let mean = EnvironmentCubeAverager.mean(from: output),
                  let reading = AmbientLightReading(meanDisplayP3: mean, cameraScaleReference: scale) else { return }
            let correction = state.addRoomLightReading(reading, time: now)
            let shouldLog: Bool = lock.withLock {
                guard lastLogTime.map({ now - $0 >= Self.logIntervalS }) ?? true else { return false }
                lastLogTime = now
                return true
            }
            if shouldLog {
                appLog(String(format: "room light: mean P3 (%.4f, %.4f, %.4f) x scale %.4f -> log2 L %+.2f, log2 R/B %+.3f "
                              + "| auto %+.2f EV, temperature %+.2f (%@)", mean.x, mean.y, mean.z, scale,
                              reading.log2Luminance, reading.log2RedOverBlue, correction.exposureEV, correction.temperature,
                              state.settings.isAutoLightEnabled ? "applied" : "off"))
            }
        }
        commandBuffer.commit()
    }
}
