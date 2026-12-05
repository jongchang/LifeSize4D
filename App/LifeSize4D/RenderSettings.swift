import Foundation
import SplatCore

/// Switches that trade quality for frame time (DESIGN.md section 9). The device is an M2 Vision Pro; the defaults
/// follow the device frame CSVs of 2026-12-01 (90 Hz held with every switch on).
struct RenderSettings: Sendable {
    /// Splat depth pass (DESIGN.md section 5, step 4). About 43% of the GPU time on the Mac benchmark, but on the
    /// device GPU p95 is 7.5-7.6 ms off and 7.9-8.9 ms on, inside the 11.1 ms frame (DESIGN.md section 9). Off:
    /// reprojection and hand occlusion only see the room-mesh depth, and the compositor drops the object in square
    /// blocks where no room mesh is behind it (glass, far away, mesh holes). On by default; `LS4D_DEPTH_PASS=0` turns it off.
    var splatDepthPass = true
    /// Depth pass culling (issue #5, DESIGN.md section 5): same depth with fewer fragments. Only matters with
    /// `splatDepthPass`; a switch so the device can compare depth pass with and without it in one run.
    var isDepthCullEnabled = false
    /// Edge depth (issue #50, DESIGN.md section 5 'Edge depth'): pixels with color but no depth (the soft rim below the
    /// depth pass threshold, the ghost layer) get the view depth of their object's centroid, so the compositor does not
    /// drop them in blocks where no room mesh is behind the object. Pixels that already have depth keep it. On by
    /// default for the same reason as the depth pass (D84); `LS4D_EDGE_DEPTH=0` turns it off. Needs an Apple GPU
    /// (programmable blending); elsewhere it stays off and Debug says so.
    var isEdgeDepthEnabled = true
    /// Compositor render quality in [0, 1] (visionOS 26+). Lower = fewer pixels per eye.
    var renderQuality: Float = 0.5
    static let renderQualityRange: ClosedRange<Float> = 0...1
    var foveation = true
    /// Real furniture hides virtual objects (needs SceneReconstruction; device only).
    var roomMeshOcclusion = true
    var contactShadow = true
    /// Grid on the floor plane. On by default where there is no real floor detection (simulator).
    var showFloorGrid = false
    /// Tinted wireframe of the room mesh, to check that it lines up with the room.
    var showRoomMeshWireframe = false
    /// Added to the projected covariance diagonal, in px^2 (web viewer: 0, 3DGS reference: 0.3).
    var lowPassPx2: Float = 0
    /// Ignore the temporal opacity for assets whose trbf is the same for every splat (DESIGN.md
    /// section 8). Off = the web look: the whole object fades to 37% at t = 0 and t = 1.
    var solidTemporalOpacity = true
    /// Depth pass keeps fragments at least this opaque.
    var depthAlphaThreshold: Float = 0.35

    // MARK: - Color adjustment (match the object to the room lighting; color only, alpha and depth unchanged)

    static let defaultExposureEV: Float = 0
    static let defaultColorTemperature: Float = ColorAdjustment.neutral.temperature
    static let defaultSaturation: Float = ColorAdjustment.neutral.saturation
    static let exposureEVRange: ClosedRange<Float> = -2...1
    static let colorTemperatureRange: ClosedRange<Float> = -1...1
    static let saturationRange: ClosedRange<Float> = 0...2

    /// Exposure in stops: the color is multiplied by 2^EV (0 = unchanged).
    var exposureEV = RenderSettings.defaultExposureEV
    /// White balance in [-1, 1]: + = warmer (more red, less blue), 0 = unchanged.
    var colorTemperature = RenderSettings.defaultColorTemperature
    /// 0 = gray, 1 = unchanged.
    var saturation = RenderSettings.defaultSaturation

    /// What the renderer gets. Exactly `.neutral` at the defaults, so the image is unchanged.
    var colorAdjustment: ColorAdjustment {
        ColorAdjustment(exposure: exp2(exposureEV), temperature: colorTemperature, saturation: saturation)
    }

    /// Adds the room-light correction (issue #15) to the manual values while 'Auto (room light)' is on.
    var isAutoLightEnabled = false

    /// The manual values plus `correction`. With `.zero` it equals `colorAdjustment`.
    func colorAdjustment(adding correction: AutoLightCorrection) -> ColorAdjustment {
        correction.applied(toExposureEV: exposureEV, temperature: colorTemperature, saturation: saturation)
    }

    mutating func resetColorAdjustment() {
        exposureEV = RenderSettings.defaultExposureEV
        colorTemperature = RenderSettings.defaultColorTemperature
        saturation = RenderSettings.defaultSaturation
    }

