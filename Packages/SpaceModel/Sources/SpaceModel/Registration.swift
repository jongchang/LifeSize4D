import Foundation
import ScenePath
import simd

// MARK: - Deviation between two registrations

/// How far a new registration of the same two marks is from an earlier one in the same session (same room
/// coordinates), and what that does to an object placed in the frame. Repeatability of the mark input (issue #11).
public struct FrameDeviation: Equatable, Sendable {
    private static let centimetersPerMeter: Float = 100
    private static let degreesPerRadian: Float = 180 / .pi

    /// Horizontal distance between the two origin marks (cm).
    public var originCM: Float
    /// Horizontal distance between the two direction marks (cm).
    public var directionPointCM: Float
    /// Axis rotation from the earlier frame to the new one (degrees, + = counterclockwise seen from above).
    public var yawDegrees: Float
    /// New baseline minus earlier baseline (cm).
    public var baselineCM: Float
    /// Largest horizontal distance between `localPoints` placed with the earlier and with the new frame (cm):
    /// how far an object stored in the frame would move. nil without points.
    public var objectCM: Float?

    public init(from previous: FloorFrame, to current: FloorFrame, localPoints: [SIMD2<Float>] = []) {
        originCM = Self.horizontalDistance(previous.origin, current.origin) * Self.centimetersPerMeter
        directionPointCM = Self.horizontalDistance(previous.directionPoint, current.directionPoint) * Self.centimetersPerMeter
        yawDegrees = wrapAngle(current.yaw - previous.yaw) * Self.degreesPerRadian
        baselineCM = (current.baselineM - previous.baselineM) * Self.centimetersPerMeter
        objectCM = localPoints.map { point in
            Self.horizontalDistance(previous.roomPoint(fromLocal: point), current.roomPoint(fromLocal: point))
                * Self.centimetersPerMeter
        }.max()
    }

    /// Expected object error (m) from a mark error `markErrorM` on each mark (independent), a baseline `baselineM`
    /// and an object `distanceM` from the origin mark: e + r·√2·e/L (origin shift plus axis turn).
    public static func predictedObjectErrorM(markErrorM: Float, baselineM: Float, distanceM: Float) -> Float {
        markErrorM + distanceM * Float(2).squareRoot() * markErrorM / baselineM
    }

    private static func horizontalDistance(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
        simd_length(SIMD2(a.x - b.x, a.z - b.z))
    }
}

// MARK: - Record (log line and CSV row)

/// One completed registration, as written to the log and to `registration.csv`.
public struct RegistrationRecord: Equatable, Sendable {
    /// ISO 8601 time of the registration.
    public var time: String
    /// Identifies the app run (launch time), so rows of several runs in one CSV stay apart.
    public var session: String
    /// 1-based count of registrations in this run.
    public var attempt: Int
    /// How the marks were given: "pinch", "pinchHand", "headRay" or "test".
    public var input: String
    public var frame: FloorFrame
    /// Where the floor height came from (WorldSensing.FloorSource in the app).
    public var floorSource: String
    /// Against the previous registration of this run; nil for the first.
    public var deviation: FrameDeviation?
    /// New baseline minus the saved layout's baseline (cm): the distance between the marks does not depend on the
    /// session, so this compares registrations across launches. nil without a saved layout.
    public var savedBaselineDiffCM: Float?
    /// Largest distance between a pinch ray origin and the device position (cm), to check that the selection ray
    /// is in room coordinates. nil for inputs without an event ray.
    public var rayOriginToHeadCM: Float?

    public init(time: String, session: String, attempt: Int, input: String, frame: FloorFrame, floorSource: String,
                deviation: FrameDeviation? = nil, savedBaselineDiffCM: Float? = nil, rayOriginToHeadCM: Float? = nil) {
        self.time = time
        self.session = session
        self.attempt = attempt
        self.input = input
        self.frame = frame
        self.floorSource = floorSource
        self.deviation = deviation
        self.savedBaselineDiffCM = savedBaselineDiffCM
        self.rayOriginToHeadCM = rayOriginToHeadCM
    }

    /// Frame yaw in degrees. `+ 0` turns the −0 of atan2(−0, x) into +0 so the log and CSV never read "-0.0".
    public var frameYawDegrees: Float { frame.yaw * 180 / .pi + 0 }

    /// One log line (without the app's prefix).
    public var logDescription: String {
        let o = frame.origin, d = frame.directionPoint
        var line = String(format: "registration: attempt %d (%@) | origin (%.3f, %.3f, %.3f) direction (%.3f, %.3f) | "
                          + "baseline %.3f m yaw %.1f° | floor y %.3f (%@)",
                          attempt, input, o.x, o.y, o.z, d.x, d.z, frame.baselineM, frameYawDegrees, frame.floorY, floorSource)
        if let deviation {
            line += String(format: " | vs previous: origin %.1f cm, direction %.1f cm, yaw %+.2f°, baseline %+.1f cm",
                           deviation.originCM, deviation.directionPointCM, deviation.yawDegrees, deviation.baselineCM)
            if let objectCM = deviation.objectCM { line += String(format: ", object %.1f cm", objectCM) }
        }
        if let savedBaselineDiffCM { line += String(format: " | vs saved baseline %+.1f cm", savedBaselineDiffCM) }
        if let rayOriginToHeadCM { line += String(format: " | ray origin to head %.1f cm", rayOriginToHeadCM) }
        if frame.baselineM < RegistrationCSV.shortBaselineWarningM {
            line += String(format: " | short baseline (< %.1f m): axis error grows", RegistrationCSV.shortBaselineWarningM)
        }
        return line
    }
}

/// One CSV row per completed registration, appended across launches when the header matches.
public enum RegistrationCSV {
    /// Below this baseline the log line warns (1 cm mark error turns the axis by about 0.8°).
    public static let shortBaselineWarningM: Float = 1.0

    public static let columns = [
        "time", "session", "attempt", "input",
        "originX", "originY", "originZ", "directionX", "directionZ", "baselineM", "frameYawDeg", "floorSource",
        "dOriginCm", "dDirectionCm", "dYawDeg", "dBaselineCm", "dObjectCm", "savedBaselineDiffCm", "rayOriginToHeadCm",
    ]

    public static var header: String { columns.joined(separator: ",") }

    /// The CSV row for `record`; empty cells for missing values.
    public static func row(_ record: RegistrationRecord) -> String {
        let frame = record.frame
        let deviation = record.deviation
        let cells: [String] = [
            text(record.time), text(record.session), String(record.attempt), text(record.input),
            meters(frame.origin.x), meters(frame.origin.y), meters(frame.origin.z),
            meters(frame.directionPoint.x), meters(frame.directionPoint.z), meters(frame.baselineM),
            small(record.frameYawDegrees), text(record.floorSource),
            small(deviation?.originCM), small(deviation?.directionPointCM), small(deviation?.yawDegrees),
            small(deviation?.baselineCM), small(deviation?.objectCM), small(record.savedBaselineDiffCM),
            small(record.rayOriginToHeadCM),
        ]
        return cells.joined(separator: ",")
    }

    /// Meters with 0.1 mm resolution.
    private static func meters(_ value: Float) -> String { String(format: "%.4f", value) }

    /// Centimeters or degrees with two decimals; empty for nil.
    private static func small(_ value: Float?) -> String { value.map { String(format: "%.2f", $0) } ?? "" }

    /// Text cell without separators or line breaks.
    private static func text(_ value: String) -> String {
        value.replacingOccurrences(of: ",", with: ";").replacingOccurrences(of: "\n", with: " ")
    }
}
