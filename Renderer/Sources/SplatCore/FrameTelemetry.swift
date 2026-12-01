import Foundation

// Per-frame timing telemetry (issue #4, DESIGN.md section 9): the CSV format, the interval average of the
// periodic log line, and when a new CSV file starts. Pure logic so it can be unit-tested without the app;
// the file I/O is in the app (App/LifeSize4D/FrameRecorder.swift). Column names and the `# key=value,...`
// header follow the fixtures of tools/analyze_frames.py (issue #12).

// MARK: - Run conditions

/// Conditions that can change while the app runs. Each CSV file holds one set of them, so a change starts a new file.
public struct FrameRunConditions: Equatable, Sendable {
    /// Header and comparison resolution of the render quality.
    public static let renderQualityStep: Float = 0.01

    /// Set at creation only, so `isDepthCullEnabled` (true only with the depth pass) stays consistent with it.
    public private(set) var isDepthPassEnabled: Bool
    /// Render quality the compositor applies, rounded to `renderQualityStep`; nil when it has no effect (foveation off).
    public private(set) var renderQuality: Float?
    /// Depth pass culling in effect (issue #5): only true while the depth pass is on, so toggling it with the depth
    /// pass off does not start a new file.
    public private(set) var isDepthCullEnabled: Bool

    public init(isDepthPassEnabled: Bool, renderQuality: Float?, isDepthCullEnabled: Bool = false) {
        self.isDepthPassEnabled = isDepthPassEnabled
        self.isDepthCullEnabled = isDepthPassEnabled && isDepthCullEnabled
        self.renderQuality = renderQuality.map { ($0 / Self.renderQualityStep).rounded() * Self.renderQualityStep }
    }
}

/// Facts that stay the same for the life of the immersive layer.
public struct FrameRunInfo: Sendable {
    /// When the app binary was built (ISO 8601).
    public var buildTime: String
    public var isFoveationEnabled: Bool
    /// `dedicated`, `shared` or `layered`.
    public var layout: String
    public var viewCount: Int
    public var assetName: String
    /// Splats in the asset (the `splats` column is the number drawn).
    public var assetSplatCount: Int
    public var osVersion: String
    public var deviceModel: String

    public init(buildTime: String, isFoveationEnabled: Bool, layout: String, viewCount: Int, assetName: String,
                assetSplatCount: Int, osVersion: String, deviceModel: String) {
        self.buildTime = buildTime
        self.isFoveationEnabled = isFoveationEnabled
        self.layout = layout
        self.viewCount = viewCount
        self.assetName = assetName
        self.assetSplatCount = assetSplatCount
        self.osVersion = osVersion
        self.deviceModel = deviceModel
    }
}

// MARK: - Rows

/// One CSV row: one drawable (one command buffer) of one frame.
public struct FrameSample: Equatable, Sendable {
    public var frameID: Int
    /// Index in the frame's `queryDrawables()` result.
    public var drawableIndex: Int
    /// `builtIn` or `capture` (`LayerRenderer.Drawable.target`).
    public var target: String
    /// Number the app gives each command buffer (Metal has no ID of its own).
    public var commandBufferID: Int
    /// Presentation time minus the previous rendered frame's, in ms; nil on the first frame.
    public var intervalMs: Double?
    /// CPU key computation and sort, summed over this drawable's passes (ms).
    public var sortMs: Double
    /// CPU encoding without the sort, summed over this drawable's passes (ms).
    public var encodeMs: Double
    /// `MTLCommandBuffer.gpuStartTime` / `gpuEndTime` (s, host time base); nil if the buffer did not complete.
    public var gpuStartS: Double?
    public var gpuEndS: Double?
    /// Splats drawn.
    public var splats: Int
    /// `DeviceAnchor.trackingState`, or `noAnchor`.
    public var trackingState: String
    /// Playback time in [0, 1].
    public var t: Float
    /// `ProcessInfo.thermalState`.
    public var thermalState: String

    public init(frameID: Int, drawableIndex: Int, target: String, commandBufferID: Int, intervalMs: Double?,
                sortMs: Double, encodeMs: Double, gpuStartS: Double? = nil, gpuEndS: Double? = nil, splats: Int,
                trackingState: String, t: Float, thermalState: String) {
        self.frameID = frameID
        self.drawableIndex = drawableIndex
        self.target = target
        self.commandBufferID = commandBufferID
        self.intervalMs = intervalMs
        self.sortMs = sortMs
        self.encodeMs = encodeMs
        self.gpuStartS = gpuStartS
        self.gpuEndS = gpuEndS
        self.splats = splats
        self.trackingState = trackingState
        self.t = t
        self.thermalState = thermalState
    }
}

// MARK: - CSV text

public enum FrameCSV {
    public static let columns = ["frameID", "drawableIndex", "target", "commandBufferID", "intervalMs", "sortMs",
                                 "encodeMs", "gpuStartS", "gpuEndS", "splats", "trackingState", "t", "thermalState"]

    /// Written for quality when it has no effect.
    static let noValue = "none"

