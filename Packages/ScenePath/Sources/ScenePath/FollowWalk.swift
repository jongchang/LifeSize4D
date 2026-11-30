import simd

// Walking along a floor path (docs/INTERACTION.md 6.3).
//
// Measured 2026-11-18 (`SplatHarness --stride`, out/stride/stride_all.txt): 6 of the 8 animal assets move
// their body inside the file over one pass t = 0 → 1 (penguin_walk: +259 mm forward, −53 mm sideways at
// 1.0 m height). So the object cannot simply be slid along the path: the file's own progress has to be
// removed and replaced by progress along the path, or the body runs ahead of / behind its placement.
// The progress is not linear in t for most assets (centroid off a straight line by 12–165 mm), so the
// motion is a table over t, not one number.

/// Horizontal body motion inside an asset file over t ∈ [0, 1].
public struct InFileMotion: Equatable {
    /// Body offset from t = 0 at uniform t steps, canonical axes (x = right, y = forward z), meters at the
    /// object's current size. offsets[0] is (0, 0).
    public let offsets: [FloorPoint]

    public init(offsets: [FloorPoint]) {
        precondition(offsets.count >= 2, "need at least 2 steps")
        let o0 = offsets[0]
        self.offsets = offsets.map { $0 - o0 }
    }

    /// From centroids in canonical file units (what `SplatHarness --stride` computes) and meters per unit.
    public init(canonicalCentroids: [FloorPoint], metersPerUnit: Float) {
        self.init(offsets: canonicalCentroids.map { $0 * metersPerUnit })
    }

    public static func linear(perPass: FloorPoint) -> InFileMotion { InFileMotion(offsets: [.zero, perPass]) }
    public static let none = InFileMotion(offsets: [.zero, .zero])

    public var net: FloorPoint { offsets[offsets.count - 1] }

    /// Walking direction in canonical axes (unit), nil when the asset walks in place.
    public var direction: FloorPoint? {
        let l = length(net)
        return l > 1e-4 ? net / l : nil
    }

    /// Angle of the walking direction from the canonical forward (+z). penguin_walk: about −11.6°.
    public var headingOffset: Float { direction.map(yawFacing) ?? 0 }

    public func offset(at t: Float) -> FloorPoint {
        let x = min(max(t, 0), 1) * Float(offsets.count - 1)
        let i = min(Int(x.rounded(.down)), offsets.count - 2)
        return offsets[i] + (offsets[i + 1] - offsets[i]) * (x - Float(i))
    }

    /// Progress along the walking direction at t (meters).
    public func along(at t: Float) -> Float {
        guard let d = direction else { return 0 }
        return simd_dot(offset(at: t), d)
    }

    /// In place when the net motion is below `fraction` of the object height (5% = 50 mm at 1 m).
    public func isInPlace(height: Float, fraction: Float = 0.05) -> Bool { length(net) < fraction * height }
}

public struct FollowWalk {
    public enum Mode: Equatable {
        /// The asset walks inside the file: progress along the path = the file's own progress (no foot sliding).
        case inFileMotion(InFileMotion)
        /// The asset walks in place: progress = stride × Δt (strideM entered by a person, docs/INTERACTION.md 6.3).
        case stride(metersPerPass: Float)
    }

    public struct Pose: Equatable {
        /// Object placement on the floor (the app's placement x, z): model = T(x, floorY, z) · Ry(yaw) · grounded.
        public var position: FloorPoint
        public var yaw: Float
        /// Where the body is on the path (for the selection ring / debug dot).
        public var bodyPosition: FloorPoint
    }

    public let path: FloorPath
    public var mode: Mode
    /// Low-pass time constant of the yaw (docs/INTERACTION.md 6.3: 0.15 s).
    public var yawTimeConstant: Float = 0.15
    public private(set) var distance: Float
    /// True when an open path's end (or start, walking backward) stopped the object. The app pauses there.
    public private(set) var reachedEnd = false
    private var filteredYaw: Float?

    public init(path: FloorPath, mode: Mode, startDistance: Float = 0) {
        self.path = path
        self.mode = mode
        self.distance = path.table.normalize(startDistance)
    }

    /// Loop playback wrapped from near 1 back to near 0 between two frames.
    public static func didWrap(from t0: Float, to t1: Float) -> Bool { t1 < t0 - 0.5 }

    /// Moves along the path for the playback step t0 → t1 (signed: pingpong's way back walks backward).
    /// `wrapped` = loop playback passed t = 1 and restarted (then the step is (1 − t0) + t1, forward).
    public mutating func advance(from t0: Float, to t1: Float, wrapped: Bool = false) {
        let delta: Float
        switch mode {
        case .inFileMotion(let m):
            delta = wrapped ? (m.along(at: 1) - m.along(at: t0)) + (m.along(at: t1) - m.along(at: 0))
                            : m.along(at: t1) - m.along(at: t0)
        case .stride(let l):
            delta = l * (wrapped ? (1 - t0) + t1 : t1 - t0)
        }
        let d = distance + delta
        if path.isClosed {
            distance = path.table.normalize(d)
            reachedEnd = false
        } else {
            reachedEnd = (delta > 0 && d >= path.length) || (delta < 0 && d <= 0)
            distance = min(max(d, 0), path.length)
        }
    }

    /// Placement at playback time t. `dt` (seconds since the last call) drives the yaw low-pass.
    public mutating func pose(t: Float, dt: Float) -> Pose {
        let body = path.position(at: distance)
        let tangent = path.tangent(at: distance)
        var heading: Float = 0
        var progress = FloorPoint.zero
        if case .inFileMotion(let m) = mode, let dir = m.direction {
            heading = m.headingOffset
            progress = dir * m.along(at: t)
        }
        // Turn so that the walking direction (not necessarily the face) follows the tangent.
        let target = length(tangent) > 0 ? wrapAngle(yawFacing(tangent) - heading) : (filteredYaw ?? 0)
        let yaw: Float
        if let y = filteredYaw, dt > 0 {
            let k = 1 - exp(-dt / max(yawTimeConstant, 1e-4))
            yaw = wrapAngle(y + wrapAngle(target - y) * k)
        } else {
            yaw = filteredYaw ?? target
        }
        filteredYaw = yaw
        // Remove the file's own progress so the body (not the file origin) sits on the path.
        let position = body - rotateFloor(progress, by: yaw)
        return Pose(position: position, yaw: yaw, bodyPosition: body)
    }
}
