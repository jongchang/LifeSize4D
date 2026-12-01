import SpaceModel
import XCTest
import simd

func assertClose<V: SIMD>(_ a: V, _ b: V, _ tolerance: Float, _ message: String = "", file: StaticString = #filePath,
                          line: UInt = #line) where V.Scalar == Float {
    let difference = ((a - b) * (a - b)).sum().squareRoot()
    XCTAssertLessThanOrEqual(difference, tolerance, "\(a) vs \(b) (diff \(difference)) \(message)", file: file, line: line)
}

func assertClose(_ a: Float, _ b: Float, _ tolerance: Float, _ message: String = "", file: StaticString = #filePath,
                 line: UInt = #line) {
    XCTAssertLessThanOrEqual(abs(a - b), tolerance, "\(a) vs \(b) \(message)", file: file, line: line)
}

/// Angle difference wrapped to (-π, π].
func angleDifference(_ a: Float, _ b: Float) -> Float {
    var d = (a - b).truncatingRemainder(dividingBy: 2 * .pi)
    if d <= -.pi { d += 2 * .pi }
    if d > .pi { d -= 2 * .pi }
    return d
}

func assertClose(_ a: FloorPose, _ b: FloorPose, _ tolerance: Float, file: StaticString = #filePath, line: UInt = #line) {
    assertClose(SIMD2(a.x, a.z), SIMD2(b.x, b.z), tolerance, "position", file: file, line: line)
    XCTAssertLessThanOrEqual(abs(angleDifference(a.yaw, b.yaw)), tolerance, "yaw \(a.yaw) vs \(b.yaw)", file: file, line: line)
}

/// A rigid motion of the room: rotation `yaw` about +y (same convention as SplatMath.rotationY), then translation.
/// Stands in for "the same physical marks seen from a new ARKit session".
struct RoomMotion {
    var yaw: Float
    var translation: SIMD3<Float>

    func apply(_ p: SIMD3<Float>) -> SIMD3<Float> {
        let c = cos(yaw), s = sin(yaw)
        return SIMD3(p.x * c + p.z * s, p.y, -p.x * s + p.z * c) + translation
    }

    func apply(_ pose: FloorPose) -> FloorPose {
        let p = apply(SIMD3(pose.x, 0, pose.z))
        return FloorPose(x: p.x, z: p.z, yaw: pose.yaw + yaw)
    }
}

/// Deterministic pseudo-random numbers for the round-trip tests.
struct SeededRandom {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next(in range: ClosedRange<Float>) -> Float {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        let unit = Float(state >> 40) / Float(1 << 24)
        return range.lowerBound + (range.upperBound - range.lowerBound) * unit
    }
}
