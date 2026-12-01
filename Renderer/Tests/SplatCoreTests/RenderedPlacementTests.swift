import XCTest
@testable import SplatCore

final class RenderedPlacementTests: XCTestCase {
    func testLimitedAndMissingTrackingHoldObjectGhostAndFloorUntilRecovery() {
        var rendered = RenderedPlacement()
        let anchor = PlacementAnchor(origin: SIMD3(1, 1.6, 2), forward: PlacementAnchor.fallbackForward)
        let original = PlacementPose(distanceM: 2, offsetXM: 0.25, yawDegrees: 10)
        let revision = PlacementPose(distanceM: 3, offsetXM: -0.5, offsetZM: 0.25, yawDegrees: 40)

        XCTAssertFalse(rendered.update(tracking: .tracked, anchor: anchor, pose: original, ghostPose: revision,
                                       floorY: -0.2))
        XCTAssertFalse(rendered.update(tracking: .limited, anchor: anchor, pose: revision, ghostPose: nil,
                                       floorY: 0.3))
        XCTAssertEqual(rendered.object, original.resolved(in: anchor))
        XCTAssertEqual(rendered.ghost, revision.resolved(in: anchor))
        XCTAssertEqual(rendered.floorY, -0.2)

        XCTAssertFalse(rendered.update(tracking: .noAnchor, anchor: anchor, pose: revision, ghostPose: original,
                                       floorY: 0.5))
        XCTAssertEqual(rendered.object, original.resolved(in: anchor))
        XCTAssertEqual(rendered.ghost, revision.resolved(in: anchor))
        XCTAssertEqual(rendered.floorY, -0.2)

        XCTAssertTrue(rendered.update(tracking: .tracked, anchor: anchor, pose: revision, ghostPose: original,
                                      floorY: 0.5))
        XCTAssertEqual(rendered.object, revision.resolved(in: anchor))
        XCTAssertEqual(rendered.ghost, original.resolved(in: anchor))
        XCTAssertEqual(rendered.floorY, 0.5)
        XCTAssertFalse(rendered.update(tracking: .tracked, anchor: anchor, pose: revision, ghostPose: nil,
                                       floorY: 0.5))
        XCTAssertNil(rendered.ghost)
    }

    func testMissingFirstAnchorKeepsFallbackUntilTrackingSucceeds() {
        var rendered = RenderedPlacement()
        let pose = PlacementPose(distanceM: 3, offsetXM: 1)

        XCTAssertFalse(rendered.update(tracking: .noAnchor, anchor: nil, pose: pose, ghostPose: pose, floorY: 1))
        XCTAssertEqual(rendered.object, FloorPlacement(x: 0, z: -PlacementPose.defaultDistanceM, yaw: 0))
        XCTAssertNil(rendered.ghost)
        XCTAssertEqual(rendered.floorY, 0)

        let anchor = PlacementAnchor(origin: SIMD3(2, 1.6, 0), forward: SIMD3(1, 0, 0))
        XCTAssertTrue(rendered.update(tracking: .tracked, anchor: anchor, pose: pose, ghostPose: nil, floorY: 1))
        XCTAssertEqual(rendered.object, pose.resolved(in: anchor))
        XCTAssertEqual(rendered.floorY, 1)
    }

    func testUnsupportedTrackingStillAppliesPlacementAndFloorChanges() {
        var rendered = RenderedPlacement()
        let anchor = PlacementAnchor(origin: SIMD3(0, 1.6, 0), forward: PlacementAnchor.fallbackForward)
        let initial = PlacementPose()
        let revision = PlacementPose(distanceM: 2, yawDegrees: 45)

        XCTAssertFalse(rendered.update(tracking: .notSupported, anchor: anchor, pose: initial, ghostPose: nil,
                                       floorY: 0))
        XCTAssertEqual(rendered.object, initial.resolved(in: anchor))
        XCTAssertFalse(rendered.update(tracking: .notSupported, anchor: anchor, pose: revision, ghostPose: initial,
                                       floorY: -0.2))
        XCTAssertEqual(rendered.object, revision.resolved(in: anchor))
        XCTAssertEqual(rendered.ghost, initial.resolved(in: anchor))
        XCTAssertEqual(rendered.floorY, -0.2)
    }
}
