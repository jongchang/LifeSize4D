import Foundation
import simd

// visionOS scene file (`*.lifesize4d.json`), version 1. Schema and the web conversion rules: README.md.
// Floor points are encoded as [x, z] (room meters, ARKit world, +y up).

public enum SceneDocumentError: Error, Equatable {
    case wrongType(String)
    case unsupportedVersion(Int)
}

public struct SceneDocument: Codable, Equatable {
    public static let typeName = "lifesize4d_scene"
    public static let currentVersion = 1

    public struct Space: Codable, Equatable {
        public enum Frame: String, Codable {
            /// Room coordinates of this ARKit session. ARKit's world origin is new in every session, so a
            /// saved layout lands relative to wherever the next session's origin is (assumption, README).
            case arkitWorld
            /// Coordinates relative to a persisted world anchor (`worldAnchorID`). Not implemented yet.
            case worldAnchor
        }

        public var frame: Frame
        public var worldAnchorID: String?
        /// Floor height (room y) when the scene was saved.
        public var floorY: Float

        public init(frame: Frame = .arkitWorld, worldAnchorID: String? = nil, floorY: Float = 0) {
            self.frame = frame
            self.worldAnchorID = worldAnchorID
            self.floorY = floorY
        }
    }

    public var type: String
    public var version: Int
    public var space: Space
    public var objects: [SceneObject]
    /// Set when the scene came from the web Scene Composer; reused when exporting paths back.
    public var webTransform: WebRoomTransform?

    public init(space: Space = Space(), objects: [SceneObject] = [], webTransform: WebRoomTransform? = nil) {
        self.type = Self.typeName
        self.version = Self.currentVersion
        self.space = space
        self.objects = objects
        self.webTransform = webTransform
    }

    public static func decode(_ data: Data) throws -> SceneDocument {
        let d = try JSONDecoder().decode(SceneDocument.self, from: data)
        guard d.type == typeName else { throw SceneDocumentError.wrongType(d.type) }
        guard d.version <= currentVersion else { throw SceneDocumentError.unsupportedVersion(d.version) }
        return d
    }

    public func encoded() throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try e.encode(self)
    }
}

public struct SceneObject: Codable, Equatable {
    public struct Placement: Codable, Equatable {
        /// Floor position [x, z] of the object's grounded origin (body center at t = 0).
        public var position: FloorPoint
        /// Radians about +y; the canonical forward (+z) points along (sin yaw, cos yaw).
        public var yaw: Float

        public init(position: FloorPoint, yaw: Float) {
            self.position = position
            self.yaw = yaw
        }
    }

    public struct Playback: Codable, Equatable {
        public enum Mode: String, Codable { case pingpong, loop }
        public var mode: Mode
        /// Seconds for one pass t = 0 → 1.
        public var durationS: Double
        public var t: Float
        public var paused: Bool

        public init(mode: Mode = .pingpong, durationS: Double = 3, t: Float = 0, paused: Bool = false) {
            self.mode = mode
            self.durationS = durationS
            self.t = t
            self.paused = paused
        }
    }

    public struct PathData: Codable, Equatable {
        public var interpolation: FloorPath.Interpolation
        public var closed: Bool
        /// Control points [x, z] (after simplification for hand-drawn paths).
        public var points: [FloorPoint]
        /// Walk along the path while playing.
        public var follow: Bool
        /// For assets that walk in place: meters per pass (docs/INTERACTION.md 6.3). nil = use the file's motion.
        public var strideMPerPass: Float?

        public init(interpolation: FloorPath.Interpolation, closed: Bool, points: [FloorPoint], follow: Bool = true,
                    strideMPerPass: Float? = nil) {
            self.interpolation = interpolation
            self.closed = closed
            self.points = points
            self.follow = follow
            self.strideMPerPass = strideMPerPass
        }

        public func makePath(spacing: Float = 0.01) -> FloorPath? {
            points.count >= 2 ? FloorPath(controlPoints: points, closed: closed, interpolation: interpolation, spacing: spacing) : nil
        }
    }

    /// What the web layer looked like, kept for a lossless round trip.
    public struct WebLayer: Codable, Equatable {
        public var name: String
        public var position: [Float]?
        public var rotation: [Float]?
        public var scale: Float?
        public var pathSettings: WebPathFile.Settings?
    }

    public var id: String
    /// Asset file name, e.g. "penguin_walk.splatv"; the sidecar "<name>.meta.json" sits next to it.
    public var asset: String
    public var realHeightM: Float
    /// Real-size lock (docs/INTERACTION.md 4). When locked, `scaleFactor` is ignored (= 1).
    public var scaleLocked: Bool
    public var scaleFactor: Float
    public var placement: Placement
    public var playback: Playback
    public var path: PathData?
    public var web: WebLayer?

    public init(id: String = UUID().uuidString, asset: String, realHeightM: Float, scaleLocked: Bool = true,
                scaleFactor: Float = 1, placement: Placement, playback: Playback = Playback(), path: PathData? = nil,
                web: WebLayer? = nil) {
        self.id = id
        self.asset = asset
        self.realHeightM = realHeightM
        self.scaleLocked = scaleLocked
        self.scaleFactor = scaleFactor
        self.placement = placement
        self.playback = playback
        self.path = path
        self.web = web
    }

