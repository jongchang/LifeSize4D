import SplatCore
import XCTest

final class PlacementRestoreTests: XCTestCase {
    private let original = PlacementPose(distanceM: 1.5)
    private let revision = PlacementPose(distanceM: 1.5, offsetXM: 0.6, yawDegrees: 30)
    private let edit = PlacementPose(distanceM: 2.0, offsetXM: -0.2)

    func testRevisionShown() {
        let c = PlacementComparison.restored(original: original, revision: revision, shown: .revision, current: revision)
        XCTAssertEqual(c.original, original)
        XCTAssertEqual(c.revision, revision)
        XCTAssertEqual(c.shown, .revision)
        XCTAssertTrue(c.canToggle)
    }

    func testOriginalShown() {
        var c = PlacementComparison.restored(original: original, revision: revision, shown: .original, current: original)
        XCTAssertEqual(c.shown, .original)
        XCTAssertEqual(c.toggle(), revision, "the switch goes to the revision next, as before saving")
    }

    func testUnsavedEdit() {
        let c = PlacementComparison.restored(original: original, revision: revision, shown: nil, current: edit)
        XCTAssertNil(c.shown)
        XCTAssertEqual(c.revision, revision)
    }

    func testOnlyOriginal() {
        let c = PlacementComparison.restored(original: original, revision: nil, shown: .original, current: original)
        XCTAssertEqual(c.shown, .original)
        XCTAssertFalse(c.canToggle)
    }

    func testNothingSaved() {
        let c = PlacementComparison.restored(original: nil, revision: nil, shown: nil, current: edit)
        XCTAssertEqual(c, PlacementComparison())
    }

    func testShownButValuesDifferBecomesAnEdit() {
        let c = PlacementComparison.restored(original: original, revision: revision, shown: .revision, current: edit)
        XCTAssertNil(c.shown)
    }
}
