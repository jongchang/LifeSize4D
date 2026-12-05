import Foundation
import SpaceModel
import SplatCore
import SwiftUI
import simd

// Floor marks (issue #11): two tape marks on the floor give a local frame; the layout (placement, t, color) is saved
// in that frame and restored after relaunch by marking the same two points again. The math and the file format are
// in Packages/SpaceModel; this file connects them to the render thread, the window and the Documents folder.

// MARK: - Render thread link

/// Hand-off between the render thread and the window. The render thread publishes what the window needs each frame
/// and takes a restored anchor; the window sets which floor dots to draw.
final class FloorRegistrationLink: @unchecked Sendable {
    /// What the render thread saw this frame.
    struct Snapshot: Sendable {
        /// Device (head) transform, nil without a device anchor.
        var headTransform: simd_float4x4?
        /// True when the head pose may anchor a placement (issue #10): marks given while tracking is limited are refused.
        var isTracked: Bool
        var floorY: Float
        var floorSource: String
        /// What the window values are relative to (FrameRenderer.placementAnchor).
        var anchor: PlacementAnchor?
        /// Object placement in the room this frame.
        var placement: FloorPlacement
        var t: Float
        var assetName: String
        var realHeightM: Float

        var headPosition: SIMD3<Float>? {
            headTransform.map { SIMD3($0.columns.3.x, $0.columns.3.y, $0.columns.3.z) }
        }

        /// Ray along the head's −z axis (where the face points).
        var headRay: (origin: SIMD3<Float>, direction: SIMD3<Float>)? {
            guard let headTransform, let headPosition else { return nil }
            return (headPosition, -SIMD3(headTransform.columns.2.x, headTransform.columns.2.y, headTransform.columns.2.z))
        }
    }

    enum RestorePlacement: Sendable {
        case waitingForTracking
        case applied
        case placedInFront
        case interrupted
    }

    /// A restored anchor with its window values and a way to report the visible placement.
    struct AnchorRequest: Sendable {
        var anchor: PlacementAnchor
        var placement: PlacementState
        var reportPlacement: @Sendable (RestorePlacement) -> Void
    }

    /// Floor dots to draw.
    struct Overlay: Sendable {
        /// Origin mark, then direction mark (room coordinates).
        var marks: [SIMD3<Float>] = []
        var showsMarks = true
        /// Dot where the head ray meets the floor (head-ray input while capturing).
        var showsHeadReticle = false
    }

    private static let markRadiusM: Float = 0.04
    private static let objectPointRadiusM: Float = 0.025
    private static let dotStrength: Float = 0.9
    private static let originColor = SIMD3<Float>(1, 0.15, 0.1)
    private static let directionColor = SIMD3<Float>(0.1, 0.9, 0.2)
    private static let reticleColor = SIMD3<Float>(1, 1, 1)
    private static let objectPointColor = SIMD3<Float>(0.1, 0.85, 1)

    private let lock = NSLock()
    private var _snapshot: Snapshot?
    private var _anchorRequest: AnchorRequest?
    private var _overlay = Overlay()

    var snapshot: Snapshot? { lock.withLock { _snapshot } }

    var overlay: Overlay {
        get { lock.withLock { _overlay } }
        set { lock.withLock { _overlay = newValue } }
    }

    /// Asks the render thread to use `anchor` with `placement` from its next frame (restore). Both travel together so
    /// no frame shows the new window values in the old anchor or the reverse.
    func requestAnchor(_ anchor: PlacementAnchor, placement: PlacementState,
                       reportPlacement: @escaping @Sendable (RestorePlacement) -> Void) {
        lock.withLock { _anchorRequest = AnchorRequest(anchor: anchor, placement: placement, reportPlacement: reportPlacement) }
    }

    /// True while a restored anchor waits for the render thread (the published snapshot still has the old one).
    var hasPendingAnchorRequest: Bool { lock.withLock { _anchorRequest != nil } }

    /// Render thread: the restored anchor and its window values, once.
    func takeAnchorRequest() -> AnchorRequest? {
        lock.withLock {
            defer { _anchorRequest = nil }
            return _anchorRequest
        }
    }

