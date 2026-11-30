import XCTest
import simd
@testable import ScenePath

final class ManipulationTests: XCTestCase {
    func testTapAndDrag() {
        var c = PinchClassifier()
        c.begin(time: 0, handPosition: .zero)
        XCTAssertEqual(c.end(time: 0.2, handPosition: SIMD3(0.01, 0, 0)), .tap)

        c.begin(time: 1, handPosition: .zero)
        XCTAssertEqual(c.update(time: 1.1, handPosition: SIMD3(0.03, 0, 0)), .drag)
        XCTAssertEqual(c.end(time: 1.15, handPosition: SIMD3(0.0, 0, 0)), .dragEnded)

        c.begin(time: 2, handPosition: .zero)
        XCTAssertEqual(c.end(time: 2.4, handPosition: .zero), .dragEnded, "held too long is not a tap")
    }

    func testFloorDragGainAndLimits() {
        let head = SIMD3<Float>(0, 1.6, 0)
        let hand0 = SIMD3<Float>(0.2, 1.2, -0.4)          // 0.6 m from the head
        var d = FloorDrag()
        d.begin(objectPosition: floor(0, -3), handPosition: hand0, headPosition: head)
        assertClose(d.gain, 5, 1e-5)
        assertClose(d.update(handPosition: hand0 + SIMD3(0.1, 0, 0), headPosition: head), floor(0.5, -3), 1e-5)
        assertClose(d.update(handPosition: hand0 + SIMD3(0.1, 0.3, 0), headPosition: head), floor(0.5, -3), 1e-5,
                    "hand height is ignored")
        assertClose(d.update(handPosition: hand0 + SIMD3(0, 0, -0.8), headPosition: head), floor(0, -6), 1e-5, "max 6 m")
        assertClose(d.update(handPosition: hand0 + SIMD3(0, 0, 0.55), headPosition: head), floor(0, -0.5), 1e-5, "min 0.5 m")
    }

    func testTwoHandYawAndScale() {
        let l = SIMD3<Float>(-0.2, 1, -0.5), r = SIMD3<Float>(0.2, 1, -0.5)
        var g = TwoHandTransform()
        g.begin(left: l, right: r, objectYaw: 0.1)
        // Turn the hand-to-hand vector by +30° about +y (same rotation as the object yaw).
        let turn: Float = 30 * .pi / 180
        let v = rotateFloor(FloorPoint(0.4, 0), by: turn)
        let r2 = SIMD3(l.x + v.x, 1, l.z + v.y)
        assertClose(g.yaw(left: l, right: r2), 0.1 + turn, 1e-5)

        g.begin(left: l, right: r, objectYaw: 3.0)
        let v2 = rotateFloor(FloorPoint(0.4, 0), by: 0.5)
        assertClose(g.yaw(left: l, right: SIMD3(l.x + v2.x, 1, l.z + v2.y)), 3.5 - 2 * .pi, 1e-5, "wrapped")

        g.begin(left: l, right: r, objectYaw: 0)
        XCTAssertEqual(g.scale(left: l, right: SIMD3(0.4, 1, -0.5), locked: true), 1)
        assertClose(g.scale(left: l, right: SIMD3(0.4, 1, -0.5), locked: false), 1.5, 1e-5)
        XCTAssertEqual(g.scale(left: l, right: SIMD3(0.21, 1, -0.5), locked: false), 1, "snaps within 5%")
        XCTAssertEqual(g.scale(left: l, right: SIMD3(3.8, 1, -0.5), locked: false), 4, "clamped")
    }

    func testTimeScrub() {
        var s = TimeScrub()
        let hand = SIMD3<Float>(0, 1, -0.5)
        s.begin(t: 0.2, handPosition: hand, headRight: SIMD3(1, 0.2, 0))
        assertClose(s.t(handPosition: hand + SIMD3(0.1, 0, 0)), 0.4, 1e-5)
        assertClose(s.t(handPosition: hand + SIMD3(0, 0.1, 0.1)), 0.2, 1e-5, "vertical and forward ignored")
        XCTAssertEqual(s.t(handPosition: hand + SIMD3(-0.5, 0, 0)), 0)
        XCTAssertEqual(s.t(handPosition: hand + SIMD3(0.6, 0, 0)), 1)
    }
}
