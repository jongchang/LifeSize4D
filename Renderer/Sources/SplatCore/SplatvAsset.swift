import Foundation
import simd

/// A parsed `.splatv` file (4DGS, splaTV family). See docs/SPLATV_SPEC.md section 1.
/// Layout: uint32 magic 0x674b, uint32 jsonLen, json, then 16 x uint32 (64 bytes) per splat.
public struct SplatvAsset {
    public enum LoadError: Error, CustomStringConvertible {
        case badMagic(UInt32)
        case truncated
        case badHeader(String)

        public var description: String {
            switch self {
            case .badMagic(let m): return "bad magic 0x\(String(m, radix: 16))"
            case .truncated: return "file is truncated"
            case .badHeader(let s): return "bad header: \(s)"
            }
        }
    }

    public static let wordsPerSplat = 16
    static let magic: UInt32 = 0x674b

    public let name: String
    /// Number of splats in the file, including padding entries.
    public let sourceCount: Int
    /// Number of valid splats (padding with trbf_scale == 0 or alpha == 0 removed).
    public let count: Int
    /// Raw texdata of the valid splats, 16 words each. Uploaded to the GPU as is.
    public let raw: [UInt32]
    /// Position polynomial per splat as 12 floats: p(3), m0..m8 (9). Used on the CPU for sort keys and grounding.
    public let posPoly: [Float]
    public let trbfCenter: [Float]
    public let trbfScale: [Float]
    /// Base opacity (rgba.a / 255).
    public let opacity: [Float]
    /// True when every splat has the same trbf center and scale. Then the temporal opacity
    /// exp(-((t - c) / s)^2) is one global fade (all bundled animal assets: c = s = 0.5, so the
    /// whole object drops to 37% opacity at t = 0 and t = 1) and carries no per-splat timing.
    public let hasUniformTrbf: Bool

    public init(url: URL) throws {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        try self.init(data: data, name: url.deletingPathExtension().lastPathComponent)
    }

    public init(data: Data, name: String) throws {
        guard data.count >= 8 else { throw LoadError.truncated }
        let fileMagic = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 0, as: UInt32.self) }
        let jsonLen = Int(data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self) })
        guard fileMagic == Self.magic else { throw LoadError.badMagic(fileMagic) }
        guard data.count >= 8 + jsonLen else { throw LoadError.truncated }
        let json = try JSONSerialization.jsonObject(with: data.subdata(in: 8..<(8 + jsonLen)))
        guard let chunks = json as? [[String: Any]], let chunk = chunks.first,
              let size = (chunk["size"] as? NSNumber)?.intValue else {
            throw LoadError.badHeader("expected [{\"type\":\"splat\",\"size\":...}]")
        }
        let texOffset = 8 + jsonLen
        guard data.count >= texOffset + size else { throw LoadError.truncated }
        let w = SplatvAsset.wordsPerSplat
        let n = size / (4 * w)

        var all = [UInt32](repeating: 0, count: n * w)
        all.withUnsafeMutableBytes { dst in
            data.withUnsafeBytes { src in
                dst.copyMemory(from: UnsafeRawBufferPointer(rebasing: src[texOffset..<(texOffset + n * w * 4)]))
            }
        }

        @inline(__always) func halfLo(_ v: UInt32) -> Float { Float(Float16(bitPattern: UInt16(truncatingIfNeeded: v))) }
        @inline(__always) func halfHi(_ v: UInt32) -> Float { Float(Float16(bitPattern: UInt16(truncatingIfNeeded: v >> 16))) }

        var raw = [UInt32](); raw.reserveCapacity(n * w)
        var posPoly = [Float](); posPoly.reserveCapacity(n * 12)
        var centers = [Float](); centers.reserveCapacity(n)
        var scales = [Float](); scales.reserveCapacity(n)
        var opac = [Float](); opac.reserveCapacity(n)

        for j in 0..<n {
            let b = j * w
            let trbfScale = halfHi(all[b + 15])
            let alpha = Float(all[b + 7] >> 24) / 255.0
            // Padding entries (the texture is rounded up to a multiple of 1024 splats) are all zero.
            guard trbfScale > 0, alpha > 0 else { continue }
            raw.append(contentsOf: all[b..<(b + w)])
            posPoly.append(Float(bitPattern: all[b + 0]))
            posPoly.append(Float(bitPattern: all[b + 1]))
            posPoly.append(Float(bitPattern: all[b + 2]))
            // m0..m8 = words 8..12 (two halves each, last half unused)
            posPoly.append(halfLo(all[b + 8])); posPoly.append(halfHi(all[b + 8]))
            posPoly.append(halfLo(all[b + 9])); posPoly.append(halfHi(all[b + 9]))
            posPoly.append(halfLo(all[b + 10])); posPoly.append(halfHi(all[b + 10]))
            posPoly.append(halfLo(all[b + 11])); posPoly.append(halfHi(all[b + 11]))
            posPoly.append(halfLo(all[b + 12]))
            centers.append(halfLo(all[b + 15]))
            scales.append(trbfScale)
            opac.append(alpha)
        }

        self.name = name
        self.sourceCount = n
        self.count = centers.count
        self.raw = raw
        self.posPoly = posPoly
        self.trbfCenter = centers
        self.trbfScale = scales
        self.opacity = opac
        if let c0 = centers.first, let s0 = scales.first {
            hasUniformTrbf = !centers.contains { $0 != c0 } && !scales.contains { $0 != s0 }
        } else {
            hasUniformTrbf = false
        }
    }

    /// Temporal opacity cut used by the web shader: exp(-(dt/s)^2) < 0.02  <=>  (dt/s)^2 > -ln(0.02).
    public static let temporalCutoff: Float = 3.912023

    /// pos(t) for splat `i` in file coordinates (same polynomial as the shader).
    @inline(__always)
    public func position(_ i: Int, t: Float) -> SIMD3<Float> {
        let b = i * 12
        let dt = t - trbfCenter[i]
        let dt2 = dt * dt, dt3 = dt2 * dt
        return SIMD3(
            posPoly[b + 0] + posPoly[b + 3] * dt + posPoly[b + 6] * dt2 + posPoly[b + 9] * dt3,
            posPoly[b + 1] + posPoly[b + 4] * dt + posPoly[b + 7] * dt2 + posPoly[b + 10] * dt3,
            posPoly[b + 2] + posPoly[b + 5] * dt + posPoly[b + 8] * dt2 + posPoly[b + 11] * dt3)
    }
}

/// Sidecar `<asset>.meta.json` (BRIEF 4.2).
public struct AssetMeta: Codable {
    public var realHeightM: Double?
    public var upAxis: String?
    public var forward: String?
    /// Forward direction as a file-space vector, for assets that do not face along an axis. Overrides `forward`.
    public var forwardVector: [Float]?
    /// A suggested real height that the user has not confirmed yet (not used by the app).
    public var suggestedRealHeightM: Double?
    public var loop: String?
    public var durationS: Double?
    public var `public`: Bool?
    public var note: String?

    public init(realHeightM: Double? = nil, upAxis: String? = nil, forward: String? = nil,
                loop: String? = nil, durationS: Double? = nil) {
        self.realHeightM = realHeightM
        self.upAxis = upAxis
        self.forward = forward
        self.loop = loop
        self.durationS = durationS
    }

    public static func load(url: URL) -> AssetMeta? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(AssetMeta.self, from: data)
    }
}