    /// Render thread: publishes this frame and returns the floor dots to draw — origin mark (red), direction mark
    /// (green), the object's floor point (cyan, the point to measure from with a tape) and the head-ray reticle (white).
    func publish(_ snapshot: Snapshot) -> [FloorDecal] {
        let overlay = lock.withLock {
            _snapshot = snapshot
            return _overlay
        }
        var decals: [FloorDecal] = []
        let y = snapshot.floorY
        if overlay.showsMarks, !overlay.marks.isEmpty {
            for (index, mark) in overlay.marks.prefix(2).enumerated() {
                decals.append(Self.dot(SIMD3(mark.x, y, mark.z), radius: Self.markRadiusM,
                                       color: index == 0 ? Self.originColor : Self.directionColor))
            }
            decals.append(Self.dot(SIMD3(snapshot.placement.x, y, snapshot.placement.z), radius: Self.objectPointRadiusM,
                                   color: Self.objectPointColor))
        }
        if overlay.showsHeadReticle, let ray = snapshot.headRay,
           let hit = MarkCapture.floorHit(rayOrigin: ray.origin, rayDirection: ray.direction, floorY: y) {
            decals.append(Self.dot(hit, radius: Self.markRadiusM / 2, color: Self.reticleColor))
        }
        return decals
    }

    private static func dot(_ center: SIMD3<Float>, radius: Float, color: SIMD3<Float>) -> FloorDecal {
        FloorDecal(center: center, halfExtent: SIMD2(radius, radius), mode: .shadow,
                   color: SIMD4(color.x, color.y, color.z, dotStrength))
    }
}

// MARK: - Window state

/// Floor-mark state shown in the window (FloorRegistrationControls.swift). Changed through the AppModel actions below.
@Observable
final class FloorRegistrationModel {
    enum InputMode: String, CaseIterable, Identifiable {
        /// Look at the mark and pinch (selection ray of the spatial event).
        case pinch
        /// Aim the head at the mark (white dot), then pinch in the space or use "Mark here".
        case headRay

        var id: Self { self }
        var title: String { self == .pinch ? "Pinch" : "Head ray" }
    }

    var inputMode = InputMode.pinch
    var capture = MarkCapture()
    /// The frame of the last completed registration in this run.
    var frame: FloorFrame?
    var showsMarks = true
    var hasSavedLayout = false
    var status = FloorRegistrationModel.idleStatus
    var isRestoreWaitingForTracking = false

    static let idleStatus = "Marks not set. Two tape marks on the floor, 1 m or more apart."

    /// Identifies this run in registration.csv.
    let session = ISO8601DateFormatter().string(from: Date())
    @ObservationIgnored var attempt = 0
    /// Pinches already handled (one mark per pinch, from its first event).
    @ObservationIgnored var handledEventIDs = Set<SpatialEventCollection.Event.ID>()
    /// Largest pinch-ray-origin-to-head distance of the marks of the capture in progress (cm).
    @ObservationIgnored var rayOriginToHeadCM: Float?
    @ObservationIgnored var hasStartedTest = false
    @ObservationIgnored var restoreID: UUID?
}

// MARK: - Actions

extension AppModel {
    static let floorMarksTestEnvironmentKey = "LS4D_MARKS"
    static let floorMarksTestActionEnvironmentKey = "LS4D_MARKS_ACTION"
    private static let centimetersPerMeter: Float = 100
    private static let millimetersPerMeter: Float = 1000
    /// Head height above the floor the test hook assumes when there is no head pose.
    private static let testHeadHeightM: Float = 1.6
    private static let degreesPerRadian: Float = 180 / .pi
    private static let registrationCSVName = "registration.csv"
    /// The test hook waits this long for a tracked render frame before giving up.
    private static let floorMarksTestWaitS = 10.0
    private static let floorMarksTestPollS = 0.1
    private static let floorMarksTestGapS = 0.5

    private var floorLink: FloorRegistrationLink { renderState.floorRegistration }

    /// "Mark floor points": the next two inputs set the origin and the direction mark.
    @MainActor
    func startFloorMarks() {
        floorRegistration.capture.arm()
        floorRegistration.rayOriginToHeadCM = nil
        floorRegistration.status = floorRegistration.inputMode == .pinch
            ? "Look at the origin mark (A) and pinch."
            : "Aim the white dot at the origin mark (A), then pinch or press Mark here."
        syncFloorOverlay()
    }

