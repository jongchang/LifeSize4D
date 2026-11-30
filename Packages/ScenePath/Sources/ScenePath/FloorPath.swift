import simd

// Hand-drawn floor path pipeline (docs/INTERACTION.md 6.2):
// pen samples → StrokeCollector (exponential smoothing, ≥ 5 cm spacing) → Ramer–Douglas–Peucker (3 cm)
// → closed if the end is within 0.3 m of the start → centripetal Catmull–Rom → 1 cm arc-length table
// → if the tightest turn is below the limit, smooth the control points and rebuild (at most 3 times).

// MARK: - Stroke collection

public struct StrokeCollector {
    /// Weight of the new sample in the exponential smoothing (1 = no smoothing).
    public var smoothing: Float = 0.5
    public var minSpacing: Float = 0.05
    public private(set) var points: [FloorPoint] = []
    private var filtered: FloorPoint?

    public init() {}

    public mutating func add(_ p: FloorPoint) {
        let f = filtered.map { $0 + (p - $0) * smoothing } ?? p
        filtered = f
        if let last = points.last {
            if distance(f, last) >= minSpacing { points.append(f) }
        } else {
            points.append(f)
        }
    }

    /// Pen up: keeps the last smoothed position so the stroke is not cut short (if it is ≥ 1 cm away).
    public mutating func finish() {
        if let f = filtered, let last = points.last, distance(f, last) >= 0.01, f != last { points.append(f) }
        filtered = nil
    }
}

// MARK: - Ramer–Douglas–Peucker

/// Keeps the points that deviate more than `tolerance` from the chord of their span (iterative, no recursion).
public func simplifyRDP<Point: SIMD>(_ points: [Point], tolerance: Float) -> [Point] where Point.Scalar == Float {
    guard points.count > 2 else { return points }
    var keep = [Bool](repeating: false, count: points.count)
    keep[0] = true
    keep[points.count - 1] = true
    var stack = [(0, points.count - 1)]
    while let (lo, hi) = stack.popLast() {
        guard hi > lo + 1 else { continue }
        let a = points[lo], b = points[hi]
        let ab = b - a
        let abLen2 = (ab * ab).sum()
        var worst = -Float.infinity
        var worstIndex = lo
        for i in (lo + 1)..<hi {
            let ap = points[i] - a
            let d: Float
            if abLen2 < 1e-12 {
                d = length(ap)
            } else {
                let t = min(max((ap * ab).sum() / abLen2, 0), 1)
                d = length(ap - ab * t)
            }
            if d > worst { worst = d; worstIndex = i }
        }
        if worst > tolerance {
            keep[worstIndex] = true
            stack.append((lo, worstIndex))
            stack.append((worstIndex, hi))
        }
    }
    return zip(points, keep).compactMap { $0.1 ? $0.0 : nil }
}

// MARK: - Floor path

/// A path on the floor (x, z in room meters) with a constant-speed table.
public struct FloorPath {
    public enum Interpolation: String, Codable {
        /// Hand-drawn paths (docs/INTERACTION.md 6.2).
        case centripetalCatmullRom
        /// Paths imported from the web Scene Composer: the same curve the web object animator follows.
        case webCatmullRom
    }

    public let controlPoints: [FloorPoint]
    public let isClosed: Bool
    public let interpolation: Interpolation
    public let table: ArcLengthTable<FloorPoint>

    public var length: Float { table.length }

    public init(controlPoints: [FloorPoint], closed: Bool, interpolation: Interpolation = .centripetalCatmullRom,
                spacing: Float = 0.01) {
        precondition(controlPoints.count >= 2, "need at least 2 points")
        self.controlPoints = controlPoints
        self.interpolation = interpolation
        switch interpolation {
        case .centripetalCatmullRom:
            let curve = CatmullRom(points: controlPoints, closed: closed, alpha: 0.5)
            isClosed = curve.isClosed
            table = ArcLengthTable(curve: curve, spacing: spacing)
        case .webCatmullRom:
            isClosed = false   // the web animator has no closed paths
            table = ArcLengthTable(curve: WebAnimatorCurve(points: controlPoints), spacing: spacing)
        }
    }

    public func position(at s: Float) -> FloorPoint { table.position(at: s) }
    public func tangent(at s: Float) -> FloorPoint { table.tangent(at: s) }

    /// Points every `step` meters, for the dotted-line decals (docs/INTERACTION.md 6.2: 10 cm → 100 dots for 10 m).
    public func dots(step: Float = 0.1) -> [FloorPoint] {
        guard length > 0 else { return [position(at: 0)] }
        let n = Int((length / step).rounded(.down))
        var out = (0...n).map { position(at: Float($0) * step) }
        if !isClosed, length - Float(n) * step > step * 0.5 { out.append(position(at: length)) }
        return out
    }
}

public struct FloorPathBuilder {
    public var rdpTolerance: Float = 0.03
    public var closeDistance: Float = 0.3
    /// Paths shorter than this are treated as accidental (no path).
    public var minimumLength: Float = 0.2
    /// Smooth until the tightest turn radius is at least this (docs/INTERACTION.md 6.2: 0.3 × body length).
    /// nil = no check.
    public var minimumTurnRadius: Float?
    public var maxSmoothingPasses = 3
    public var spacing: Float = 0.01

    public init() {}

    public struct Result {
        public var path: FloorPath
        public var smoothingPasses: Int
        public var turnRadius: Float
    }

    public func build(stroke raw: [FloorPoint]) -> Result? {
        guard raw.count >= 2 else { return nil }
        var strokeLength: Float = 0
        for i in 1..<raw.count { strokeLength += distance(raw[i - 1], raw[i]) }
        guard strokeLength >= minimumLength else { return nil }

        var points = simplifyRDP(raw, tolerance: rdpTolerance)
        // Closed when the stroke comes back near its start (and is not a tiny scribble).
        var closed = false
        if points.count >= 3, distance(points[0], points[points.count - 1]) < closeDistance,
           strokeLength > 3 * closeDistance {
            closed = true
            points.removeLast()
            if points.count < 3 { closed = false; points = [raw[0], raw[raw.count - 1]] }
        }
        guard points.count >= 2, distance(points[0], points[points.count - 1]) > 1e-4 || closed else { return nil }

        var path = FloorPath(controlPoints: points, closed: closed, spacing: spacing)
        var radius = path.table.minimumTurnRadius()
        var passes = 0
        if let limit = minimumTurnRadius {
            while radius < limit, passes < maxSmoothingPasses, points.count >= 3 {
                points = laplacianSmooth(points, closed: closed)
                path = FloorPath(controlPoints: points, closed: closed, spacing: spacing)
                radius = path.table.minimumTurnRadius()
                passes += 1
            }
        }
        return Result(path: path, smoothingPasses: passes, turnRadius: radius)
    }

    /// One pass of P'i = Pi + 0.5 (mean(Pi−1, Pi+1) − Pi); end points of an open path stay.
    func laplacianSmooth(_ p: [FloorPoint], closed: Bool) -> [FloorPoint] {
        let n = p.count
        var out = p
        for i in 0..<n {
            if !closed, i == 0 || i == n - 1 { continue }
            let a = p[(i - 1 + n) % n], b = p[(i + 1) % n]
            out[i] = p[i] + ((a + b) * 0.5 - p[i]) * 0.5
        }
        return out
    }
}
