import XCTest
@testable import SplatCore

final class PlacementHoldTests: XCTestCase {
    private typealias Step = PlacementHold.Step

    func testOnlyTrackedOrUnsupportedTrackingCanAnchorPlacement() {
        XCTAssertTrue(PlacementTracking.tracked.canAnchorPlacement)
        XCTAssertTrue(PlacementTracking.notSupported.canAnchorPlacement)
        XCTAssertFalse(PlacementTracking.limited.canAnchorPlacement)
        XCTAssertFalse(PlacementTracking.noAnchor.canAnchorPlacement)
    }

    func testFirstTrackedFramePlacesThenKeeps() {
        var hold = PlacementHold()
        XCTAssertEqual(hold.step(tracking: .tracked, requested: false),
                       Step(placeReason: .first, hasTrackingChanged: true, isRequestHeld: false))
        XCTAssertEqual(hold.step(tracking: .tracked, requested: false),
                       Step(placeReason: nil, hasTrackingChanged: false, isRequestHeld: false))
        XCTAssertFalse(hold.isWaiting)
    }

    func testFirstPlacementWaitsForTracking() {
        var hold = PlacementHold()
        XCTAssertNil(hold.step(tracking: .noAnchor, requested: false).placeReason)
        XCTAssertNil(hold.step(tracking: .limited, requested: false).placeReason)
        XCTAssertTrue(hold.isWaiting)
        XCTAssertEqual(hold.step(tracking: .tracked, requested: false).placeReason, .first)
    }

    func testRequestWhileTrackedPlacesAtOnce() {
        var hold = PlacementHold()
        _ = hold.step(tracking: .tracked, requested: false)
        XCTAssertEqual(hold.step(tracking: .tracked, requested: true).placeReason, .requested)
    }

    func testRequestWhileLimitedIsHeldUntilRecovery() {
        var hold = PlacementHold()
        _ = hold.step(tracking: .tracked, requested: false)
        XCTAssertEqual(hold.step(tracking: .limited, requested: true),
                       Step(placeReason: nil, hasTrackingChanged: true, isRequestHeld: true))
        // The last valid placement stays while tracking is limited.
        XCTAssertEqual(hold.step(tracking: .limited, requested: false),
                       Step(placeReason: nil, hasTrackingChanged: false, isRequestHeld: false))
        XCTAssertTrue(hold.hasHeldRequest)
        XCTAssertEqual(hold.step(tracking: .tracked, requested: false),
                       Step(placeReason: .heldRequest, hasTrackingChanged: true, isRequestHeld: false))
        XCTAssertFalse(hold.hasHeldRequest)
        XCTAssertNil(hold.step(tracking: .tracked, requested: false).placeReason)
    }

    func testRepeatedPressesWhileHeldAreOneRequest() {
        var hold = PlacementHold()
        _ = hold.step(tracking: .tracked, requested: false)
        XCTAssertTrue(hold.step(tracking: .noAnchor, requested: true).isRequestHeld)
        XCTAssertFalse(hold.step(tracking: .noAnchor, requested: true).isRequestHeld)
        XCTAssertEqual(hold.step(tracking: .tracked, requested: false).placeReason, .heldRequest)
    }

    func testRequestBeforeFirstPlacementRecoversAsFirst() {
        var hold = PlacementHold()
        XCTAssertTrue(hold.step(tracking: .limited, requested: true).isRequestHeld)
        XCTAssertEqual(hold.step(tracking: .tracked, requested: false).placeReason, .first)
        XCTAssertFalse(hold.isWaiting)
    }

    func testWithoutWorldTrackingNothingIsHeld() {
        // Simulator before 2.0 / no world tracking: the fallback pose places as before issue #10.
        var hold = PlacementHold()
        XCTAssertEqual(hold.step(tracking: .notSupported, requested: false).placeReason, .first)
        XCTAssertEqual(hold.step(tracking: .notSupported, requested: true).placeReason, .requested)
    }

    func testLosingTrackingWithoutRequestKeepsPlacementAndReportsChange() {
        var hold = PlacementHold()
        _ = hold.step(tracking: .tracked, requested: false)
        XCTAssertEqual(hold.step(tracking: .limited, requested: false),
                       Step(placeReason: nil, hasTrackingChanged: true, isRequestHeld: false))
        XCTAssertEqual(hold.step(tracking: .tracked, requested: false),
                       Step(placeReason: nil, hasTrackingChanged: true, isRequestHeld: false))
    }

    // MARK: - Restored layout (issues #11, #39)

    func testRestoreDropsAHeldRequest() {
        var hold = PlacementHold()
        _ = hold.step(tracking: .tracked, requested: false)
        XCTAssertTrue(hold.step(tracking: .limited, requested: true).isRequestHeld)
        XCTAssertTrue(hold.acceptRestoredPlacement(), "the held request is reported as dropped")
        XCTAssertFalse(hold.isWaiting)
        XCTAssertNil(hold.step(tracking: .limited, requested: false).placeReason)
        XCTAssertNil(hold.step(tracking: .tracked, requested: false).placeReason, "recovery does not re-place")
    }

    func testRestoreWithoutHeldRequestDropsNothing() {
        var hold = PlacementHold()
        _ = hold.step(tracking: .tracked, requested: false)
        XCTAssertFalse(hold.acceptRestoredPlacement())
        XCTAssertNil(hold.step(tracking: .tracked, requested: false).placeReason)
    }

    func testRestoreBeforeFirstPlacementSkipsTheFirstPlacement() {
        var hold = PlacementHold()
        _ = hold.step(tracking: .noAnchor, requested: false)
        XCTAssertFalse(hold.acceptRestoredPlacement())
        XCTAssertNil(hold.step(tracking: .tracked, requested: false).placeReason, "the restored placement stays")
    }

    func testRequestAfterRestoreStillWorks() {
        var hold = PlacementHold()
        _ = hold.step(tracking: .tracked, requested: false)
        _ = hold.acceptRestoredPlacement()
        XCTAssertEqual(hold.step(tracking: .tracked, requested: true).placeReason, .requested)
        XCTAssertTrue(hold.step(tracking: .limited, requested: true).isRequestHeld)
        XCTAssertEqual(hold.step(tracking: .tracked, requested: false).placeReason, .heldRequest,
                       "a request made after the restore is held and carried out as before")
    }
}