    /// The two lines a file starts with: `# key=value,...` run conditions, then the column names.
    public static func header(info: FrameRunInfo, conditions: FrameRunConditions, segment: Int,
                              startedAt: String) -> String {
        let fields: [(String, String)] = [
            ("build", info.buildTime),
            ("depthPass", String(conditions.isDepthPassEnabled)),
            ("quality", conditions.renderQuality.map { String(format: "%.2f", $0) } ?? noValue),
            ("foveation", String(info.isFoveationEnabled)),
            ("layout", info.layout),
            ("views", String(info.viewCount)),
            ("segment", String(segment)),
            ("started", startedAt),
            ("asset", info.assetName),
            ("splatsTotal", String(info.assetSplatCount)),
            ("os", info.osVersion),
            ("device", info.deviceModel),
            // Added last (issue #5) so the earlier keys keep their order for tools/analyze_frames.py.
            ("depthCull", String(conditions.isDepthCullEnabled)),
        ]
        let metadata = fields.map { "\($0.0)=\(csvSafe($0.1))" }.joined(separator: ",")
        return "# \(metadata)\n\(columns.joined(separator: ","))\n"
    }

    /// One data line, newline included. Empty cells for missing values.
    public static func row(_ sample: FrameSample) -> String {
        let cells = [
            String(sample.frameID),
            String(sample.drawableIndex),
            csvSafe(sample.target),
            String(sample.commandBufferID),
            sample.intervalMs.map { String(format: "%.3f", $0) } ?? "",
            String(format: "%.3f", sample.sortMs),
            String(format: "%.3f", sample.encodeMs),
            sample.gpuStartS.map { String(format: "%.6f", $0) } ?? "",
            sample.gpuEndS.map { String(format: "%.6f", $0) } ?? "",
            String(sample.splats),
            csvSafe(sample.trackingState),
            String(format: "%.4f", sample.t),
            csvSafe(sample.thermalState),
        ]
        return cells.joined(separator: ",") + "\n"
    }

    /// Text cells and header values are not quoted (the analysis script also reads the `#` line as CSV),
    /// so a comma would split the value and a newline would end the line.
    static func csvSafe(_ value: String) -> String {
        value.replacingOccurrences(of: ",", with: ";").replacingOccurrences(of: "\n", with: " ")
    }
}

// MARK: - Interval average for the log line

/// Frame intervals of one log window. The mean divides by the samples actually added: the first frame of a run
/// has no interval, later windows have one per frame (the old log divided by frames − 1 in every window).
public struct FrameIntervalStats: Sendable {
    public private(set) var sampleCount = 0
    public private(set) var sumMs = 0.0
    public private(set) var maxMs = 0.0

    public init() {}

    public mutating func add(_ intervalMs: Double) {
        sampleCount += 1
        sumMs += intervalMs
        maxMs = max(maxMs, intervalMs)
    }

    /// 0 when the window has no samples.
    public var meanMs: Double { sampleCount > 0 ? sumMs / Double(sampleCount) : 0 }

    public mutating func reset() { self = FrameIntervalStats() }
}

// MARK: - When to record and when to start a new file

/// Decides per frame whether to record and when to start a new file. Render thread only.
///
/// The first frame opens file 1. When the conditions differ from the open file's, recording stops at once and a
/// new file opens after the new conditions have held for `settleFrames` frames, so dragging the quality slider
/// does not leave a trail of tiny files and no row carries the wrong header. With `framesPerFile`, a file stops
/// after that many frames and the next one starts on the next change of conditions.
public struct FrameCSVGate: Sendable {
    public enum Decision: Equatable, Sendable {
        case skip
        case record(segment: Int, startsNewFile: Bool)
    }

    /// 0.5 s at 90 Hz.
    public static let defaultSettleFrames = 45

    public let settleFrames: Int
    /// nil = no limit.
    public let framesPerFile: Int?
    /// Number of the open file, from 1; 0 before the first frame.
    public private(set) var segment = 0
    public private(set) var segmentConditions: FrameRunConditions?
    private var recordedFrames = 0
    private var pendingConditions: FrameRunConditions?
    private var pendingFrames = 0

    public init(settleFrames: Int = FrameCSVGate.defaultSettleFrames, framesPerFile: Int? = nil) {
        self.settleFrames = max(settleFrames, 1)
        self.framesPerFile = framesPerFile.flatMap { $0 > 0 ? $0 : nil }
    }

    public mutating func next(_ conditions: FrameRunConditions) -> Decision {
        if conditions == segmentConditions {
            pendingConditions = nil
            pendingFrames = 0
            if let framesPerFile, recordedFrames >= framesPerFile { return .skip }
            recordedFrames += 1
            return .record(segment: segment, startsNewFile: false)
        }
        if segmentConditions != nil {
            if conditions == pendingConditions {
                pendingFrames += 1
            } else {
                pendingConditions = conditions
                pendingFrames = 1
            }
            if pendingFrames < settleFrames { return .skip }
        }
        segment += 1
        segmentConditions = conditions
        recordedFrames = 1
        pendingConditions = nil
        pendingFrames = 0
        return .record(segment: segment, startsNewFile: true)
    }
}