    @MainActor
    func cancelFloorMarks() {
        floorRegistration.capture.cancel()
        floorRegistration.status = floorRegistration.frame == nil ? FloorRegistrationModel.idleStatus : "Capture cancelled."
        syncFloorOverlay()
    }

    @MainActor
    func setFloorMarkInput(_ mode: FloorRegistrationModel.InputMode) {
        floorRegistration.inputMode = mode
        if floorRegistration.capture.isArmed { startFloorMarks() }
        syncFloorOverlay()
    }

    @MainActor
    func setShowsFloorMarks(_ isShown: Bool) {
        floorRegistration.showsMarks = isShown
        syncFloorOverlay()
    }

    /// The first active event of each immersive pinch confirms the selected input once.
    @MainActor
    func handleFloorMarkEvents(_ events: SpatialEventCollection) {
        for event in events {
            switch event.phase {
            case .active:
                guard !floorRegistration.handledEventIDs.contains(event.id) else { continue }
                floorRegistration.handledEventIDs.insert(event.id)
                guard floorRegistration.capture.isArmed,
                      event.kind == .indirectPinch || event.kind == .directPinch else { continue }
                let kind = event.kind == .indirectPinch ? "indirectPinch" : "directPinch"
                let selectionRay = event.selectionRay
                let handPosition = event.inputDevicePose?.pose3D.position
                switch MarkCapture.pinchAim(usesHeadRay: floorRegistration.inputMode == .headRay,
                                           hasSelectionRay: selectionRay != nil, hasHandPose: handPosition != nil) {
                case .headRay:
                    markFloorWithHeadRay()
                case .selectionRay:
                    guard let ray = selectionRay else { continue }
                    let origin = SIMD3(Float(ray.origin.x), Float(ray.origin.y), Float(ray.origin.z))
                    let direction = SIMD3(Float(ray.direction.x), Float(ray.direction.y), Float(ray.direction.z))
                    addFloorMark(rayOrigin: origin, rayDirection: direction, input: "pinch", detail: kind, isEventRay: true)
                case .hand:
                    guard let hand = handPosition else { continue }
                    addFloorMark(rayOrigin: SIMD3(Float(hand.x), Float(hand.y), Float(hand.z)), rayDirection: SIMD3(0, -1, 0),
                                 input: "pinchHand", detail: kind + " (no selection ray, straight down from the hand)",
                                 isEventRay: false)
                case nil:
                    appLog("floor mark: \(kind) without selection ray or hand pose, ignored")
                }
            case .ended, .cancelled:
                floorRegistration.handledEventIDs.remove(event.id)
            @unknown default:
                floorRegistration.handledEventIDs.remove(event.id)
            }
        }
    }

    /// Head-ray pinch or "Mark here": the floor point the head points at.
    @MainActor
    func markFloorWithHeadRay() {
        guard let ray = floorLink.snapshot?.headRay else {
            floorRegistration.status = "No head pose yet."
            return
        }
        addFloorMark(rayOrigin: ray.origin, rayDirection: ray.direction, input: "headRay", detail: "head −z", isEventRay: false)
    }

    // MARK: Marks

