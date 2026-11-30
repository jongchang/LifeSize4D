import Foundation
import simd

// Web Scene Composer formats (original web project, read-only; paths relative to
// ../final/pro-cv-finalproject-cv-09/viewer/scene-composer/js/):
// - Path file: path-editor/path-editor.js `savePath`  → {"version","type":"bezier_object_path","settings","controlPoints"}
// - Scene: utils/splat-exporter.js `exportSceneToSplatv` → .splatv whose JSON header carries `layers[]`
//   (name, type, count, start_index, end_index, position, rotation = ZYX Euler degrees, scale, path).
//   The layer transforms are BAKED into the texdata (utils/splat-transform.js `bakeTransform`:
//   p' = R·p·scale + position, R = Rz·Ry·Rx), so we read only the header and load our own asset files.
// Conversion rules are in Packages/ScenePath/README.md ("웹 ↔ visionOS 변환 규칙").

public enum WebFormatError: Error, Equatable {
    case notAPathFile(String)
    case badMagic(UInt32)
    case truncated
    case emptyHeader
}

// MARK: - Path file

public struct WebPathFile: Codable, Equatable {
    public static let typeName = "bezier_object_path"

    public struct Settings: Codable, Equatable {
        public var duration: Double?
        public var camDistance: Double?
        public var camAzimuth: Double?
        public var camElevation: Double?
        public var pathSpeed: Double?
        public var walkSpeed: Double?
        public var heightOffset: Double?

        public init(duration: Double? = nil, pathSpeed: Double? = nil, walkSpeed: Double? = nil) {
            self.duration = duration
            self.pathSpeed = pathSpeed
            self.walkSpeed = walkSpeed
        }
    }

    /// A control point. The web writes `{id, position}` in path files and `{position, target}` in scene
    /// layers, and object-animator.js also accepts a bare `[x, y, z]`; all three decode.
    public struct ControlPoint: Codable, Equatable {
        public var id: Int?
        public var position: [Float]
        public var target: [Float]?

        public init(id: Int? = nil, position: [Float], target: [Float]? = nil) {
            self.id = id
            self.position = position
            self.target = target
        }

        enum CodingKeys: String, CodingKey { case id, position, target }

        public init(from decoder: Decoder) throws {
            if let single = try? decoder.singleValueContainer(), let p = try? single.decode([Float].self) {
                position = p
                id = nil
                target = nil
                return
            }
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decodeIfPresent(Int.self, forKey: .id)
            position = try c.decode([Float].self, forKey: .position)
            target = try c.decodeIfPresent([Float].self, forKey: .target)
        }

        public var vector: SIMD3<Float> {
            SIMD3(position.count > 0 ? position[0] : 0, position.count > 1 ? position[1] : 0, position.count > 2 ? position[2] : 0)
        }
    }

    public var version: String?
    public var type: String
    public var settings: Settings?
    public var controlPoints: [ControlPoint]

    public init(controlPoints: [ControlPoint], settings: Settings?, version: String? = "1.0") {
        self.version = version
        self.type = Self.typeName
        self.settings = settings
        self.controlPoints = controlPoints
    }

    public static func decode(_ data: Data) throws -> WebPathFile {
        let f = try JSONDecoder().decode(WebPathFile.self, from: data)
        guard f.type == typeName else { throw WebFormatError.notAPathFile(f.type) }
        return f
    }

    public func encoded() throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try e.encode(self)
    }
}

// MARK: - Scene header (.splatv exported by the Scene Composer)

public struct WebSceneHeader: Codable, Equatable {
    public struct LayerPath: Codable, Equatable {
        public var controlPoints: [WebPathFile.ControlPoint]
        public var settings: WebPathFile.Settings?
    }

    public struct Layer: Codable, Equatable {
        public var name: String
        public var type: String?
        public var count: Int?
        public var startIndex: Int?
        public var endIndex: Int?
        public var position: [Float]?
        /// ZYX Euler angles in degrees, R = Rz·Ry·Rx.
        public var rotation: [Float]?
        public var scale: Float?
        public var path: LayerPath?

        enum CodingKeys: String, CodingKey {
            case name, type, count, position, rotation, scale, path
            case startIndex = "start_index", endIndex = "end_index"
        }

        public var positionVector: SIMD3<Float> { vec3(position) }
        public var rotationMatrix: simd_float3x3 { WebRotation.matrix(degrees: vec3(rotation)) }
        public var scaleValue: Float { scale ?? 1 }
    }

    public var type: String?
    public var version: String?
    public var texwidth: Int?
    public var texheight: Int?
    public var gaussianCount: Int?
    public var layers: [Layer]?

    enum CodingKeys: String, CodingKey {
        case type, version, texwidth, texheight, layers
        case gaussianCount = "gaussian_count"
    }
}

