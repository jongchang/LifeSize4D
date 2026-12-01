import Foundation
import simd

// Hand joint log (issue #13): one CSV row per hand anchor update, for evaluating thumb micro-gestures later.
// Pure formatting so it can be tested without ARKit; the app (HandRecorder.swift) fills the samples.

// MARK: - Conditions

/// Recording conditions chosen in the window, written in the file name and the header line.
public struct HandRecordingConditions: Equatable, Sendable {
    public enum Lighting: String, CaseIterable, Sendable {
        case bright
        case dim
    }

    public enum Ring: String, CaseIterable, Sendable {
        case noRing
        case ring
    }

    public enum Sleeve: String, CaseIterable, Sendable {
        case bare
        case sleeve
    }

    public var lighting: Lighting
    public var ring: Ring
    public var sleeve: Sleeve

    public init(lighting: Lighting = .bright, ring: Ring = .noRing, sleeve: Sleeve = .bare) {
        self.lighting = lighting
        self.ring = ring
        self.sleeve = sleeve
    }

    /// "bright-noRing-bare": the part of the file name that names the conditions.
    public var tag: String { "\(lighting.rawValue)-\(ring.rawValue)-\(sleeve.rawValue)" }
}

// MARK: - Sample

/// One hand anchor update. Joint positions are in the hand anchor's frame (meters); the anchor's room pose is kept
/// so room positions can be rebuilt (room = anchor pose · joint).
public struct HandJointSample: Equatable, Sendable {
    public struct Joint: Equatable, Sendable {
        public var position: SIMD3<Float>
        public var isTracked: Bool

        public init(position: SIMD3<Float>, isTracked: Bool) {
            self.position = position
            self.isTracked = isTracked
        }
    }

    /// ARKit anchor update timestamp (seconds, same clock as the device anchor).
    public var timestamp: Double
    /// "left" or "right".
    public var hand: String
    public var isHandTracked: Bool
    /// "nominal" / "high" (visionOS 26+), empty before.
    public var fidelity: String
    /// Room position of the hand anchor.
    public var anchorPosition: SIMD3<Float>
    /// Room orientation of the hand anchor.
    public var anchorOrientation: simd_quatf
    /// In `HandJointCSV.jointNames` order; nil when the anchor has no skeleton.
    public var joints: [Joint]?

    public init(timestamp: Double, hand: String, isHandTracked: Bool, fidelity: String, anchorPosition: SIMD3<Float>,
                anchorOrientation: simd_quatf, joints: [Joint]?) {
        self.timestamp = timestamp
        self.hand = hand
        self.isHandTracked = isHandTracked
        self.fidelity = fidelity
        self.anchorPosition = anchorPosition
        self.anchorOrientation = anchorOrientation
        self.joints = joints
    }

    /// Builds a sample from the hand anchor's room transform and the joints' anchor-frame transforms.
    public init(timestamp: Double, hand: String, isHandTracked: Bool, fidelity: String,
                originFromAnchor: simd_float4x4, jointTransforms: [(transform: simd_float4x4, isTracked: Bool)]?) {
        let position = SIMD3(originFromAnchor.columns.3.x, originFromAnchor.columns.3.y, originFromAnchor.columns.3.z)
        let rotation = simd_float3x3(SIMD3(originFromAnchor.columns.0.x, originFromAnchor.columns.0.y, originFromAnchor.columns.0.z),
                                     SIMD3(originFromAnchor.columns.1.x, originFromAnchor.columns.1.y, originFromAnchor.columns.1.z),
                                     SIMD3(originFromAnchor.columns.2.x, originFromAnchor.columns.2.y, originFromAnchor.columns.2.z))
        let joints = jointTransforms?.map { joint in
            Joint(position: SIMD3(joint.transform.columns.3.x, joint.transform.columns.3.y, joint.transform.columns.3.z),
                  isTracked: joint.isTracked)
        }
        self.init(timestamp: timestamp, hand: hand, isHandTracked: isHandTracked, fidelity: fidelity,
                  anchorPosition: position, anchorOrientation: simd_quatf(rotation), joints: joints)
    }
}

// MARK: - CSV

/// `hands-<launch>-<conditions>.csv`: a `# key=value,...` line, the column names, then one row per hand update.
public enum HandJointCSV {
    public static let filePrefix = "hands"

