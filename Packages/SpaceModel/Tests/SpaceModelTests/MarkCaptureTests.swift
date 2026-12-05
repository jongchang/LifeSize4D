import SpaceModel
import XCTest
import simd

final class MarkCaptureTests: XCTestCase {
    func testHeadRayModeIgnoresEventRayAndHandPose() {
        XCTAssertEqual(MarkCapture.pinchAim(usesHeadRay: true, hasSelectionRay: true, hasHandPose: true), .headRay)
        XCTAssertEqual(MarkCapture.pinchAim(usesHeadRay: true, hasSelectionRay: false, hasHandPose: false), .headRay)
    }

    func testPinchModePrefersSelectionRayAndFallsBackToHand() {
        XCTAssertEqual(MarkCapture.pinchAim(usesHeadRay: false, hasSelectionRay: true, hasHandPose: true), .selectionRay)
        XCTAssertEqual(MarkCapture.pinchAim(usesHeadRay: false, hasSelectionRay: false, hasHandPose: true), .hand)
        XCTAssertNil(MarkCapture.pinchAim(usesHeadRay: false, hasSelectionRay: false, hasHandPose: false))
    }

    private let head = SIMD3<Float>(0, 0, 0)
    private let floorY: Float = -1.6

    private func ray(to x: Float, _ z: Float) -> SIMD3<Float> { SIMD3(x, floorY, z) - head }

    func testRejectsWhenNotArmed() {
        var capture = MarkCapture()
        XCTAssertEqual(capture.add(point: .zero), .rejected(.notArmed))
        XCTAssertEqual(capture.add(rayOrigin: head, rayDirection: ray(to: 0, -1), floorY: floorY), .rejected(.notArmed))
    }

    func testTwoRaysMakeAFrame() throws {
        var capture = MarkCapture()
        capture.arm()
        XCTAssertEqual(capture.step, .origin)
        guard case .origin(let origin) = capture.add(rayOrigin: head, rayDirection: ray(to: 0, -1), floorY: floorY) else {
            return XCTFail("origin expected")
        }
        assertClose(origin, SIMD3(0, floorY, -1), 1e-5)
        XCTAssertEqual(capture.step, .direction)
        guard case .frame(let frame) = capture.add(rayOrigin: head, rayDirection: ray(to: 1.5, -1), floorY: floorY) else {
            return XCTFail("frame expected")
        }
        assertClose(frame.baselineM, 1.5, 1e-5)
        assertClose(frame.xAxis, SIMD3(1, 0, 0), 1e-5)
        XCTAssertFalse(capture.isArmed)
    }

    func testRayThatMissesTheFloorKeepsTheStep() {
        var capture = MarkCapture()
        capture.arm()
        let level = SIMD3<Float>(0, 0, -1)            // looking straight ahead: never reaches the floor
        let grazing = SIMD3<Float>(0, -0.05, -1)      // about 2.9°, below the 8° minimum
        XCTAssertEqual(capture.add(rayOrigin: head, rayDirection: level, floorY: floorY), .rejected(.missesFloor))
        XCTAssertEqual(capture.add(rayOrigin: head, rayDirection: grazing, floorY: floorY), .rejected(.missesFloor))
        XCTAssertEqual(capture.add(rayOrigin: head, rayDirection: .zero, floorY: floorY), .rejected(.missesFloor))
        XCTAssertEqual(capture.step, .origin)
    }

    func testTooCloseDirectionMarkKeepsWaiting() {
        var capture = MarkCapture()
        capture.arm()
        _ = capture.add(point: SIMD3(0, 0, 0))
        guard case .rejected(.tooClose(let baseline)) = capture.add(point: SIMD3(0.1, 0, 0.1)) else {
            return XCTFail("too close expected")
        }
        assertClose(baseline, (0.02 as Float).squareRoot(), 1e-6)
        XCTAssertEqual(capture.step, .direction, "the origin stays; the next point tries again")
        guard case .frame = capture.add(point: SIMD3(1, 0, 0)) else { return XCTFail("frame expected") }
    }

    func testArmAgainForgetsAHalfDoneCapture() {
        var capture = MarkCapture()
        capture.arm()
        _ = capture.add(point: SIMD3(5, 0, 5))
        capture.arm()
        XCTAssertEqual(capture.step, .origin)
        XCTAssertNil(capture.origin)
        capture.cancel()
        XCTAssertFalse(capture.isArmed)
    }

    func testFloorHitUsesTheGivenFloorHeight() {
        let hit = MarkCapture.floorHit(rayOrigin: SIMD3(0, 1.6, 0), rayDirection: SIMD3(1, -1.6, -1), floorY: 0)
        assertClose(hit!, SIMD3(1, 0, -1), 1e-5)
        // Straight down from a hand (the fallback when a pinch has no selection ray).
        let below = MarkCapture.floorHit(rayOrigin: SIMD3(0.3, -1.2, -0.8), rayDirection: SIMD3(0, -1, 0), floorY: -1.6)
        assertClose(below!, SIMD3(0.3, -1.6, -0.8), 1e-6)
    }
}
