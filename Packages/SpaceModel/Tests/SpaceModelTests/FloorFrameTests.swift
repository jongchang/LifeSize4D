import SpaceModel
import XCTest
import simd

final class FloorFrameTests: XCTestCase {
    func testAxesAlongRoomX() throws {
        let frame = try XCTUnwrap(FloorFrame(origin: SIMD3(1, 0, 2), directionPoint: SIMD3(3, 0, 2)))
        assertClose(frame.xAxis, SIMD3(1, 0, 0), 1e-6)
        assertClose(frame.zAxis, SIMD3(0, 0, 1), 1e-6)
        assertClose(frame.baselineM, 2, 1e-6)
        assertClose(frame.yaw, 0, 1e-6)
    }

    func testRightHanded() throws {
        let frame = try XCTUnwrap(FloorFrame(origin: SIMD3(0.3, -1.6, -1), directionPoint: SIMD3(-0.7, -1.6, -2.4)))
        // x × y = z, all unit length and orthogonal.
        assertClose(simd_cross(frame.xAxis, SIMD3(0, 1, 0)), frame.zAxis, 1e-6)
        assertClose(simd_length(frame.zAxis), 1, 1e-6)
        assertClose(simd_dot(frame.xAxis, frame.zAxis), 0, 1e-6)
    }

    func testYawMatchesRotationConvention() throws {
        // xAxis toward room -z: a rotation of +90° about +y takes room +x to -z (SplatMath.rotationY).
        let frame = try XCTUnwrap(FloorFrame(origin: .zero, directionPoint: SIMD3(0, 0, -1)))
        assertClose(frame.yaw, .pi / 2, 1e-6)
        // A pose facing the frame's +z faces room +x after a +90° turn.
        let room = frame.roomPose(fromLocal: FloorPose(x: 0, z: 0, yaw: 0))
        assertClose(room.forward, SIMD3(1, 0, 0), 1e-6)
    }

    func testHeightIsIgnoredForTheAxis() throws {
        let frame = try XCTUnwrap(FloorFrame(origin: SIMD3(0, 0, 0), directionPoint: SIMD3(1, 0.05, 0)))
        assertClose(frame.xAxis, SIMD3(1, 0, 0), 1e-6)
        assertClose(frame.baselineM, 1, 1e-6)
        assertClose(frame.roomPoint(fromLocal: SIMD2(0.5, 0)).y, 0, 1e-6, "points land on the origin's floor height")
    }

    func testRejectsCloseMarks() {
        XCTAssertNil(FloorFrame(origin: .zero, directionPoint: SIMD3(0.29, 0, 0)))
        XCTAssertNil(FloorFrame(origin: .zero, directionPoint: SIMD3(0, 1, 0)), "vertical only")
        XCTAssertNotNil(FloorFrame(origin: .zero, directionPoint: SIMD3(0.3, 0, 0)))
        assertClose(FloorFrame.baselineM(from: .zero, to: SIMD3(0.1, 2, 0.2)), (0.05 as Float).squareRoot(), 1e-6)
    }

    func testRoundTripPointsAndPoses() throws {
        var random = SeededRandom(seed: 11)
        for _ in 0..<50 {
            let origin = SIMD3(random.next(in: -3...3), random.next(in: -2...0), random.next(in: -3...3))
            let angle = random.next(in: -.pi ... .pi)
            let direction = origin + SIMD3(cos(angle), 0, sin(angle)) * random.next(in: 0.5...4)
            let frame = try XCTUnwrap(FloorFrame(origin: origin, directionPoint: direction))
            let pose = FloorPose(x: random.next(in: -5...5), z: random.next(in: -5...5), yaw: random.next(in: -3...3))
            assertClose(frame.roomPose(fromLocal: frame.localPose(fromRoom: pose)), pose, 1e-5)
            let local = SIMD2(random.next(in: -5...5), random.next(in: -5...5))
            assertClose(frame.localPoint(fromRoom: frame.roomPoint(fromLocal: local)), local, 1e-5)
        }
    }

    func testOriginMarkIsLocalZeroAndDirectionMarkIsOnX() throws {
        let frame = try XCTUnwrap(FloorFrame(origin: SIMD3(0.4, -1.6, -1.2), directionPoint: SIMD3(1.6, -1.6, -2.1)))
        assertClose(frame.localPoint(fromRoom: frame.origin), SIMD2(0, 0), 1e-6)
        assertClose(frame.localPoint(fromRoom: frame.directionPoint), SIMD2(frame.baselineM, 0), 1e-5)
    }

    /// The core claim of issue #11: the same physical marks seen in another session (the room moved rigidly)
    /// give frame coordinates that put a stored pose on the same physical spot.
    func testSamePhysicalMarksRestoreTheSameSpot() throws {
        let marksA = (SIMD3<Float>(0.2, 0, -1.0), SIMD3<Float>(1.7, 0, -1.3))
        let frameA = try XCTUnwrap(FloorFrame(origin: marksA.0, directionPoint: marksA.1))
        let object = FloorPose(x: 0.8, z: -2.1, yaw: 0.6)
        let local = frameA.localPose(fromRoom: object)

        for motion in [RoomMotion(yaw: 0.35, translation: SIMD3(0.3, 0, -0.2)),
                       RoomMotion(yaw: -2.5, translation: SIMD3(-4, -1.6, 7)),
                       RoomMotion(yaw: .pi, translation: .zero)] {
            let frameB = try XCTUnwrap(FloorFrame(origin: motion.apply(marksA.0), directionPoint: motion.apply(marksA.1)))
            assertClose(frameB.roomPose(fromLocal: local), motion.apply(object), 1e-5)
        }
    }

    func testFloorPoseYawFacing() {
        assertClose(FloorPose.yaw(facing: SIMD3(0, 0, 1)), 0, 1e-6)
        assertClose(FloorPose.yaw(facing: SIMD3(1, 0, 0)), .pi / 2, 1e-6)
        let pose = FloorPose(x: 0, z: 0, yaw: FloorPose.yaw(facing: SIMD3(-0.6, 0.3, -0.8)))
        assertClose(pose.forward, SIMD3(-0.6, 0, -0.8), 1e-6)
    }
}
