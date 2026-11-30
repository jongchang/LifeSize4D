import simd

// Conventions (same as the app, docs/DESIGN.md section 6):
// - Room = ARKit world, meters, +y up, right-handed.
// - A floor point is SIMD2<Float>(x, z): `.x` is world x, `.y` is world z (not height).
// - Yaw is a rotation about +y. An object with yaw θ has its canonical forward (+z) pointing at
//   (sin θ, cos θ) on the floor, i.e. θ = atan2(f.x, f.z). This matches SplatMath.rotationY in SplatCore.

public typealias FloorPoint = SIMD2<Float>

@inlinable
func length<V: SIMD>(_ v: V) -> Float where V.Scalar == Float {
    (v * v).sum().squareRoot()
}

@inlinable
func distance<V: SIMD>(_ a: V, _ b: V) -> Float where V.Scalar == Float {
    length(a - b)
}

/// Wraps an angle to (-π, π].
@inlinable
public func wrapAngle(_ a: Float) -> Float {
    var r = a.truncatingRemainder(dividingBy: 2 * .pi)
    if r <= -.pi { r += 2 * .pi }
    if r > .pi { r -= 2 * .pi }
    return r
}

/// Yaw that makes the canonical forward (+z) point along `direction` (floor x, z).
@inlinable
public func yawFacing(_ direction: FloorPoint) -> Float {
    atan2(direction.x, direction.y)
}

/// Rotates a floor vector by `yaw` about +y (same rotation as SplatMath.rotationY).
@inlinable
public func rotateFloor(_ v: FloorPoint, by yaw: Float) -> FloorPoint {
    let c = cos(yaw), s = sin(yaw)
    return FloorPoint(v.x * c + v.y * s, -v.x * s + v.y * c)
}

@inlinable
func floorXZ(_ p: SIMD3<Float>) -> FloorPoint { FloorPoint(p.x, p.z) }
