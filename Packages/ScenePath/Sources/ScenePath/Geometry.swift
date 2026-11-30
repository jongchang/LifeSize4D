import simd

/// A ray in room space. `direction` is normalized on init.
public struct Ray: Equatable {
    public var origin: SIMD3<Float>
    public var direction: SIMD3<Float>

    public init(origin: SIMD3<Float>, direction: SIMD3<Float>) {
        self.origin = origin
        self.direction = simd_normalize(direction)
    }

    /// Ray from `from` through `through` (for example head -> index fingertip, docs/INTERACTION.md 6.1).
    public init(from: SIMD3<Float>, through: SIMD3<Float>) {
        self.init(origin: from, direction: through - from)
    }

    public func point(at t: Float) -> SIMD3<Float> { origin + t * direction }
}

// MARK: - Ray / floor

/// Intersection of a ray with the horizontal floor plane y = `floorY`.
///
/// Returns nil when the ray does not go down toward the floor, or when it meets the floor at a grazing angle
/// below `minGrazingDegrees` (docs/INTERACTION.md 6.1: below about 8° a 1° wobble moves the hit by tens of
/// centimeters, so that input is dropped), or when the hit is farther than `maxDistance` along the ray.
public func intersectFloor(_ ray: Ray, floorY: Float, minGrazingDegrees: Float = 8, maxDistance: Float = 20) -> SIMD3<Float>? {
    let down = -ray.direction.y                       // sin of the angle between the ray and the floor plane
    guard down > 0, down >= sin(minGrazingDegrees * .pi / 180) else { return nil }
    let t = (ray.origin.y - floorY) / down
    guard t >= 0, t <= maxDistance else { return nil }
    var p = ray.point(at: t)
    p.y = floorY
    return p
}

// MARK: - Picking proxy (upright cylinder)

/// Upright cylinder standing on the floor, used to pick an object with a ray (docs/INTERACTION.md 1).
public struct PickProxy: Equatable {
    /// Floor point under the object (its placement), y = floor height.
    public var base: SIMD3<Float>
    public var radius: Float
    public var height: Float

    public init(base: SIMD3<Float>, radius: Float, height: Float) {
        self.base = base
        self.radius = radius
        self.height = height
    }

    /// Proxy radius from the grounding footprint: max(2 × footprintRMS × scale, minimum) + margin.
    /// `footprintRMS` is GroundingInfo.footprintRMS (file units), `scale` is meters per file unit.
    public static func radius(footprintRMS: Float, scale: Float, minimum: Float = 0.15, margin: Float = 0) -> Float {
        max(2 * footprintRMS * scale, minimum) + margin
    }

    public struct Hit: Equatable {
        /// Distance along the ray to the first surface hit (0 when the ray starts inside).
        public var t: Float
        /// Closest horizontal distance between the ray (t ≥ 0) and the cylinder axis, divided by the radius.
        /// 0 = aimed at the axis, 1 = grazing the side.
        public var centeredness: Float
    }

    public func intersect(_ ray: Ray) -> Hit? {
        let o = ray.origin - base
        let d = ray.direction
        let o2 = FloorPoint(o.x, o.z), d2 = FloorPoint(d.x, d.z)
        let a = simd_dot(d2, d2)
        let r2 = radius * radius

        // Horizontal closest approach of the ray to the axis line.
        let tClosest = a > 1e-12 ? max(-simd_dot(o2, d2) / a, 0) : 0
        let axisDist = length(o2 + tClosest * d2)
        let centered = axisDist / radius

        func inside(_ p: SIMD3<Float>) -> Bool {
            simd_dot(FloorPoint(p.x, p.z), FloorPoint(p.x, p.z)) <= r2 * (1 + 1e-5) && p.y >= -1e-5 && p.y <= height + 1e-5
        }
        if inside(o) { return Hit(t: 0, centeredness: centered) }

        var best = Float.infinity
        // Side: |o2 + t d2|² = r²
        if a > 1e-12 {
            let b = 2 * simd_dot(o2, d2)
            let c = simd_dot(o2, o2) - r2
            let disc = b * b - 4 * a * c
            if disc >= 0 {
                let sq = disc.squareRoot()
                for t in [(-b - sq) / (2 * a), (-b + sq) / (2 * a)] where t >= 0 && t < best {
                    let y = o.y + t * d.y
                    if y >= 0, y <= height { best = t }
                }
            }
        }
        // Caps: y = 0 and y = height
        if abs(d.y) > 1e-9 {
            for capY in [Float(0), height] {
                let t = (capY - o.y) / d.y
                guard t >= 0, t < best else { continue }
                let p = o + t * d
                if simd_dot(FloorPoint(p.x, p.z), FloorPoint(p.x, p.z)) <= r2 { best = t }
            }
        }
        return best.isFinite ? Hit(t: best, centeredness: centered) : nil
    }
}

/// Picks one of `proxies` with `ray` (docs/INTERACTION.md 1 and 7).
///
/// Decision: among the proxies the ray hits, the one aimed at most centrally wins (smallest
/// `centeredness`); when two are within `tieTolerance` of each other, the nearer one along the ray wins.
/// So aiming at the middle of a partly hidden object behind another one still picks it, and two objects
/// in a line pick the front one.
public func pick(_ ray: Ray, among proxies: [PickProxy], tieTolerance: Float = 0.1) -> Int? {
    var bestIndex: Int?
    var bestHit: PickProxy.Hit?
    for (i, proxy) in proxies.enumerated() {
        guard let hit = proxy.intersect(ray) else { continue }
        if let b = bestHit {
            let better = hit.centeredness < b.centeredness - tieTolerance
                || (abs(hit.centeredness - b.centeredness) <= tieTolerance && hit.t < b.t)
            if !better { continue }
        }
        bestIndex = i
        bestHit = hit
    }
    return bestIndex
}
