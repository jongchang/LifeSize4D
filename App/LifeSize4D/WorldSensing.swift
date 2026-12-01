import ARKit
import Foundation
import Metal
import SplatCore
import simd

/// ARKit providers, enabled only where they are supported (DESIGN.md section 10).
/// Device: world tracking + floor planes + room mesh (+ hand tracking later).
/// Simulator: world tracking only; the floor falls back to a fake floor.
final class WorldSensing: @unchecked Sendable {
    struct Support: CustomStringConvertible {
        var worldTracking = false
        var planeDetection = false
        var sceneReconstruction = false
        var handTracking = false
        /// EnvironmentLightEstimationProvider (room light, issue #15).
        var lightEstimation = false

        var description: String {
            "world=\(worldTracking) plane=\(planeDetection) mesh=\(sceneReconstruction) hand=\(handTracking) "
                + "light=\(lightEstimation)"
        }
    }

    enum FloorSource: String { case planeDetection, fakeOrigin, fakeBelowHead, unknown }

    let support: Support
    private let session = ARKitSession()
    private let worldTracking: WorldTrackingProvider?
    private let planeDetection: PlaneDetectionProvider?
    private let sceneReconstruction: SceneReconstructionProvider?
    private let lightEstimation: EnvironmentLightEstimationProvider?
    private let device: MTLDevice
    private var _onEnvironmentProbe: (@Sendable (EnvironmentProbeAnchor) -> Void)?

    /// Whether this device can estimate the room light (for the window; the same check as `support.lightEstimation`).
    static var isLightEstimationSupported: Bool { EnvironmentLightEstimationProvider.isSupported }

    private let lock = NSLock()
    private var floorPlanes: [UUID: (y: Float, area: Float)] = [:]
    private var meshes: [UUID: OccluderMesh] = [:]
    private var fakeFloorY: Float?
    private var _runError: String?

    init(device: MTLDevice) {
        self.device = device
        // Run-time checks, not #if targetEnvironment(simulator): the same binary logic runs everywhere.
        let support = Support(worldTracking: WorldTrackingProvider.isSupported,
                              planeDetection: PlaneDetectionProvider.isSupported,
                              sceneReconstruction: SceneReconstructionProvider.isSupported,
                              handTracking: HandTrackingProvider.isSupported,
                              lightEstimation: EnvironmentLightEstimationProvider.isSupported)
        self.support = support
        worldTracking = support.worldTracking ? WorldTrackingProvider() : nil
        planeDetection = support.planeDetection ? PlaneDetectionProvider(alignments: [.horizontal]) : nil
        sceneReconstruction = support.sceneReconstruction ? SceneReconstructionProvider() : nil
        lightEstimation = support.lightEstimation ? EnvironmentLightEstimationProvider() : nil
        // TODO(opus): HandTrackingProvider for placing objects and drawing floor paths (G5/G6).
    }

    var runError: String? { lock.withLock { _runError } }

    /// Called on an ARKit task with every added or updated environment probe (room light, issue #15). Set it before
    /// `start()`.
    var onEnvironmentProbe: (@Sendable (EnvironmentProbeAnchor) -> Void)? {
        get { lock.withLock { _onEnvironmentProbe } }
        set { lock.withLock { _onEnvironmentProbe = newValue } }
    }

    /// Requests authorization and starts the providers. If world sensing is denied, falls back to
    /// world tracking only (fake floor, no occlusion).
    func start() async {
        var providers: [any DataProvider] = []
        if let worldTracking { providers.append(worldTracking) }
        var sensing: [any DataProvider] = []
        if let planeDetection { sensing.append(planeDetection) }
        if let sceneReconstruction { sensing.append(sceneReconstruction) }
        // Light estimation needs the same world-sensing permission (checked here rather than assumed).
        if let lightEstimation {
            let needed = EnvironmentLightEstimationProvider.requiredAuthorizations
            if needed.isEmpty {
                providers.append(lightEstimation)
            } else if needed.allSatisfy({ $0 == .worldSensing }) {
                sensing.append(lightEstimation)
            } else {
                lock.withLock { _runError = "light estimation needs \(needed); not started" }
            }
        }

        if !sensing.isEmpty {
            let result = await session.requestAuthorization(for: [.worldSensing])
            if result[.worldSensing] == .allowed {
                providers.append(contentsOf: sensing)
            } else {
                lock.withLock { _runError = "worldSensing authorization: \(String(describing: result[.worldSensing]))" }
                sensing = []
            }
        }
        guard !providers.isEmpty else {
            lock.withLock { _runError = "no ARKit provider is supported here" }
            return
        }
        do {
            try await session.run(providers)
        } catch {
            lock.withLock { _runError = "ARKitSession.run failed: \(error)" }
            return
        }
        if !sensing.isEmpty, let planeDetection {
            Task { await self.consumePlanes(planeDetection) }
        }
        if !sensing.isEmpty, let sceneReconstruction {
            Task { await self.consumeMeshes(sceneReconstruction) }
        }
        if let lightEstimation, providers.contains(where: { $0 === lightEstimation }) {
            Task { await self.consumeEnvironmentProbes(lightEstimation) }
        }
    }

