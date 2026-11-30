import simd

/// A curve made of segments, each evaluated with a local parameter u in [0, 1].
public protocol PiecewiseCurve {
    associatedtype Point: SIMD where Point.Scalar == Float
    var segmentCount: Int { get }
    var isClosed: Bool { get }
    func point(segment: Int, u: Float) -> Point
}

// MARK: - Centripetal Catmull-Rom (hand-drawn paths, docs/INTERACTION.md 6.2)

/// Catmull-Rom spline with chordal knot spacing |Pi+1 − Pi|^alpha (alpha 0.5 = centripetal, 0 = uniform).
/// Passes through every control point. Centripetal spacing does not form loops or cusps where points
/// bunch up (Yuksel, Schaefer, Keyser 2011). Evaluated with the Barry–Goldman pyramid.
/// Open curves get phantom end points by reflection (P₋₁ = 2P₀ − P₁).
public struct CatmullRom<Point: SIMD>: PiecewiseCurve where Point.Scalar == Float {
    public let points: [Point]
    public let isClosed: Bool
    public let alpha: Float

    public init(points: [Point], closed: Bool = false, alpha: Float = 0.5) {
        precondition(points.count >= 2, "need at least 2 points")
        self.points = points
        self.isClosed = closed && points.count >= 3
        self.alpha = alpha
    }

    public var segmentCount: Int { isClosed ? points.count : points.count - 1 }

    func controlPoint(_ i: Int) -> Point {
        let n = points.count
        if isClosed { return points[((i % n) + n) % n] }
        if i < 0 { return points[0] * 2 - points[1] }
        if i >= n { return points[n - 1] * 2 - points[n - 2] }
        return points[i]
    }

    public func point(segment i: Int, u: Float) -> Point {
        let p0 = controlPoint(i - 1), p1 = controlPoint(i), p2 = controlPoint(i + 1), p3 = controlPoint(i + 2)
        func knot(_ a: Point, _ b: Point) -> Float { max(pow(distance(a, b), alpha), 1e-6) }
        let t0: Float = 0
        let t1 = t0 + knot(p0, p1)
        let t2 = t1 + knot(p1, p2)
        let t3 = t2 + knot(p2, p3)
        let t = t1 + (t2 - t1) * u
        func lerp(_ a: Point, _ b: Point, _ ta: Float, _ tb: Float) -> Point {
            a * ((tb - t) / (tb - ta)) + b * ((t - ta) / (tb - ta))
        }
        let a1 = lerp(p0, p1, t0, t1), a2 = lerp(p1, p2, t1, t2), a3 = lerp(p2, p3, t2, t3)
        let b1 = lerp(a1, a2, t0, t2), b2 = lerp(a2, a3, t1, t3)
        return lerp(b1, b2, t1, t2)
    }
}

// MARK: - Web object animator curve (object-animator.js _interpolateCatmullRom)

/// Uniform Catmull-Rom as the web Scene Composer moves objects: end control points are clamped
/// (P₋₁ = P₀, Pn = Pn−1), not reflected. Ported from
/// `viewer/scene-composer/js/object-animator.js` `_interpolateCatmullRom` (original web project).
public struct WebAnimatorCurve<Point: SIMD>: PiecewiseCurve where Point.Scalar == Float {
    public let points: [Point]
    public var isClosed: Bool { false }

    public init(points: [Point]) {
        precondition(points.count >= 2, "need at least 2 points")
        self.points = points
    }

    public var segmentCount: Int { points.count - 1 }

    public func point(segment: Int, u: Float) -> Point {
        let n = points.count
        let p0 = points[max(0, segment - 1)], p1 = points[segment]
        let p2 = points[min(n - 1, segment + 1)], p3 = points[min(n - 1, segment + 2)]
        let u2 = u * u, u3 = u2 * u
        var a = p1 * 2
        a += (p2 - p0) * u
        a += (p0 * 2 - p1 * 5 + p2 * 4 - p3) * u2
        a += (p1 * 3 - p0 - p2 * 3 + p3) * u3
        return a * 0.5
    }

    /// Web global parameter t in [0, 1] → (segment, u) the way the web does it: totalT = t × (n − 1).
    public func point(globalT t: Float) -> Point {
        let total = t * Float(points.count - 1)
        let seg = min(Int(total.rounded(.down)), points.count - 1)
        if seg >= points.count - 1 { return point(segment: points.count - 2, u: 1) }
        return point(segment: seg, u: total - Float(seg))
    }
}

/// The web Scene Composer's path playback, reproduced exactly (object-animator.js `_initializePath`,
/// `_interpolatePath`, `_computeYawAngles`): 100 samples of `WebAnimatorCurve` at uniform global t,
/// linear interpolation between samples, yaw = atan2(dx, dz) − π/2 per sample (raw angles are lerped
/// without wrapping, like the web), +π when moving backward. Speed is uniform in t, not in distance.
public struct WebAnimatorPlayback {
    public let samples: [SIMD3<Float>]
    public let yawAngles: [Float]