    @MainActor
    private func addFloorMark(rayOrigin: SIMD3<Float>, rayDirection: SIMD3<Float>, input: String, detail: String,
                              isEventRay: Bool) {
        guard let snapshot = floorLink.snapshot else {
            floorRegistration.status = "The immersive space has not drawn a frame yet."
            return
        }
        let head = snapshot.headPosition
        let rayToHeadCM = isEventRay ? head.map { simd_distance($0, rayOrigin) * Self.centimetersPerMeter } : nil
        var line = String(format: "floor mark: %@ (%@) | ray origin (%.3f, %.3f, %.3f) direction (%.3f, %.3f, %.3f)",
                          input, detail, rayOrigin.x, rayOrigin.y, rayOrigin.z, rayDirection.x, rayDirection.y, rayDirection.z)
        if let head { line += String(format: " | head (%.3f, %.3f, %.3f)", head.x, head.y, head.z) }
        if let rayToHeadCM { line += String(format: " | ray origin to head %.1f cm", rayToHeadCM) }
        line += String(format: " | floor y %.3f (%@)", snapshot.floorY, snapshot.floorSource)

        guard snapshot.isTracked else {
            appLog(line + " | refused: tracking limited")
            floorRegistration.status = "Tracking is limited. Mark again when it recovers."
            return
        }
        if let rayToHeadCM {
            floorRegistration.rayOriginToHeadCM = max(floorRegistration.rayOriginToHeadCM ?? 0, rayToHeadCM)
        }
        let outcome = floorRegistration.capture.add(rayOrigin: rayOrigin, rayDirection: rayDirection, floorY: snapshot.floorY)
        switch outcome {
        case .origin(let point):
            appLog(line + String(format: " | origin mark (%.3f, %.3f)", point.x, point.z))
            floorRegistration.status = floorRegistration.inputMode == .pinch
                ? "Origin set. Look at the direction mark (B) and pinch."
                : "Origin set. Aim the white dot at the direction mark (B), then pinch or press Mark here."
        case .frame(let frame):
            appLog(line + String(format: " | direction mark (%.3f, %.3f)", frame.directionPoint.x, frame.directionPoint.z))
            completeRegistration(frame, input: input, snapshot: snapshot)
        case .rejected(let rejection):
            let reason: String
            switch rejection {
            case .notArmed: reason = "not capturing"
            case .missesFloor: reason = "the ray does not reach the floor (looking too flat or up)"
            case .tooClose(let baseline): reason = String(format: "marks only %.2f m apart (at least %.1f m)", baseline,
                                                          FloorFrame.minimumBaselineM)
            }
            appLog(line + " | refused: " + reason)
            floorRegistration.status = "Not set: \(reason). Try again."
        }
        syncFloorOverlay()
    }

    @MainActor
    private func completeRegistration(_ frame: FloorFrame, input: String, snapshot: FloorRegistrationLink.Snapshot) {
        floorRegistration.attempt += 1
        // How far the object on screen would move had the previous marks been used instead of these.
        let objectLocal = frame.localPoint(fromRoom: SIMD3(snapshot.placement.x, frame.floorY, snapshot.placement.z))
        let deviation = floorRegistration.frame.map { FrameDeviation(from: $0, to: frame, localPoints: [objectLocal]) }
        let record = RegistrationRecord(time: FrameRecorder.isoTimestamp(Date()), session: floorRegistration.session,
                                        attempt: floorRegistration.attempt, input: input, frame: frame,
                                        floorSource: snapshot.floorSource, deviation: deviation,
                                        savedBaselineDiffCM: readSavedLayout()?.baselineDifferenceCM(to: frame),
                                        rayOriginToHeadCM: floorRegistration.rayOriginToHeadCM)
        appLog(record.logDescription)
        appendRegistrationCSV(record)
        floorRegistration.frame = frame
        var status = String(format: "Marks set (#%d): %.2f m apart.", record.attempt, frame.baselineM)
        if let deviation {
            status += String(format: " vs previous: origin %.1f cm, direction %.1f cm.", deviation.originCM,
                             deviation.directionPointCM)
        }
        floorRegistration.status = status
    }

    /// Hands the dots to draw to the render thread.
    @MainActor
    private func syncFloorOverlay() {
        let registration = floorRegistration
        var marks: [SIMD3<Float>] = []
        if registration.capture.isArmed {
            if let origin = registration.capture.origin { marks = [origin] }
        } else if let frame = registration.frame {
            marks = [frame.origin, frame.directionPoint]
        }
        floorLink.overlay = .init(marks: marks, showsMarks: registration.showsMarks,
                                  showsHeadReticle: registration.capture.isArmed && registration.inputMode == .headRay)
    }

    // MARK: Save / restore