    /// Height shown in the room (meters).
    public var shownHeightM: Float { realHeightM * (scaleLocked ? 1 : scaleFactor) }
}

// MARK: - Web import / export

/// What the importer needs to know about an asset (from its sidecar meta and GroundingInfo).
public struct WebAssetInfo: Equatable {
    /// GroundingInfo.fileHeight (file units).
    public var fileHeight: Float
    /// Up and forward axes in file coordinates (sidecar upAxis / forward or forwardVector).
    public var upFile: SIMD3<Float>
    public var forwardFile: SIMD3<Float>
    public var realHeightM: Float
    public var durationS: Double
    public var mode: SceneObject.Playback.Mode

    public init(fileHeight: Float, upFile: SIMD3<Float> = SIMD3(0, 1, 0), forwardFile: SIMD3<Float> = SIMD3(1, 0, 0),
                realHeightM: Float, durationS: Double = 3, mode: SceneObject.Playback.Mode = .pingpong) {
        self.fileHeight = fileHeight
        self.upFile = upFile
        self.forwardFile = forwardFile
        self.realHeightM = realHeightM
        self.durationS = durationS
        self.mode = mode
    }
}

public enum WebImport {
    /// The transform for a whole web scene, taken from one reference object layer:
    /// - up = the reference object's up as the web user stood it on the map (R_layer · upFile), so the object
    ///   stands upright in the room. (`WebRoomTransform.planeNormal` of its path points is a cross-check:
    ///   README reports the angle between the two.)
    /// - meters per unit so that the reference object is at its real height.
    /// - the reference object's web position lands on `roomOrigin`.
    public static func transform(reference layer: WebSceneHeader.Layer, asset: WebAssetInfo,
                                 roomOrigin: FloorPoint, roomYaw: Float = 0) -> WebRoomTransform {
        let up = layer.rotationMatrix * asset.upFile
        let mpu = WebRoomTransform.metersPerUnit(realHeightM: asset.realHeightM, webLayerScale: layer.scaleValue,
                                                 fileHeight: asset.fileHeight)
        return WebRoomTransform(webUp: up, metersPerUnit: mpu, webOrigin: layer.positionVector,
                                roomOrigin: roomOrigin, roomYaw: roomYaw)
    }

    /// One web layer as a scene object. The web path (object center positions) is projected onto the floor
    /// and kept as the web animator's curve (`webCatmullRom`), so the shape matches what the web shows.
    public static func object(layer: WebSceneHeader.Layer, asset: WebAssetInfo, assetFile: String,
                              transform: WebRoomTransform) -> SceneObject {
        let forwardWeb = layer.rotationMatrix * asset.forwardFile
        let f = transform.directionToRoom(forwardWeb)
        let yaw = length(f) > 1e-6 ? yawFacing(f) : 0
        var path: SceneObject.PathData?
        if let cps = layer.path?.controlPoints, cps.count >= 2 {
            let pts = cps.map { transform.toRoom($0.vector) }
            path = SceneObject.PathData(interpolation: .webCatmullRom, closed: false, points: pts)
        }
        let realHeight = asset.realHeightM
        return SceneObject(asset: assetFile, realHeightM: realHeight,
                           placement: .init(position: transform.toRoom(layer.positionVector), yaw: yaw),
                           playback: .init(mode: asset.mode, durationS: asset.durationS),
                           path: path,
                           web: .init(name: layer.name, position: layer.position, rotation: layer.rotation,
                                      scale: layer.scale, pathSettings: layer.path?.settings))
    }
}

public enum WebExport {
    /// A path for the web Path Editor ("Load", then assign to a layer).
    ///
    /// The path is resampled at equal arc-length spacing (`spacing`, at most `maxPoints` points) so that the
    /// web animator, which moves uniformly in its curve parameter, moves at nearly constant speed and its
    /// uniform Catmull–Rom stays close to our curve. Closed paths are written open with the start repeated
    /// at the end (the web has no closed paths). `centerHeightM` lifts the points to the object's center
    /// height, because the web puts the object's center (not its feet) on the path.
    /// Timing: `metersPerSecond` along the path → settings.duration = length / speed with pathSpeed = 1.
    public static func pathFile(_ path: FloorPath, transform: WebRoomTransform, centerHeightM: Float = 0,
                                spacing: Float = 0.25, maxPoints: Int = 50, metersPerSecond: Float? = nil) -> WebPathFile {
        let n = max(2, min(maxPoints, Int((path.length / spacing).rounded(.up)) + 1))
        var pts = [FloorPoint]()
        for i in 0..<n {
            pts.append(path.position(at: path.length * Float(i) / Float(n - 1)))
        }
        if path.isClosed, let first = pts.first { pts[pts.count - 1] = first }
        let cps = pts.enumerated().map { i, q in
            let w = transform.toWeb(q, heightM: centerHeightM)
            return WebPathFile.ControlPoint(id: i + 1, position: [w.x, w.y, w.z])
        }
        var settings = WebPathFile.Settings(pathSpeed: 1, walkSpeed: 1)
        if let v = metersPerSecond, v > 0 { settings.duration = Double(path.length / v) }
        return WebPathFile(controlPoints: cps, settings: settings)
    }
}
