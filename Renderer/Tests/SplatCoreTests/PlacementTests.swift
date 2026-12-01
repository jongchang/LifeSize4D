import XCTest
import simd
@testable import SplatCore

final class PlacementTests: XCTestCase {
    private let accuracy: Float = 1e-5
    /// Viewer at the world origin facing −z (the simulator's head pose).
    private let defaultAnchor = PlacementAnchor(origin: .zero, forward: SIMD3(0, 0, -1))

    private func assertPlacement(_ p: FloorPlacement, x: Float, z: Float, yaw: Float,
                                 file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(p.x, x, accuracy: accuracy, "x", file: file, line: line)
        XCTAssertEqual(p.z, z, accuracy: accuracy, "z", file: file, line: line)
        XCTAssertEqual(p.yaw, yaw, accuracy: accuracy, "yaw", file: file, line: line)
    }

    // MARK: - Anchor

    func testDefaultPoseMatchesPreviousPlacement() {
        // Before issue #2 the object stood 1.5 m ahead facing the viewer: (0, -1.5), yaw 0.
        assertPlacement(PlacementPose().resolved(in: defaultAnchor), x: 0, z: -1.5, yaw: 0)
    }

    func testAnchorFromHeadTransformUsesHorizontalLookDirection() {
        // Head at (1, 1.6, 2) looking along +x and pitched 30° down.
        let pitch: Float = -.pi / 6
        let look = SIMD3<Float>(cos(pitch), sin(pitch), 0)
        var head = matrix_identity_float4x4
        head.columns.2 = SIMD4(-look, 0)
        head.columns.3 = SIMD4(1, 1.6, 2, 1)
        let anchor = PlacementAnchor(headTransform: head)
        XCTAssertEqual(anchor.origin, SIMD3(1, 1.6, 2))
        XCTAssertEqual(anchor.forward.x, 1, accuracy: accuracy)
        XCTAssertEqual(anchor.forward.y, 0)
        XCTAssertEqual(anchor.forward.z, 0, accuracy: accuracy)
    }

    func testHeadLookingStraightDownFallsBackToMinusZ() {
        var head = matrix_identity_float4x4
        head.columns.2 = SIMD4(0, 1, 0, 0)   // looking along −y
        XCTAssertEqual(PlacementAnchor(headTransform: head).forward, PlacementAnchor.fallbackForward)
    }

    // MARK: - Offsets and yaw

    func testOffsetXMovesToViewersRight() {
        let pose = PlacementPose(offsetXM: 0.3)
        assertPlacement(pose.resolved(in: defaultAnchor), x: 0.3, z: -1.5, yaw: 0)
    }

    func testPositiveOffsetZMovesTowardViewer() {
        let pose = PlacementPose(offsetZM: 0.2)
        assertPlacement(pose.resolved(in: defaultAnchor), x: 0, z: -1.3, yaw: 0)
    }

    func testOffsetsFollowTheAnchorDirection() {
        // Viewer at (1, 1.6, 0) facing +x: right is +z, "toward the viewer" is −x.
        let anchor = PlacementAnchor(origin: SIMD3(1, 1.6, 0), forward: SIMD3(1, 0, 0))
        XCTAssertEqual(anchor.right, SIMD3(0, 0, 1))
        let pose = PlacementPose(distanceM: 2, offsetXM: 0.5, offsetZM: 0.25)
        assertPlacement(pose.resolved(in: anchor), x: 1 + 2 - 0.25, z: 0.5, yaw: -.pi / 2)
    }

    func testFacingYawTurnsObjectFrontTowardViewer() {
        let anchor = PlacementAnchor(origin: .zero, forward: SIMD3(1, 0, 0))
        let placement = PlacementPose().resolved(in: anchor)
        // Canonical front is +z; after the placement yaw it must point from the object back to the origin.
        let front = placement.transform(floorY: 0) * SIMD4<Float>(0, 0, 1, 0)
        XCTAssertEqual(front.x, -1, accuracy: accuracy)
        XCTAssertEqual(front.z, 0, accuracy: accuracy)
    }