    @MainActor
    func saveLayout() {
        guard let frame = floorRegistration.frame else {
            floorRegistration.status = "Mark the floor points first."
            return
        }
        guard !floorLink.hasPendingAnchorRequest else {
            floorRegistration.status = "Restoring; save again in a moment."
            return
        }
        guard let snapshot = floorLink.snapshot, let anchor = snapshot.anchor else {
            floorRegistration.status = "The object is not placed yet."
            return
        }
        let window = LayoutDocument.Window(current: placementPose.windowPose,
                                           original: comparison.original?.windowPose,
                                           revision: comparison.revision?.windowPose,
                                           shown: comparison.shown?.rawValue)
        let roomPlacements = LayoutDocument.Placements(current: placementPose.resolved(in: anchor).floorPose,
                                                       original: comparison.original?.resolved(in: anchor).floorPose,
                                                       revision: comparison.revision?.resolved(in: anchor).floorPose)
        let document = LayoutDocument(
            savedAt: FrameRecorder.isoTimestamp(Date()), frame: frame, floorSource: snapshot.floorSource,
            asset: .init(id: snapshot.assetName, realHeightM: snapshot.realHeightM), roomAnchor: anchor.floorPose,
            window: window, roomPlacements: roomPlacements, playback: .init(t: snapshot.t, paused: isPaused),
            color: .init(exposureEV: settings.exposureEV, temperature: settings.colorTemperature, saturation: settings.saturation))
        guard let url = Self.documentsURL(LayoutDocument.fileName) else { return }
        do {
            try document.encoded().write(to: url, options: .atomic)
        } catch {
            appLog("layout: save failed: \(error)")
            floorRegistration.status = "Save failed: \(error.localizedDescription)"
            return
        }
        floorRegistration.hasSavedLayout = true
        appLog("layout: saved \(url.path) | baseline \(String(format: "%.3f m", frame.baselineM)) | local "
               + Self.describe(document.placements) + " | " + Self.describe(document))
        floorRegistration.status = String(format: "Layout saved (marks %.2f m apart).", frame.baselineM)
    }

    @MainActor
    func restoreLayout() {
        guard let frame = floorRegistration.frame else {
            floorRegistration.status = "Mark the floor points first."
            return
        }
        guard let document = readSavedLayout() else {
            floorRegistration.status = "No saved layout."
            return
        }
        guard let snapshot = floorLink.snapshot else { return }
        guard document.asset.id == snapshot.assetName else {
            appLog("layout: restore refused: saved asset \(document.asset.id), showing \(snapshot.assetName)")
            floorRegistration.status = "Saved layout is for \(document.asset.id)."
            return
        }
        if document.asset.realHeightM != snapshot.realHeightM {
            appLog(String(format: "layout: saved realHeightM %.3f m, showing %.3f m (the sidecar value is kept)",
                          document.asset.realHeightM, snapshot.realHeightM))
        }
        let roomAnchor = document.roomAnchor(in: frame)
        let anchor = PlacementAnchor(origin: SIMD3(roomAnchor.x, frame.floorY, roomAnchor.z), forward: roomAnchor.forward)
        let window = document.window
        let restoredPose = PlacementPose(windowPose: window.current)
        let restoredComparison = PlacementComparison.restored(
            original: window.original.map(PlacementPose.init(windowPose:)),
            revision: window.revision.map(PlacementPose.init(windowPose:)),
            shown: window.shown.flatMap(PlacementVariant.init(rawValue:)), current: restoredPose)
        let restoreID = UUID()
        let loadedStatus = "Layout loaded."
        let appliedStatus = String(format: "Layout restored (baseline %+.1f cm vs saved).",
                                   document.baselineDifferenceCM(to: frame))
        floorRegistration.restoreID = restoreID
        floorRegistration.status = loadedStatus
        setRestoreWaitingForTracking(!snapshot.isTracked)
        floorLink.requestAnchor(anchor, placement: PlacementState(pose: restoredPose, variant: restoredComparison.shown)) {
            [weak self] result in
            Task { @MainActor [weak self] in
                self?.updateRestorePlacement(result, id: restoreID, loadedStatus: loadedStatus, appliedStatus: appliedStatus)
            }
        }
        comparison = restoredComparison
        placementPose = restoredPose   // didSet publishes the same values for the frames after
        var restoredSettings = settings
        restoredSettings.exposureEV = document.color.exposureEV
        restoredSettings.colorTemperature = document.color.temperature
        restoredSettings.saturation = document.color.saturation
        settings = restoredSettings
        isPaused = document.playback.paused
        renderState.scrubT = document.playback.t

        // The window values resolved in the restored anchor must land where the file says (both are the same rigid
        // motion of the saved room values); a difference means the placement rules changed since the file was saved.
        let expected = document.roomPlacements(in: frame)
        let resolved = LayoutDocument.Placements(
            current: placementPose.resolved(in: anchor).floorPose,
            original: comparison.original?.resolved(in: anchor).floorPose,
            revision: comparison.revision?.resolved(in: anchor).floorPose)
        let pairs = [(expected.current, resolved.current)]
            + [(expected.original, resolved.original), (expected.revision, resolved.revision)].compactMap { pair in
                pair.0.flatMap { saved in pair.1.map { (saved, $0) } }
            }
        let checkMM = pairs.map { simd_distance(SIMD2($0.x, $0.z), SIMD2($1.x, $1.z)) * Self.millimetersPerMeter }.max() ?? 0
        appLog(String(format: "layout: restored (saved %@) | baseline saved %.3f m now %.3f m (%+.1f cm) | anchor (%.3f, %.3f) "
                      + "yaw %.1f° | room %@ | window check %.1f mm | %@",
                      document.savedAt, document.marks.baselineM, frame.baselineM, document.baselineDifferenceCM(to: frame),
                      roomAnchor.x, roomAnchor.z, roomAnchor.yaw * Self.degreesPerRadian, Self.describe(expected), checkMM,
                      Self.describe(document)))
    }

