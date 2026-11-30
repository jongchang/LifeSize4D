import Foundation
import simd

/// Axis convention of a file: which file axes are "up" and "forward" (DESIGN.md section 7).
public struct AxisConvention: Equatable {
    public var up: SIMD3<Float>
    public var forward: SIMD3<Float>

    public init(up: SIMD3<Float>, forward: SIMD3<Float>) {
        self.up = up
        self.forward = forward
    }

    /// Confirmed in G1 for penguin_walk: head is at +y, beak points to +x.
    public static let splatvDefault = AxisConvention(up: SIMD3(0, 1, 0), forward: SIMD3(1, 0, 0))

    public static func parseAxis(_ s: String?) -> SIMD3<Float>? {
        guard let s = s?.lowercased(), let axis = s.last else { return nil }
        let sign: Float = s.hasPrefix("-") ? -1 : 1
        switch axis {
        case "x": return SIMD3(sign, 0, 0)
        case "y": return SIMD3(0, sign, 0)
        case "z": return SIMD3(0, 0, sign)
        default: return nil
        }
    }

    public init(meta: AssetMeta?) {
        let d = AxisConvention.splatvDefault
        var forward = AxisConvention.parseAxis(meta?.forward) ?? d.forward
        if let v = meta?.forwardVector, v.count == 3, simd_length(SIMD3(v[0], v[1], v[2])) > 1e-6 {
            forward = SIMD3(v[0], v[1], v[2])
        }
        self.init(up: AxisConvention.parseAxis(meta?.upAxis) ?? d.up, forward: forward)
    }

    /// Rotation taking file coordinates to canonical coordinates (+y up, +z forward, right-handed).
    public var fileToCanonical: simd_float3x3 {
        let y = simd_normalize(up)
        let z = simd_normalize(forward - simd_dot(forward, y) * y)
        let x = simd_cross(y, z)
        // Rows are the canonical axes expressed in file coordinates.
        return simd_float3x3(rows: [x, y, z])
    }
}

/// Size and ground contact of an animated asset, measured over all t (BRIEF 4.2, DESIGN.md section 6).
public struct GroundingInfo {
    /// Tallest pose: max over t of (high percentile - low percentile) along up, file units.
    public var fileHeight: Float
    /// Lowest point over all t (low percentile) along up, canonical file units.
    public var lowestUp: Float
    /// Highest point over all t.
    public var highestUp: Float
    /// Horizontal center (canonical x, z) at t = 0.
    public var centerXZ: SIMD2<Float>
    /// RMS horizontal distance from the center at t = 0, file units (used to size the contact shadow).
    public var footprintRMS: Float
    /// Lowest point with no filtering at all (shows how much floaters would have moved the floor).
    public var rawLowestUp: Float
    /// Per-step low percentile, for logging (shows foot lift during the animation).
    public var lowestUpPerStep: [Float]
    public var steps: Int
    public var axis: AxisConvention

    /// scale = realHeightM / fileHeight
    public func scale(realHeightM: Float) -> Float { realHeightM / fileHeight }

    /// Object (file) space -> grounded metric space: +y up, lowest point at y = 0, centered on x/z, meters.
    public func groundedTransform(realHeightM: Float) -> simd_float4x4 {
        let s = scale(realHeightM: realHeightM)
        let a = axis.fileToCanonical
        var m = simd_float4x4(SIMD4(a.columns.0, 0), SIMD4(a.columns.1, 0), SIMD4(a.columns.2, 0), SIMD4(0, 0, 0, 1))
        let t = simd_float4x4(SIMD4(1, 0, 0, 0), SIMD4(0, 1, 0, 0), SIMD4(0, 0, 1, 0),
                              SIMD4(-centerXZ.x, -lowestUp, -centerXZ.y, 1))
        let sc = simd_float4x4(diagonal: SIMD4(s, s, s, 1))
        m = sc * t * m
        return m
    }