    func testYawDegreesAddToFacingYaw() {
        let pose = PlacementPose(yawDegrees: 90)
        let placement = pose.resolved(in: defaultAnchor)
        XCTAssertEqual(placement.yaw, .pi / 2, accuracy: accuracy)
        XCTAssertEqual(placement.yawDegreesWrapped, 90, accuracy: 1e-3)
        XCTAssertEqual(FloorPlacement(x: 0, z: 0, yaw: 3 * .pi / 2).yawDegreesWrapped, -90, accuracy: 1e-3)
    }

    func testDistanceIsClampedAwayFromTheViewer() {
        let pose = PlacementPose(distanceM: 0)
        assertPlacement(pose.resolved(in: defaultAnchor), x: 0, z: -PlacementPose.minimumDistanceM, yaw: 0)
    }

    // MARK: - Minimum distance after offsets (issue #22)

    func testMinimumDistanceIsTheDistanceSliderMinimum() {
        XCTAssertEqual(PlacementPose.minimumDistanceM, PlacementPose.distanceRangeM.lowerBound)
        XCTAssertEqual(PlacementPose.minimumDistanceM, 0.5)
    }

    func testIssueReproductionsStayInFront() {
        // Before: (0, 0) under the viewer and (0, +1.0) behind the viewer.
        assertPlacement(PlacementPose(distanceM: 1.5, offsetZM: 1.5).resolved(in: defaultAnchor), x: 0, z: -0.5, yaw: 0)
        assertPlacement(PlacementPose(distanceM: 0.5, offsetZM: 1.5).resolved(in: defaultAnchor), x: 0, z: -0.5, yaw: 0)
    }

    func testDistanceAndZBoundaryCombinations() {
        // Every Distance / Z slider end and the middle, at the origin and on a turned, raised anchor.
        let turned = PlacementAnchor(origin: SIMD3(1, 1.6, -2), forward: SIMD3(1, 0, 1))
        let offsetLimit = PlacementPose.offsetLimitM
        for anchor in [defaultAnchor, turned] {
            for distance in [PlacementPose.distanceRangeM.lowerBound, 1.5, PlacementPose.distanceRangeM.upperBound] {
                for offsetZ in [-offsetLimit, 0, offsetLimit] {
                    for offsetX in [-offsetLimit, 0, offsetLimit] {
                        let pose = PlacementPose(distanceM: distance, offsetXM: offsetX, offsetZM: offsetZ, yawDegrees: 30)
                        let placement = pose.resolved(in: anchor)
                        let fromViewer = SIMD3(placement.x, 0, placement.z) - SIMD3(anchor.origin.x, 0, anchor.origin.z)
                        let ahead = simd_dot(fromViewer, anchor.forward)
                        let side = simd_dot(fromViewer, anchor.right)
                        let expectedAhead = max(distance - offsetZ, PlacementPose.minimumDistanceM)
                        let label = "anchor \(anchor.origin) distance \(distance) z \(offsetZ) x \(offsetX)"
                        XCTAssertGreaterThanOrEqual(ahead, PlacementPose.minimumDistanceM - accuracy, label)
                        XCTAssertEqual(ahead, expectedAhead, accuracy: accuracy, label)
                        XCTAssertEqual(side, offsetX, accuracy: accuracy, label)   // X is never limited
                        XCTAssertEqual(pose.isForwardDistanceClamped, distance - offsetZ < PlacementPose.minimumDistanceM,
                                       label)
                        XCTAssertEqual(placement.yaw, anchor.facingYaw + .pi / 6, accuracy: accuracy, label)
                    }
                }
            }
        }
    }

    func testExactlyTheMinimumIsNotReportedAsClamped() {
        let pose = PlacementPose(distanceM: 1.5, offsetZM: 1.0)
        XCTAssertEqual(pose.forwardDistanceM, 0.5, accuracy: accuracy)
        XCTAssertFalse(pose.isForwardDistanceClamped)
        XCTAssertTrue(PlacementPose(distanceM: 1.5, offsetZM: 1.01).isForwardDistanceClamped)
    }