    @MainActor
    private func setRestoreWaitingForTracking(_ isWaiting: Bool) {
        guard floorRegistration.isRestoreWaitingForTracking != isWaiting else { return }
        floorRegistration.isRestoreWaitingForTracking = isWaiting
        if isWaiting { appLog("layout: position will update when tracking recovers") }
    }

    @MainActor
    private func updateRestorePlacement(_ result: FloorRegistrationLink.RestorePlacement, id: UUID,
                                        loadedStatus: String, appliedStatus: String) {
        guard floorRegistration.restoreID == id else { return }
        let status: String
        switch result {
        case .waitingForTracking:
            setRestoreWaitingForTracking(true)
            return
        case .applied:
            status = appliedStatus
        case .placedInFront:
            status = "Placed in front after loading the layout."
        case .interrupted:
            status = "The immersive space closed before the restored position was applied."
        }
        floorRegistration.restoreID = nil
        setRestoreWaitingForTracking(false)
        if floorRegistration.status == loadedStatus { floorRegistration.status = status }
        appLog("layout: \(status)")
    }

    @MainActor
    func refreshSavedLayoutState() {
        floorRegistration.hasSavedLayout = Self.documentsURL(LayoutDocument.fileName)
            .map { FileManager.default.fileExists(atPath: $0.path) } ?? false
    }

    private func readSavedLayout() -> LayoutDocument? {
        guard let url = Self.documentsURL(LayoutDocument.fileName),
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        do {
            return try LayoutDocument.decode(Data(contentsOf: url))
        } catch {
            appLog("layout: cannot read \(url.lastPathComponent): \(error)")
            return nil
        }
    }

    // MARK: Files and log text