    func stop() {
        session.stop()
    }

    func queryDeviceAnchor(atTimestamp time: TimeInterval) -> DeviceAnchor? {
        worldTracking?.queryDeviceAnchor(atTimestamp: time)
    }

    // MARK: Floor

    private func consumePlanes(_ provider: PlaneDetectionProvider) async {
        for await update in provider.anchorUpdates {
            let anchor = update.anchor
            let isFloor: Bool
            if #available(visionOS 26.0, *) {
                isFloor = anchor.surfaceClassification == .floor
            } else {
                isFloor = anchor.classification == .floor
            }
            lock.withLock {
                if update.event == .removed || !isFloor {
                    floorPlanes[anchor.id] = nil
                } else {
                    let extent = anchor.geometry.extent
                    floorPlanes[anchor.id] = (y: anchor.originFromAnchorTransform.columns.3.y,
                                              area: extent.width * extent.height)
                }
            }
        }
    }

    /// Floor height in world space. Real floor plane if one was detected (the largest one);
    /// otherwise a fake floor: y = 0 if the head is plausibly above it, else 1.6 m below the first head pose.
    func floorY(headPosition: SIMD3<Float>?) -> (y: Float, source: FloorSource) {
        lock.withLock {
            if let best = floorPlanes.values.max(by: { $0.area < $1.area }) {
                return (best.y, .planeDetection)
            }
            if let fakeFloorY {
                return (fakeFloorY, fakeFloorY == 0 ? .fakeOrigin : .fakeBelowHead)
            }
            guard let head = headPosition else { return (0, .unknown) }
            let y: Float = head.y > 0.3 ? 0 : head.y - 1.6
            fakeFloorY = y
            return (y, y == 0 ? .fakeOrigin : .fakeBelowHead)
        }
    }

    // MARK: Room light (device only)

    private func consumeEnvironmentProbes(_ provider: EnvironmentLightEstimationProvider) async {
        for await update in provider.anchorUpdates where update.event != .removed {
            onEnvironmentProbe?(update.anchor)
        }
    }

    // MARK: Room mesh (device only)

    private func consumeMeshes(_ provider: SceneReconstructionProvider) async {
        for await update in provider.anchorUpdates {
            let anchor = update.anchor
            if update.event == .removed {
                lock.withLock { meshes[anchor.id] = nil }
                continue
            }
            // Copy into our own buffers: mesh updates are a few per second, and the copy keeps the
            // render thread independent of ARKit's buffer lifetime.
            let vertices = anchor.geometry.vertices
            let faces = anchor.geometry.faces
            guard faces.primitive == .triangle, vertices.count > 0, faces.count > 0,
                  let vb = device.makeBuffer(bytes: vertices.buffer.contents().advanced(by: vertices.offset),
                                             length: vertices.count * vertices.stride, options: .storageModeShared),
                  let ib = device.makeBuffer(bytes: faces.buffer.contents(),
                                             length: faces.count * 3 * faces.bytesPerIndex, options: .storageModeShared) else {
                continue
            }
            let mesh = OccluderMesh(vertexBuffer: vb, vertexStride: vertices.stride, indexBuffer: ib,
                                    indexCount: faces.count * 3,
                                    indexType: faces.bytesPerIndex == 2 ? .uint16 : .uint32,
                                    transform: anchor.originFromAnchorTransform)
            lock.withLock { meshes[anchor.id] = mesh }
        }
    }

    func occluderMeshes() -> [OccluderMesh] {
        lock.withLock { Array(meshes.values) }
    }

    var floorPlaneCount: Int { lock.withLock { floorPlanes.count } }
    var meshAnchorCount: Int { lock.withLock { meshes.count } }
}