    /// ARKit `HandSkeleton.JointName` in declaration order (XROS27.2.sdk ARKit `hand_skeleton.h` lines 36–62,
    /// values 0–26). The app checks its `JointName.allCases` against this list before recording.
    public static let jointNames = [
        "wrist",
        "thumbKnuckle", "thumbIntermediateBase", "thumbIntermediateTip", "thumbTip",
        "indexFingerMetacarpal", "indexFingerKnuckle", "indexFingerIntermediateBase", "indexFingerIntermediateTip",
        "indexFingerTip",
        "middleFingerMetacarpal", "middleFingerKnuckle", "middleFingerIntermediateBase", "middleFingerIntermediateTip",
        "middleFingerTip",
        "ringFingerMetacarpal", "ringFingerKnuckle", "ringFingerIntermediateBase", "ringFingerIntermediateTip",
        "ringFingerTip",
        "littleFingerMetacarpal", "littleFingerKnuckle", "littleFingerIntermediateBase", "littleFingerIntermediateTip",
        "littleFingerTip",
        "forearmWrist", "forearmArm",
    ]

    public static let leadingColumns = ["timestamp", "hand", "handTracked", "fidelity",
                                        "anchorX", "anchorY", "anchorZ", "anchorQX", "anchorQY", "anchorQZ", "anchorQW"]

    /// Leading columns, then `<joint>X, <joint>Y, <joint>Z, <joint>Tracked` for every joint (11 + 27 × 4 = 119).
    public static var columns: [String] {
        leadingColumns + jointNames.flatMap { ["\($0)X", "\($0)Y", "\($0)Z", "\($0)Tracked"] }
    }

    /// File name for a recording started at `launchStamp` under `conditions`.
    public static func fileName(stamp: String, conditions: HandRecordingConditions) -> String {
        "\(filePrefix)-\(stamp)-\(conditions.tag).csv"
    }

    /// The two lines a file starts with.
    public static func header(conditions: HandRecordingConditions, startedAt: String, build: String, os: String,
                              device: String) -> String {
        let fields: [(String, String)] = [
            ("started", startedAt), ("lighting", conditions.lighting.rawValue), ("ring", conditions.ring.rawValue),
            ("sleeve", conditions.sleeve.rawValue), ("jointFrame", "handAnchor"), ("units", "m"),
            ("build", build), ("os", os), ("device", device),
        ]
        let metadata = fields.map { "\($0.0)=\(FrameCSV.csvSafe($0.1))" }.joined(separator: ",")
        return "# \(metadata)\n\(columns.joined(separator: ","))\n"
    }

    /// One data line, newline included. Joint cells are empty when the anchor has no skeleton (or a joint is missing).
    public static func row(_ sample: HandJointSample) -> String {
        let q = sample.anchorOrientation.vector
        var cells = [
            String(format: "%.6f", sample.timestamp), FrameCSV.csvSafe(sample.hand), flag(sample.isHandTracked),
            FrameCSV.csvSafe(sample.fidelity),
            meters(sample.anchorPosition.x), meters(sample.anchorPosition.y), meters(sample.anchorPosition.z),
            unit(q.x), unit(q.y), unit(q.z), unit(q.w),
        ]
        for index in jointNames.indices {
            if let joints = sample.joints, index < joints.count {
                let joint = joints[index]
                cells += [meters(joint.position.x), meters(joint.position.y), meters(joint.position.z), flag(joint.isTracked)]
            } else {
                cells += ["", "", "", ""]
            }
        }
        return cells.joined(separator: ",") + "\n"
    }

    /// Returns the names in `names` that differ from `jointNames` at the same index (empty = same list).
    public static func mismatchedJointNames(_ names: [String]) -> [String] {
        let count = max(names.count, jointNames.count)
        return (0..<count).compactMap { index in
            let actual = index < names.count ? names[index] : "<missing>"
            let expected = index < jointNames.count ? jointNames[index] : "<extra>"
            return actual == expected ? nil : "\(index): \(actual) (expected \(expected))"
        }
    }

    /// 0.1 mm.
    private static func meters(_ value: Float) -> String { String(format: "%.4f", value) }

    /// Quaternion component, 6 decimals.
    private static func unit(_ value: Float) -> String { String(format: "%.6f", value) }

    private static func flag(_ value: Bool) -> String { value ? "1" : "0" }
}