    func testReplacingInFrontOfMeKeepsTheMinimumInTheNewDirection() {
        // "Place in front of me": the same window values resolved in a new anchor (viewer moved and turned to +x).
        let pose = PlacementPose(distanceM: 1.0, offsetXM: 0.2, offsetZM: 1.5)
        assertPlacement(pose.resolved(in: defaultAnchor), x: 0.2, z: -0.5, yaw: 0)
        let moved = PlacementAnchor(origin: SIMD3(3, 1.6, 4), forward: SIMD3(1, 0, 0))
        assertPlacement(pose.resolved(in: moved), x: 3.5, z: 4.2, yaw: -.pi / 2)
    }

    func testBaseDropsOffsetsAndYawButKeepsDistance() {
        let pose = PlacementPose(distanceM: 2.5, offsetXM: 0.4, offsetZM: -0.3, yawDegrees: 45)
        XCTAssertEqual(pose.base, PlacementPose(distanceM: 2.5))
    }

    // MARK: - Comparison

    func testToggleNeedsBothPlacements() {
        var comparison = PlacementComparison()
        XCTAssertFalse(comparison.canToggle)
        comparison.save(PlacementPose(), as: .original)
        XCTAssertNil(comparison.toggle())
        XCTAssertEqual(comparison.shown, .original)
    }

    func testToggleSwitchesBetweenSavedPlacements() {
        let original = PlacementPose()
        let revision = PlacementPose(offsetXM: 0.6, yawDegrees: 20)
        var comparison = PlacementComparison()
        comparison.save(original, as: .original)
        comparison.save(revision, as: .revision)
        XCTAssertEqual(comparison.shown, .revision)
        XCTAssertEqual(comparison.toggle(), original)
        XCTAssertEqual(comparison.shown, .original)
        XCTAssertEqual(comparison.toggle(), revision)
        XCTAssertEqual(comparison.shown, .revision)
    }

    func testEditingMakesAnUnsavedEditAndToggleReturnsToOriginal() {
        let original = PlacementPose()
        var comparison = PlacementComparison()
        comparison.save(original, as: .original)
        comparison.save(PlacementPose(offsetXM: 0.6), as: .revision)
        comparison.noteEdited(PlacementPose(offsetXM: 0.6))   // same values: still the revision
        XCTAssertEqual(comparison.shown, .revision)
        comparison.noteEdited(PlacementPose(offsetXM: 0.7))
        XCTAssertNil(comparison.shown)
        XCTAssertEqual(comparison.toggle(), original)
        XCTAssertEqual(comparison.shown, .original)
    }

    func testSavingAgainOverwrites() {
        var comparison = PlacementComparison()
        comparison.save(PlacementPose(), as: .original)
        comparison.save(PlacementPose(offsetZM: -0.5), as: .original)
        XCTAssertEqual(comparison.original, PlacementPose(offsetZM: -0.5))
        XCTAssertNil(comparison.revision)
    }

    // MARK: - Ghost of the original (issue #9)

    func testGhostNeedsASavedOriginal() {
        var comparison = PlacementComparison()
        XCTAssertNil(comparison.ghostPose(current: PlacementPose(offsetXM: 0.6)))
        comparison.save(PlacementPose(offsetXM: 0.6), as: .revision)
        XCTAssertNil(comparison.ghostPose(current: PlacementPose()), "a revision alone has no ghost")
    }

    func testGhostStaysAtTheOriginalWhileAnotherPoseIsShown() {
        let original = PlacementPose()
        let revision = PlacementPose(offsetXM: 0.6)
        var comparison = PlacementComparison()
        comparison.save(original, as: .original)
        comparison.save(revision, as: .revision)
        XCTAssertEqual(comparison.ghostPose(current: revision), original)
        XCTAssertEqual(comparison.ghostPose(current: PlacementPose(offsetXM: 0.7)), original, "unsaved edit")
    }

    func testGhostHidesWhileTheOriginalIsShown() {
        let original = PlacementPose(offsetZM: -0.3)
        var comparison = PlacementComparison()
        comparison.save(original, as: .original)
        comparison.save(PlacementPose(), as: .revision)
        _ = comparison.toggle()                          // back to the original
        XCTAssertEqual(comparison.shown, .original)
        XCTAssertNil(comparison.ghostPose(current: original))
    }
}
