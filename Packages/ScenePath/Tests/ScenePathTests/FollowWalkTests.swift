import XCTest
import simd
@testable import ScenePath

final class FollowWalkTests: XCTestCase {
    /// The body (object origin + its in-file offset turned by yaw) must sit on the path.
    func bodyOnPath(_ w: FollowWalk, _ pose: FollowWalk.Pose, _ m: InFileMotion, t: Float) -> FloorPoint {
        pose.position + rotateFloor(m.offset(at: t), by: pose.yaw)
    }

    func testStraightForwardMotionStaysOnPath() {
        let path = FloorPath(controlPoints: [floor(0, 0), floor(0, 5)], closed: false)
        let m = InFileMotion.linear(perPass: floor(0, 0.26))
        var w = FollowWalk(path: path, mode: .inFileMotion(m))
        var p = w.pose(t: 0, dt: 0)
        assertClose(p.position, floor(0, 0), 1e-5)
        assertClose(p.yaw, 0, 1e-5)
        w.advance(from: 0, to: 0.5)
        assertClose(w.distance, 0.13, 1e-5)
        p = w.pose(t: 0.5, dt: 1 / 90)
        assertClose(p.bodyPosition, floor(0, 0.13), 1e-4)
        assertClose(p.position, floor(0, 0), 1e-4, "file origin stays: the file itself moved the body")
        assertClose(bodyOnPath(w, p, m, t: 0.5), p.bodyPosition, 1e-4)
    }

    func testPenguinLikeSidewaysDriftTurnsBody() {
        // penguin_walk at 1.0 m: +259 mm forward, -53 mm sideways per pass (out/stride/stride_all.txt).
        let m = InFileMotion.linear(perPass: floor(-0.053, 0.259))
        assertClose(m.headingOffset, atan2(-0.053, 0.259), 1e-6)
        let path = FloorPath(controlPoints: [floor(0, 0), floor(5, 0)], closed: false)
        var w = FollowWalk(path: path, mode: .inFileMotion(m))
        _ = w.pose(t: 0, dt: 0)
        for k in 1...10 {
            let t0 = Float(k - 1) / 10, t1 = Float(k) / 10
            w.advance(from: t0, to: t1)
            let p = w.pose(t: t1, dt: 1 / 90)
            assertClose(rotateFloor(m.direction!, by: p.yaw), floor(1, 0), 1e-4, "walking direction follows the tangent")
            assertClose(bodyOnPath(w, p, m, t: t1), p.bodyPosition, 1e-4, "body on the path at t \(t1)")
        }
        assertClose(w.distance, simd_length(m.net), 1e-4)
    }

    func testPingpongWalksBackAndLoopWrapsForward() {
        let path = FloorPath(controlPoints: [floor(0, 0), floor(0, 5)], closed: false)
        let m = InFileMotion.linear(perPass: floor(0, 0.26))
        var w = FollowWalk(path: path, mode: .inFileMotion(m))
        w.advance(from: 0, to: 1)
        w.advance(from: 1, to: 0.5)
        assertClose(w.distance, 0.13, 1e-5)
        XCTAssertTrue(FollowWalk.didWrap(from: 0.95, to: 0.02))
        XCTAssertFalse(FollowWalk.didWrap(from: 0.98, to: 0.97))
        XCTAssertFalse(FollowWalk.didWrap(from: 0.2, to: 0.3))
        w.advance(from: 0.9, to: 0.1, wrapped: true)
        assertClose(w.distance, 0.13 + 0.052, 1e-5)
    }

    func testNonlinearMotionTable() {
        let m = InFileMotion(offsets: [floor(0, 0), floor(0, 0.2), floor(0, 0.2), floor(0, 0.4)])
        assertClose(m.offset(at: 0.5), floor(0, 0.2), 1e-6)
        assertClose(m.along(at: 1.0 / 3), 0.2, 1e-6)
        assertClose(m.along(at: 1.0 / 6), 0.1, 1e-6)
        XCTAssertTrue(InFileMotion.linear(perPass: floor(0.01, 0.03)).isInPlace(height: 1))
        XCTAssertFalse(InFileMotion.linear(perPass: floor(0, 0.26)).isInPlace(height: 1))
        XCTAssertNil(InFileMotion.none.direction)
        let fromUnits = InFileMotion(canonicalCentroids: [floor(1, 1), floor(1, 1.3871)], metersPerUnit: 0.6697)
        assertClose(fromUnits.net, floor(0, 0.25918), 1e-4)
    }

    func testOpenPathStopsAtEnd() {
        let path = FloorPath(controlPoints: [floor(0, 0), floor(1, 0)], closed: false)
        var w = FollowWalk(path: path, mode: .stride(metersPerPass: 0.4))
        w.advance(from: 0, to: 1); XCTAssertFalse(w.reachedEnd)
        w.advance(from: 0, to: 1); XCTAssertFalse(w.reachedEnd)
        w.advance(from: 0, to: 1)
        XCTAssertTrue(w.reachedEnd)
        assertClose(w.distance, path.length, 1e-6)
        w.advance(from: 1, to: 0.5)
        XCTAssertFalse(w.reachedEnd, "walking back from the end")
    }

    func testClosedPathWraps() {
        let pts = (0..<12).map { i -> FloorPoint in
            let a = Float(i) / 12 * 2 * .pi
            return floor(0.5 * cos(a), 0.5 * sin(a))
        }
        let path = FloorPath(controlPoints: pts, closed: true)
        var w = FollowWalk(path: path, mode: .stride(metersPerPass: 1))
        for _ in 0..<4 { w.advance(from: 0, to: 1) }
        assertClose(w.distance, 4 - path.length, 1e-4)
        XCTAssertFalse(w.reachedEnd)
    }

    func testYawLowPass() {
        let path = FloorPath(controlPoints: [floor(0, 0), floor(2, 0), floor(2, 2)], closed: false)
        var w = FollowWalk(path: path, mode: .stride(metersPerPass: path.length))
        let start = w.pose(t: 0, dt: 0).yaw
        assertClose(start, yawFacing(path.tangent(at: 0)), 1e-6, "first pose snaps to the tangent")
        w.advance(from: 0, to: 1)
        let target = yawFacing(path.tangent(at: w.distance))
        let y = w.pose(t: 1, dt: 0.15).yaw
        let expected = start + wrapAngle(target - start) * (1 - exp(-1))
        assertClose(y, expected, 1e-4, "one time constant = 63% of the way")
    }
}