    public init(controlPoints: [SIMD3<Float>], sampleCount: Int = 100) {
        let curve = WebAnimatorCurve(points: controlPoints)
        // object-animator.js: t = i / (numSamples - 1), segment = floor(t * (n - 1)), with p1 = points[segment]
        // even at t = 1 (p1 = last point, p2 = p3 = last point) -> evaluates to the last point.
        var s = [SIMD3<Float>]()
        for i in 0..<sampleCount {
            let t = Float(i) / Float(sampleCount - 1)
            let total = t * Float(controlPoints.count - 1)
            let seg = Int(total.rounded(.down))
            if seg >= controlPoints.count - 1 {
                s.append(controlPoints[controlPoints.count - 1])
            } else {
                s.append(curve.point(segment: seg, u: total - Float(seg)))
            }
        }
        samples = s
        var yaws = [Float]()
        for i in 0..<s.count {
            let d = i < s.count - 1 ? s[i + 1] - s[i] : s[i] - s[i - 1]
            yaws.append(atan2(d.x, d.z) - .pi / 2)
        }
        yawAngles = yaws
    }

    /// Position on the path and web yaw at web time t ∈ [0, 1]; `direction` −1 = moving backward.
    public func pose(t: Float, direction: Int = 1) -> (position: SIMD3<Float>, yaw: Float) {
        let tc = min(max(t, 0), 1)
        let idx = tc * Float(samples.count - 1)
        let i = Int(idx.rounded(.down))
        var position: SIMD3<Float>, yaw: Float
        if i >= samples.count - 1 {
            position = samples[samples.count - 1]
            yaw = yawAngles[yawAngles.count - 1]
        } else {
            let a = idx - Float(i)
            position = samples[i] + (samples[i + 1] - samples[i]) * a
            yaw = yawAngles[i] + a * (yawAngles[i + 1] - yawAngles[i])
        }
        if direction < 0 { yaw += .pi }
        return (position, yaw)
    }
}

// MARK: - Web path editor curve (bezier-math.js buildNaturalSplinePath)

/// Natural cubic spline through the points with uniform parameter (one unit per segment), as cubic Bezier
/// segments — what the web Path Editor draws. Ported from
/// `viewer/scene-composer/js/path-editor/bezier-math.js` `buildNaturalSplinePath` (original web project).
/// Note: the web editor draws this curve but objects move along `WebAnimatorCurve` (README, "web curves").
public struct WebEditorCurve<Point: SIMD>: PiecewiseCurve where Point.Scalar == Float {
    public struct Bezier { public var p0, p1, p2, p3: Point }
    public let segments: [Bezier]
    public var isClosed: Bool { false }
    public var segmentCount: Int { segments.count }

    public init(points w: [Point]) {
        precondition(w.count >= 2, "need at least 2 points")
        let n = w.count - 1
        var c = [Point](repeating: Point(repeating: 0), count: n + 1)
        if n >= 2 {
            let m = n - 1
            for dim in 0..<Point.scalarCount {
                var rhs = [Float](repeating: 0, count: m)
                for j in 0..<m {
                    let idx = j + 1
                    rhs[j] = 3 * (w[idx + 1][dim] - 2 * w[idx][dim] + w[idx - 1][dim])
                }
                var wv = [Float](repeating: 0, count: m), g = [Float](repeating: 0, count: m)
                wv[0] = 4; g[0] = rhs[0]
                for i in 1..<m {
                    let mu = 1 / wv[i - 1]
                    wv[i] = 4 - mu
                    g[i] = rhs[i] - mu * g[i - 1]
                }
                var sol = [Float](repeating: 0, count: m)
                sol[m - 1] = g[m - 1] / wv[m - 1]
                if m >= 2 {
                    for i in stride(from: m - 2, through: 0, by: -1) { sol[i] = (g[i] - sol[i + 1]) / wv[i] }
                }
                for j in 0..<m { c[j + 1][dim] = sol[j] }
            }
        }
        var segs = [Bezier]()
        for i in 0..<n {
            let pi = w[i], pn = w[i + 1]
            let b = (pn - pi) - (c[i] * 2 + c[i + 1]) / 3
            segs.append(Bezier(p0: pi, p1: pi + b / 3, p2: pi + b * (2 / 3) + c[i] / 3, p3: pn))
        }
        segments = segs
    }

    public func point(segment: Int, u: Float) -> Point {
        let s = segments[segment]
        let mt = 1 - u
        return s.p0 * (mt * mt * mt) + s.p1 * (3 * mt * mt * u) + s.p2 * (3 * mt * u * u) + s.p3 * (u * u * u)
    }
}

