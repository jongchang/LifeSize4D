import Foundation

public enum LayoutDocumentError: Error, Equatable {
    case wrongType(String)
    case unsupportedVersion(Int)
}

/// Saved layout (`Documents/layout.lifesize4d.json`, issue #11): the object placement, playback time and color,
/// with every position stored in the frame of the two floor marks. Marking the same two physical points in a later
/// session and restoring puts the object back on the same physical spot.
///
/// The window values (`window`) are relative to `anchor` (the viewer's floor position and facing when the object
/// was placed, PlacementAnchor in SplatCore). Restoring puts the anchor back in the room through the new frame and
/// keeps the window values, so the sliders and the original / revision switch read as before. `placements` holds
/// what those values resolve to, in the frame (the issue's "x · z · yaw relative to the marks"); after a restore the
/// app checks that both agree.
public struct LayoutDocument: Codable, Equatable, Sendable {
    public static let typeName = "lifesize4d_layout"
    public static let currentVersion = 1
    public static let fileName = "layout.lifesize4d.json"
    private static let centimetersPerMeter: Float = 100

    /// The two marks as the saving session saw them. Room coordinates differ in every session, so these are only
    /// for reference, except the baseline: the distance between the marks is the same in every session.
    public struct Marks: Codable, Equatable, Sendable {
        /// [x, y, z] in the saving session's room.
        public var origin: [Float]
        /// [x, y, z] in the saving session's room.
        public var directionPoint: [Float]
        public var baselineM: Float
        /// Where the floor height came from (planeDetection, fakeOrigin, fakeBelowHead).
        public var floorSource: String

        public init(frame: FloorFrame, floorSource: String) {
            origin = [frame.origin.x, frame.origin.y, frame.origin.z]
            directionPoint = [frame.directionPoint.x, frame.directionPoint.y, frame.directionPoint.z]
            baselineM = frame.baselineM
            self.floorSource = floorSource
        }
    }

    public struct Asset: Codable, Equatable, Sendable {
        /// Asset name without extension, e.g. "penguin_walk".
        public var id: String
        public var realHeightM: Float

        public init(id: String, realHeightM: Float) {
            self.id = id
            self.realHeightM = realHeightM
        }
    }

    /// Control window values, relative to `anchor`. Same fields and meaning as SplatCore's PlacementPose.
    public struct WindowPose: Codable, Equatable, Sendable {
        public var distanceM: Float
        /// + = the anchor's right.
        public var offsetXM: Float
        /// + = toward the anchor (back).
        public var offsetZM: Float
        /// Added to "facing the anchor".
        public var yawDegrees: Float

        public init(distanceM: Float, offsetXM: Float, offsetZM: Float, yawDegrees: Float) {
            self.distanceM = distanceM
            self.offsetXM = offsetXM
            self.offsetZM = offsetZM
            self.yawDegrees = yawDegrees
        }
    }

    /// The window values on screen and the saved original / revision (issue #2).
    public struct Window: Codable, Equatable, Sendable {
        public var current: WindowPose
        public var original: WindowPose?
        public var revision: WindowPose?
        /// "original", "revision", or nil for an unsaved edit.
        public var shown: String?

        public init(current: WindowPose, original: WindowPose? = nil, revision: WindowPose? = nil, shown: String? = nil) {
            self.current = current
            self.original = original
            self.revision = revision
            self.shown = shown
        }
    }

    /// Object floor poses (x, z in m, yaw in radians) for the window values above.
    public struct Placements: Codable, Equatable, Sendable {
        public var current: FloorPose
        public var original: FloorPose?
        public var revision: FloorPose?

        public init(current: FloorPose, original: FloorPose? = nil, revision: FloorPose? = nil) {
            self.current = current
            self.original = original
            self.revision = revision
        }

        /// Applies `transform` to every pose.
        public func map(_ transform: (FloorPose) -> FloorPose) -> Placements {
            Placements(current: transform(current), original: original.map(transform), revision: revision.map(transform))
        }

        /// Floor points (x, z) of every pose.
        public var points: [SIMD2<Float>] {
            [current, original, revision].compactMap { $0 }.map { SIMD2($0.x, $0.z) }
        }
    }

    public struct Playback: Codable, Equatable, Sendable {
        public var t: Float
        public var paused: Bool

        public init(t: Float, paused: Bool) {
            self.t = t
            self.paused = paused
        }
    }

    /// Color adjustment (issue #1) as the window shows it.
    public struct Color: Codable, Equatable, Sendable {
        public var exposureEV: Float
        public var temperature: Float
        public var saturation: Float

        public init(exposureEV: Float, temperature: Float, saturation: Float) {
            self.exposureEV = exposureEV
            self.temperature = temperature
            self.saturation = saturation
        }
    }

    public var type: String
    public var version: Int
    /// ISO 8601.
    public var savedAt: String
    public var marks: Marks
    public var asset: Asset
    /// Pose the window values are relative to, in the mark frame.
    public var anchor: FloorPose
    public var window: Window
    /// In the mark frame.
    public var placements: Placements
    public var playback: Playback
    public var color: Color

    /// Builds the document from room values of the saving session; poses are converted into `frame`.
    public init(savedAt: String, frame: FloorFrame, floorSource: String, asset: Asset, roomAnchor: FloorPose,
                window: Window, roomPlacements: Placements, playback: Playback, color: Color) {
        type = Self.typeName
        version = Self.currentVersion
        self.savedAt = savedAt
        marks = Marks(frame: frame, floorSource: floorSource)
        self.asset = asset
        anchor = frame.localPose(fromRoom: roomAnchor)
        self.window = window
        placements = roomPlacements.map(frame.localPose(fromRoom:))
        self.playback = playback
        self.color = color
    }

    // MARK: Restore

    /// The anchor in the room of the session that registered `frame`.
    public func roomAnchor(in frame: FloorFrame) -> FloorPose {
        frame.roomPose(fromLocal: anchor)
    }

    /// The stored placements in the room of the session that registered `frame`.
    public func roomPlacements(in frame: FloorFrame) -> Placements {
        placements.map(frame.roomPose(fromLocal:))
    }

    /// `frame`'s baseline minus the saved one (cm).
    public func baselineDifferenceCM(to frame: FloorFrame) -> Float {
        (frame.baselineM - marks.baselineM) * Self.centimetersPerMeter
    }

    // MARK: File

    private struct Header: Decodable {
        var type: String
        var version: Int
    }

    /// Decodes a layout file; throws `LayoutDocumentError` for another file type or a newer version.
    public static func decode(_ data: Data) throws -> LayoutDocument {
        let header = try JSONDecoder().decode(Header.self, from: data)
        guard header.type == typeName else { throw LayoutDocumentError.wrongType(header.type) }
        guard header.version <= currentVersion else { throw LayoutDocumentError.unsupportedVersion(header.version) }
        return try JSONDecoder().decode(LayoutDocument.self, from: data)
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }
}