    /// - Parameters:
    ///   - minOpacity: splats with (base opacity * temporal opacity) below this are ignored (floaters).
    ///   - lowPercentile / highPercentile: robust bounds, in percent.
    ///   - solidOpacity: same meaning as `SplatObject.solidOpacity` (no temporal opacity).
    public static func compute(asset: SplatvAsset, axis: AxisConvention, steps: Int = 61,
                               solidOpacity: Bool = false, minOpacity: Float = 0.1, lowPercentile: Float = 0.5,
                               highPercentile: Float = 99.5) -> GroundingInfo {
        let n = asset.count
        let a = axis.fileToCanonical
        let upRow = SIMD3<Float>(a.columns.0.y, a.columns.1.y, a.columns.2.y)
        let xRow = SIMD3<Float>(a.columns.0.x, a.columns.1.x, a.columns.2.x)
        let zRow = SIMD3<Float>(a.columns.0.z, a.columns.1.z, a.columns.2.z)

        var ups = [Float](repeating: 0, count: n)
        var visible = [Bool](repeating: false, count: n)
        var perStepLow = [Float]()
        var lowest = Float.greatestFiniteMagnitude
        var highest = -Float.greatestFiniteMagnitude
        var rawLowest = Float.greatestFiniteMagnitude
        var tallest: Float = 0
        var center = SIMD2<Float>(0, 0)
        var footprint: Float = 0

        let bins = 4096
        var hist = [Int](repeating: 0, count: bins)

        for step in 0..<steps {
            let t = steps > 1 ? Float(step) / Float(steps - 1) : 0
            var lo = Float.greatestFiniteMagnitude, hi = -Float.greatestFiniteMagnitude
            var kept = 0
            var sumX: Float = 0, sumZ: Float = 0, sumXX: Float = 0, sumZZ: Float = 0
            for i in 0..<n {
                let dt = t - asset.trbfCenter[i]
                let q = dt / asset.trbfScale[i]
                let q2 = q * q
                if !solidOpacity, q2 > SplatvAsset.temporalCutoff { visible[i] = false; continue }
                let p = asset.position(i, t: t)
                let u = simd_dot(upRow, p)
                rawLowest = min(rawLowest, u)
                if asset.opacity[i] * (solidOpacity ? 1 : exp(-q2)) < minOpacity { visible[i] = false; continue }
                visible[i] = true
                ups[i] = u
                lo = min(lo, u); hi = max(hi, u)
                kept += 1
                if step == 0 {
                    let cx = simd_dot(xRow, p), cz = simd_dot(zRow, p)
                    sumX += cx; sumZ += cz; sumXX += cx * cx; sumZZ += cz * cz
                }
            }
            guard kept > 0, hi > lo else { continue }
            if step == 0 {
                center = SIMD2(sumX / Float(kept), sumZ / Float(kept))
                let varX = sumXX / Float(kept) - center.x * center.x
                let varZ = sumZZ / Float(kept) - center.y * center.y
                footprint = max(varX + varZ, 0).squareRoot()
            }

            // Percentiles with a histogram over [lo, hi] (resolution (hi - lo) / 4096).
            for b in 0..<bins { hist[b] = 0 }
            let scale = Float(bins - 1) / (hi - lo)
            for i in 0..<n where visible[i] {
                hist[Int((ups[i] - lo) * scale)] += 1
            }
            let lowTarget = Int(Float(kept) * lowPercentile / 100)
            let highTarget = Int(Float(kept) * highPercentile / 100)
            var acc = 0
            var pLow = lo, pHigh = hi
            var foundLow = false
            for b in 0..<bins {
                acc += hist[b]
                if !foundLow, acc > lowTarget { pLow = lo + Float(b) / scale; foundLow = true }
                if acc > highTarget { pHigh = lo + Float(b + 1) / scale; break }
            }
            perStepLow.append(pLow)
            lowest = min(lowest, pLow)
            highest = max(highest, pHigh)
            tallest = max(tallest, pHigh - pLow)
        }

        return GroundingInfo(fileHeight: tallest, lowestUp: lowest, highestUp: highest, centerXZ: center,
                             footprintRMS: footprint, rawLowestUp: rawLowest, lowestUpPerStep: perStepLow, steps: steps, axis: axis)
    }
}

/// Playback phase for the 4D time t in [0, 1] (DESIGN.md section 8).
public struct Playback {
    public enum Mode: String { case pingpong, loop }
    public var mode: Mode = .pingpong
    /// Seconds for one pass 0 -> 1.
    public var durationS: Double = 3.0
    public var isPaused = false
    /// Current t in [0, 1]. Set directly to scrub.
    public private(set) var t: Float = 0
    private var phase: Double = 0          // in passes; pingpong uses [0, 2)
    private var lastTime: Double?

    public init(mode: Mode = .pingpong, durationS: Double = 3.0) {
        self.mode = mode
        self.durationS = durationS
    }

    public init(meta: AssetMeta?) {
        self.init(mode: Mode(rawValue: meta?.loop ?? "") ?? .pingpong, durationS: meta?.durationS ?? 3.0)
    }

    public mutating func scrub(to t: Float) {
        self.t = min(max(t, 0), 1)
        phase = Double(self.t)
    }

    /// Advances to presentation time `time` (seconds, any monotonic clock) and returns t.
    @discardableResult
    public mutating func advance(to time: Double) -> Float {
        defer { lastTime = time }
        guard let last = lastTime, !isPaused else { return t }
        let dt = max(0, min(time - last, 0.25))   // clamp long stalls
        phase += dt / max(durationS, 0.01)
        switch mode {
        case .loop:
            phase = phase.truncatingRemainder(dividingBy: 1)
            t = Float(phase)
        case .pingpong:
            phase = phase.truncatingRemainder(dividingBy: 2)
            t = Float(phase < 1 ? phase : 2 - phase)
        }
        return t
    }
}