func vec3(_ a: [Float]?) -> SIMD3<Float> {
    guard let a else { return .zero }
    return SIMD3(a.count > 0 ? a[0] : 0, a.count > 1 ? a[1] : 0, a.count > 2 ? a[2] : 0)
}

public enum WebSplatv {
    public static let magic: UInt32 = 0x674b

    /// Parses the JSON header of a .splatv (`uint32 magic · uint32 jsonLen · json · texdata`).
    /// The header is an array; the first element is used.
    public static func header(from data: Data) throws -> WebSceneHeader {
        guard data.count >= 8 else { throw WebFormatError.truncated }
        let m = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 0, as: UInt32.self) }.littleEndian
        guard m == magic else { throw WebFormatError.badMagic(m) }
        let len = Int(data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self) }.littleEndian)
        guard data.count >= 8 + len else { throw WebFormatError.truncated }
        let json = data.subdata(in: (data.startIndex + 8)..<(data.startIndex + 8 + len))
        let list = try JSONDecoder().decode([WebSceneHeader].self, from: json)
        guard let first = list.first else { throw WebFormatError.emptyHeader }
        return first
    }

    /// Reads only the header bytes of a (possibly large) .splatv file.
    public static func readHeader(url: URL) throws -> WebSceneHeader {
        let h = try FileHandle(forReadingFrom: url)
        defer { try? h.close() }
        guard let head = try h.read(upToCount: 8), head.count == 8 else { throw WebFormatError.truncated }
        let len = Int(head.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self) }.littleEndian)
        let json = try h.read(upToCount: len) ?? Data()
        return try header(from: head + json)
    }
}

// MARK: - Rotation

public enum WebRotation {
    /// utils/splat-transform.js `rotationMatrix(rx, ry, rz)`: degrees, R = Rz·Ry·Rx.
    public static func matrix(degrees r: SIMD3<Float>) -> simd_float3x3 {
        let k = Float.pi / 180
        let cx = cos(r.x * k), sx = sin(r.x * k)
        let cy = cos(r.y * k), sy = sin(r.y * k)
        let cz = cos(r.z * k), sz = sin(r.z * k)
        return simd_float3x3(rows: [
            SIMD3(cz * cy, cz * sy * sx - sz * cx, cz * sy * cx + sz * sx),
            SIMD3(sz * cy, sz * sy * sx + cz * cx, sz * sy * cx - cz * sx),
            SIMD3(-sy, cy * sx, cy * cx),
        ])
    }
}

/// Smallest rotation taking unit vector `a` to unit vector `b` (Rodrigues).
func minimalRotation(from a: SIMD3<Float>, to b: SIMD3<Float>) -> simd_float3x3 {
    let a = simd_normalize(a), b = simd_normalize(b)
    let v = simd_cross(a, b)
    let c = simd_dot(a, b)
    if c < -1 + 1e-6 {
        // 180°: about any axis perpendicular to a.
        var axis = simd_cross(a, SIMD3(1, 0, 0))
        if simd_length(axis) < 1e-3 { axis = simd_cross(a, SIMD3(0, 0, 1)) }
        axis = simd_normalize(axis)
        return simd_float3x3(simd_quatf(angle: .pi, axis: axis))
    }
    let k = simd_float3x3(columns: (SIMD3(0, v.z, -v.y), SIMD3(-v.z, 0, v.x), SIMD3(v.y, -v.x, 0)))
    return matrix_identity_float3x3 + k + (k * k) * (1 / (1 + c))
}

// MARK: - Web map ↔ room transform

/// Maps web map coordinates to the room floor and back.
///
/// room = Ry(roomYaw) · (R · (p − webOrigin) · metersPerUnit) + roomOrigin, with R = R_tilt · Rx(π):
/// Rx(π) turns the web default up (0, −1, 0) (path-editor.js `mapUp`) into +y, and R_tilt corrects a
/// tilted map up. Both are proper rotations, so handedness is kept.
public struct WebRoomTransform: Codable, Equatable {
    public static let defaultWebUp = SIMD3<Float>(0, -1, 0)

    /// The web map's up direction (unit).
    public var webUp: SIMD3<Float>
    public var metersPerUnit: Float
    /// Web point that lands on `roomOrigin`.
    public var webOrigin: SIMD3<Float>
    public var roomOrigin: FloorPoint
    /// Extra turn of the whole imported layout about +y (so the user can face it where they like).
    public var roomYaw: Float

    public init(webUp: SIMD3<Float> = defaultWebUp, metersPerUnit: Float = 1, webOrigin: SIMD3<Float> = .zero,
                roomOrigin: FloorPoint = .zero, roomYaw: Float = 0) {
        self.webUp = simd_normalize(webUp)
        self.metersPerUnit = metersPerUnit
        self.webOrigin = webOrigin
        self.roomOrigin = roomOrigin
        self.roomYaw = roomYaw
    }