    /// Launch-time overrides for testing without touching the UI, e.g. in the simulator:
    /// `SIMCTL_CHILD_LS4D_DEPTH_PASS=0 xcrun simctl launch booted com.example.LifeSize4D`
    /// (simctl strips the SIMCTL_CHILD_ prefix). In Xcode: scheme > Run > Arguments > Environment Variables.
    static func fromEnvironment() -> RenderSettings {
        var s = RenderSettings()
        let env = ProcessInfo.processInfo.environment
        func flag(_ name: String) -> Bool? { env[name].map { $0 == "1" } }
        if let v = flag("LS4D_DEPTH_PASS") { s.splatDepthPass = v }
        if let v = flag("LS4D_DEPTH_CULL") { s.isDepthCullEnabled = v }
        if let v = flag("LS4D_EDGE_DEPTH") { s.isEdgeDepthEnabled = v }
        if let v = flag("LS4D_OCCLUSION") { s.roomMeshOcclusion = v }
        if let v = flag("LS4D_SHADOW") { s.contactShadow = v }
        if let v = flag("LS4D_GRID") { s.showFloorGrid = v }
        if let v = flag("LS4D_WIREFRAME") { s.showRoomMeshWireframe = v }
        if let v = flag("LS4D_SOLID") { s.solidTemporalOpacity = v }
        if let v = env["LS4D_QUALITY"].flatMap(Float.init) { s.renderQuality = v }
        if let v = flag("LS4D_AUTO_LIGHT") { s.isAutoLightEnabled = v }
        return s
    }
}

/// State shared between the SwiftUI side (main actor) and the render thread.
final class SharedRenderState: @unchecked Sendable {
    private let lock = NSLock()
    private var _settings = RenderSettings()
    private var _isPaused = false
    private var _scrubT: Float?
    private var _status = "starting"
    private var _placementRequested = false
    private var _placement = PlacementState(pose: PlacementPose(), variant: nil)
    private var _placementTracking = PlacementTrackingStatus()
    private var _isEdgeDepthSupported: Bool?
    private var _edgeDepthSkipReason: String?
    /// Floor marks: render-thread snapshot, restored anchor, dots to draw (issue #11, FloorRegistrationModel.swift).
    let floorRegistration = FloorRegistrationLink()
    private var _roomLight = AmbientLightEstimator()

    var settings: RenderSettings {
        get { lock.withLock { _settings } }
        set { lock.withLock { _settings = newValue } }
    }

    var isPaused: Bool {
        get { lock.withLock { _isPaused } }
        set { lock.withLock { _isPaused = newValue } }
    }

    /// Set to scrub to a time; the render thread consumes it.
    var scrubT: Float? {
        get { lock.withLock { _scrubT } }
        set { lock.withLock { _scrubT = newValue } }
    }

    func takeScrub() -> Float? {
        lock.withLock {
            defer { _scrubT = nil }
            return _scrubT
        }
    }

    /// Placement window values (distance, X/Z offsets, yaw) and which saved placement they are (PlacementModel.swift).
    var placement: PlacementState {
        get { lock.withLock { _placement } }
        set { lock.withLock { _placement = newValue } }
    }

    /// Asks the render thread to place the object again in front of the current head pose.
    func requestPlacement() { lock.withLock { _placementRequested = true } }

    func takePlacementRequest() -> Bool {
        lock.withLock {
            defer { _placementRequested = false }
            return _placementRequested
        }
    }

    /// Head tracking and whether a placement is on hold (issue #10, TrackingHold.swift).
    var placementTracking: PlacementTrackingStatus {
        get { lock.withLock { _placementTracking } }
        set { lock.withLock { _placementTracking = newValue } }
    }

    /// Whether this GPU can run edge depth (issue #50). Nil until the render thread has built its renderer.
    var isEdgeDepthSupported: Bool? {
        get { lock.withLock { _isEdgeDepthSupported } }
        set { lock.withLock { _isEdgeDepthSupported = newValue } }
    }

    /// Why some edge-depth passes of the last log window drew without the fill (issue #50). Nil when none did.
    var edgeDepthSkipReason: String? {
        get { lock.withLock { _edgeDepthSkipReason } }
        set { lock.withLock { _edgeDepthSkipReason = newValue } }
    }

    // MARK: - Room light (issue #15)

    /// Adds a room-light reading (environment probe) and returns the new correction.
    func addRoomLightReading(_ reading: AmbientLightReading, time: TimeInterval) -> AutoLightCorrection {
        lock.withLock {
            _roomLight.add(reading, time: time)
            return _roomLight.correction
        }
    }

    /// Makes the current room the reference (correction zero). Called when 'Auto (room light)' is turned on and by
    /// 'Use this room as reference'.
    func useCurrentRoomLightAsReference() { lock.withLock { _roomLight.useCurrentAsReference() } }

    /// What the room light adds to the manual color values (zero until a reading arrives).
    var roomLightCorrection: AutoLightCorrection { lock.withLock { _roomLight.correction } }

    /// True once a room-light reading has arrived.
    var hasRoomLightReading: Bool { lock.withLock { _roomLight.smoothed != nil } }

    /// Last log line from the render thread (frame time, splat count, providers).
    var status: String {
        get { lock.withLock { _status } }
        set { lock.withLock { _status = newValue } }
    }
}