// MARK: - Arc-length table (constant-speed parameterization)

/// The curve resampled at equal arc-length spacing (default 1 cm; a 10 m path = 1,000 points), so that a
/// distance along the path maps to a point without speed changes where control points are dense.
public struct ArcLengthTable<Point: SIMD> where Point.Scalar == Float {
    public let spacing: Float
    public let isClosed: Bool
    /// samples[k] is at distance k × spacing; the last sample is the curve end (open) and may be closer.
    public let samples: [Point]
    public let length: Float

    public init<C: PiecewiseCurve>(curve: C, spacing: Float = 0.01) where C.Point == Point {
        precondition(spacing > 0)
        self.spacing = spacing
        self.isClosed = curve.isClosed
        // 1. Dense polyline: subdivide each segment finer than the output spacing.
        var dense = [curve.point(segment: 0, u: 0)]
        for s in 0..<curve.segmentCount {
            let a = curve.point(segment: s, u: 0), b = curve.point(segment: s, u: 1)
            let mid = curve.point(segment: s, u: 0.5)
            let rough = distance(a, mid) + distance(mid, b)
            let k = max(16, Int((rough / (spacing * 0.25)).rounded(.up)))
            for j in 1...k { dense.append(curve.point(segment: s, u: Float(j) / Float(k))) }
        }
        // 2. Walk the polyline and drop a sample every `spacing`.
        var out = [dense[0]]
        var total: Float = 0
        var next = spacing
        for i in 1..<dense.count {
            let a = dense[i - 1], b = dense[i]
            let seg = distance(a, b)
            guard seg > 0 else { continue }
            while total + seg >= next {
                let f = (next - total) / seg
                out.append(a + (b - a) * f)
                next += spacing
            }
            total += seg
        }
        if isClosed {
            // The walk ends where it started: drop a final sample that duplicates sample 0.
            if out.count > 1, Float(out.count - 1) * spacing >= total - spacing * 1e-3 { out.removeLast() }
        } else if let last = dense.last, distance(out[out.count - 1], last) > spacing * 1e-3 {
            out.append(last)
        }
        samples = out
        length = total
    }

    /// Wraps (closed) or clamps (open) a distance to [0, length].
    public func normalize(_ s: Float) -> Float {
        guard length > 0 else { return 0 }
        if isClosed {
            let r = s.truncatingRemainder(dividingBy: length)
            return r < 0 ? r + length : r
        }
        return min(max(s, 0), length)
    }

    public func position(at s: Float) -> Point {
        let d = normalize(s)
        let x = d / spacing
        let i = Int(x.rounded(.down))
        if isClosed {
            let n = samples.count
            let a = samples[i % n]
            let b = (i + 1) < n ? samples[i + 1] : samples[0]
            // Last closed interval is shorter than `spacing`: scale its fraction to the real gap.
            let gapEnd = (i + 1) < n ? Float(i + 1) * spacing : length
            let f = (d - Float(i) * spacing) / max(gapEnd - Float(i) * spacing, 1e-9)
            return a + (b - a) * min(max(f, 0), 1)
        }
        if i >= samples.count - 1 { return samples[samples.count - 1] }
        let gapEnd = min(Float(i + 1) * spacing, length)
        let f = (d - Float(i) * spacing) / max(gapEnd - Float(i) * spacing, 1e-9)
        return samples[i] + (samples[i + 1] - samples[i]) * min(max(f, 0), 1)
    }

    /// Unit tangent by central difference over ±`delta` (one-sided at the ends of an open path).
    public func tangent(at s: Float, delta: Float = 0.02) -> Point {
        let a: Point, b: Point
        if isClosed {
            a = position(at: s - delta); b = position(at: s + delta)
        } else {
            let lo = max(min(s, length) - delta, 0), hi = min(max(s, 0) + delta, length)
            a = position(at: lo); b = position(at: hi)
        }
        let v = b - a
        let l = (v * v).sum().squareRoot()
        return l > 1e-9 ? v / l : Point(repeating: 0)
    }
}

extension ArcLengthTable where Point == FloorPoint {
    /// Smallest turn radius along the path: circumradius of points `h` apart on either side, every `h`.
    public func minimumTurnRadius(h: Float = 0.05) -> Float {
        guard length > 2 * h else { return .infinity }
        var best = Float.infinity
        var s = isClosed ? 0 : h
        let end = isClosed ? length : length - h
        while s <= end {
            let a = position(at: s - h), b = position(at: s), c = position(at: s + h)
            let ab = distance(a, b), bc = distance(b, c), ca = distance(c, a)
            let cross = abs((b - a).x * (c - a).y - (b - a).y * (c - a).x)   // 2 × triangle area
            if cross > 1e-12 { best = min(best, ab * bc * ca / (2 * cross)) }
            s += h
        }
        return best
    }
}