    /// Web → room rotation (without roomYaw).
    public var rotation: simd_float3x3 {
        let flip = simd_float3x3(diagonal: SIMD3(1, -1, -1))         // Rx(π)
        return minimalRotation(from: flip * webUp, to: SIMD3(0, 1, 0)) * flip
    }

    /// Room position (meters, floor-relative height in .y) of a web point.
    public func toRoom3(_ p: SIMD3<Float>) -> SIMD3<Float> {
        let r = rotation * (p - webOrigin) * metersPerUnit
        let xz = rotateFloor(FloorPoint(r.x, r.z), by: roomYaw) + roomOrigin
        return SIMD3(xz.x, r.y, xz.y)
    }

    /// Floor point of a web point (height dropped: projected onto the floor).
    public func toRoom(_ p: SIMD3<Float>) -> FloorPoint {
        let r = toRoom3(p)
        return FloorPoint(r.x, r.z)
    }

    /// Floor direction of a web direction (rotation only).
    public func directionToRoom(_ v: SIMD3<Float>) -> FloorPoint {
        let r = rotation * v
        return rotateFloor(FloorPoint(r.x, r.z), by: roomYaw)
    }

    /// Web point of a room floor point, `heightM` above the floor along the map up.
    public func toWeb(_ q: FloorPoint, heightM: Float = 0) -> SIMD3<Float> {
        let xz = rotateFloor(q - roomOrigin, by: -roomYaw)
        let r = SIMD3(xz.x, heightM, xz.y)
        return rotation.transpose * r / metersPerUnit + webOrigin
    }

    /// Meters per web map unit such that a web object layer shows at its real height:
    /// object height in map units = layer scale × file height (file units).
    public static func metersPerUnit(realHeightM: Float, webLayerScale: Float, fileHeight: Float) -> Float {
        realHeightM / (webLayerScale * fileHeight)
    }

    /// Normal of the best-fit plane through `points` (smallest principal axis), oriented to agree with
    /// `reference`. nil when the points are too few or nearly on a line (second axis < 10% of the first).
    public static func planeNormal(_ points: [SIMD3<Float>], reference: SIMD3<Float> = defaultWebUp) -> SIMD3<Float>? {
        guard points.count >= 3 else { return nil }
        let mean = points.reduce(SIMD3<Float>.zero, +) / Float(points.count)
        var cov = simd_float3x3()
        for p in points {
            let d = p - mean
            cov += simd_float3x3(columns: (d * d.x, d * d.y, d * d.z))
        }
        let (values, vectors) = symmetricEigen(cov)
        // values ascending
        guard values.z > 0, values.y / values.z > 0.01 else { return nil }
        var n = simd_normalize(vectors.columns.0)
        if simd_dot(n, reference) < 0 { n = -n }
        return n
    }
}

/// Eigen-decomposition of a symmetric 3×3 matrix (cyclic Jacobi). Values ascending; vectors as columns.
func symmetricEigen(_ a: simd_float3x3) -> (values: SIMD3<Float>, vectors: simd_float3x3) {
    var m = (0..<3).map { r in (0..<3).map { c in Double(a[c][r]) } }
    var v: [[Double]] = [[1, 0, 0], [0, 1, 0], [0, 0, 1]]
    for _ in 0..<64 {
        let off = m[0][1] * m[0][1] + m[0][2] * m[0][2] + m[1][2] * m[1][2]
        if off < 1e-24 { break }
        for (p, q) in [(0, 1), (0, 2), (1, 2)] where abs(m[p][q]) > 1e-30 {
            let theta = (m[q][q] - m[p][p]) / (2 * m[p][q])
            let t = (theta >= 0 ? 1.0 : -1.0) / (abs(theta) + (theta * theta + 1).squareRoot())
            let c = 1 / (t * t + 1).squareRoot(), s = t * c
            for k in 0..<3 {
                let mkp = m[k][p], mkq = m[k][q]
                m[k][p] = c * mkp - s * mkq
                m[k][q] = s * mkp + c * mkq
            }
            for k in 0..<3 {
                let mpk = m[p][k], mqk = m[q][k]
                m[p][k] = c * mpk - s * mqk
                m[q][k] = s * mpk + c * mqk
            }
            for k in 0..<3 {
                let vkp = v[k][p], vkq = v[k][q]
                v[k][p] = c * vkp - s * vkq
                v[k][q] = s * vkp + c * vkq
            }
        }
    }
    let order = [0, 1, 2].sorted { m[$0][$0] < m[$1][$1] }
    let values = SIMD3(Float(m[order[0]][order[0]]), Float(m[order[1]][order[1]]), Float(m[order[2]][order[2]]))
    func col(_ j: Int) -> SIMD3<Float> { SIMD3(Float(v[0][j]), Float(v[1][j]), Float(v[2][j])) }
    return (values, simd_float3x3(columns: (col(order[0]), col(order[1]), col(order[2]))))
}