    private static func documentsURL(_ name: String) -> URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?.appendingPathComponent(name)
    }

    /// Appends one row to Documents/registration.csv (header when the file is new).
    private func appendRegistrationCSV(_ record: RegistrationRecord) {
        guard let url = Self.documentsURL(Self.registrationCSVName) else { return }
        let row = RegistrationCSV.row(record) + "\n"
        do {
            if FileManager.default.fileExists(atPath: url.path) {
                let handle = try FileHandle(forWritingTo: url)
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: Data(row.utf8))
            } else {
                try Data((RegistrationCSV.header + "\n" + row).utf8).write(to: url, options: .atomic)
            }
        } catch {
            appLog("registration CSV: write failed: \(error)")
        }
    }

    private static func describe(_ pose: FloorPose) -> String {
        String(format: "(%.3f, %.3f) yaw %.1f°", pose.x, pose.z, pose.yaw * degreesPerRadian)
    }

    private static func describe(_ placements: LayoutDocument.Placements) -> String {
        var text = "current " + describe(placements.current)
        if let original = placements.original { text += ", original " + describe(original) }
        if let revision = placements.revision { text += ", revision " + describe(revision) }
        return text
    }

    private static func describe(_ document: LayoutDocument) -> String {
        String(format: "shown %@ | t %.3f paused %@ | color %+.1f EV %+.2f ×%.2f", document.window.shown ?? "edit",
               document.playback.t, document.playback.paused ? "true" : "false", document.color.exposureEV,
               document.color.temperature, document.color.saturation)
    }

    // MARK: Simulator test hook

    /// Simulator test hook (the visionOS simulator does not take taps from the automation tools):
    /// LS4D_MARKS="x0,z0,x1,z1[;x0,z0,x1,z1…]" registers each pair of floor points (room x, z) in turn, as rays from
    /// the head through the points on the floor — the same path as a pinch. LS4D_MARKS_ACTION=save|restore then saves
    /// or restores the layout, after <s> seconds with "restore@<s>". Runs once per launch.
    @MainActor
    func runFloorMarkTestIfRequested() async {
        let environment = ProcessInfo.processInfo.environment
        guard !floorRegistration.hasStartedTest, let text = environment[Self.floorMarksTestEnvironmentKey] else { return }
        floorRegistration.hasStartedTest = true
        let pairs: [[Float]] = text.split(separator: ";").map { $0.split(separator: ",").compactMap { Float($0) } }
        guard !pairs.isEmpty, pairs.allSatisfy({ $0.count == 4 }) else {
            appLog("floor marks test: cannot read \(Self.floorMarksTestEnvironmentKey)=\(text) (x0,z0,x1,z1;…)")
            return
        }
        appLog("floor marks test: \(pairs.count) registration(s), then \(environment[Self.floorMarksTestActionEnvironmentKey] ?? "nothing")")
        var waitedS = 0.0
        while floorLink.snapshot.map({ !$0.isTracked || $0.anchor == nil }) ?? true {
            guard waitedS < Self.floorMarksTestWaitS else {
                appLog("floor marks test: no tracked frame with a placement after \(Self.floorMarksTestWaitS) s")
                return
            }
            do { try await Task.sleep(for: .seconds(Self.floorMarksTestPollS)) } catch { return }
            waitedS += Self.floorMarksTestPollS
        }
        for pair in pairs {
            startFloorMarks()
            for point in [SIMD2(pair[0], pair[1]), SIMD2(pair[2], pair[3])] {
                guard let snapshot = floorLink.snapshot else { return }
                let head = snapshot.headPosition ?? SIMD3(0, snapshot.floorY + Self.testHeadHeightM, 0)
                let target = SIMD3(point.x, snapshot.floorY, point.y)
                addFloorMark(rayOrigin: head, rayDirection: target - head, input: "test", detail: "LS4D_MARKS", isEventRay: false)
            }
            do { try await Task.sleep(for: .seconds(Self.floorMarksTestGapS)) } catch { return }
        }
        // "restore@5": wait 5 s after the marks before acting (to restore while LS4D_TRACKING_TEST holds a request).
        let actionParts = (environment[Self.floorMarksTestActionEnvironmentKey] ?? "").split(separator: "@")
        if actionParts.count == 2 {
            guard let delayS = Double(actionParts[1]), delayS > 0 else {
                appLog("floor marks test: cannot read the delay in \(Self.floorMarksTestActionEnvironmentKey) (restore@<seconds>)")
                return
            }
            do { try await Task.sleep(for: .seconds(delayS)) } catch { return }
        }
        switch actionParts.first {
        case "save": saveLayout()
        case "restore": restoreLayout()
        default: break
        }
    }
}

// MARK: - Conversions between SplatCore and SpaceModel

extension PlacementPose {
    init(windowPose: LayoutDocument.WindowPose) {
        self.init(distanceM: windowPose.distanceM, offsetXM: windowPose.offsetXM, offsetZM: windowPose.offsetZM,
                  yawDegrees: windowPose.yawDegrees)
    }

    var windowPose: LayoutDocument.WindowPose {
        .init(distanceM: distanceM, offsetXM: offsetXM, offsetZM: offsetZM, yawDegrees: yawDegrees)
    }
}

extension FloorPlacement {
    var floorPose: FloorPose { FloorPose(x: x, z: z, yaw: yaw) }
}

extension PlacementAnchor {
    /// The anchor's floor position and facing (the yaw whose forward is `forward`).
    var floorPose: FloorPose { FloorPose(x: origin.x, z: origin.z, yaw: FloorPose.yaw(facing: forward)) }
}
