import XCTest
import simd
@testable import SplatCore

/// The phone is 1 m above the floor and looks along -z, as in the run where the object ended up behind walls (2026-12-09).
final class PhonePlacementTests: XCTestCase {
    private func place(forward: SIMD3<Float>, surface: SIMD3<Float>?) -> SIMD3<Float> {
        PhonePlacement.floorPoint(eye: .zero, forward: forward, floorY: -1, surface: surface)
    }

    func testLookingAtTheFloorUsesThatPoint() {
        XCTAssertEqual(place(forward: SIMD3(0, -0.8, -1), surface: SIMD3(0, -0.96, -0.5)), SIMD3(0, -1, -0.5))
    }

    /// The old rule followed the ray through the wall to the floor 5 m away.
    func testLookingAtAWallStaysInFrontOfIt() {
        XCTAssertEqual(place(forward: SIMD3(0, -0.2, -1), surface: SIMD3(0, -0.2, -0.9)).z, -0.5, accuracy: 1e-5)
    }

    func testBagOrTableIsNotTheFloor() {
        XCTAssertEqual(place(forward: SIMD3(0, -0.6, -1), surface: SIMD3(0, -0.7, -1.2)).y, -1)
    }

    func testLevelOrUpwardViewWithoutASurfaceStillPlaces() {
        for forward in [SIMD3<Float>(0, 0, -1), SIMD3(0, 0.3, -1)] {
            XCTAssertEqual(place(forward: forward, surface: nil), SIMD3(0, -1, -PhonePlacement.distanceM))
        }
    }

    private func stand(floorY: Float?, levelSurface: SIMD3<Float>?) -> SIMD3<Float>? {
        PhonePlacement.standingPoint(eye: .zero, forward: SIMD3(0, -0.3, -1), floorY: floorY, levelSurface: levelSurface,
                                     surface: nil)
    }

    func testFloorComesBeforeATable() {
        XCTAssertEqual(stand(floorY: -1, levelSurface: SIMD3(0, -0.4, -1.2))?.y, -1)
    }

    /// Away from home only a table top was found (2026-12-10). The view meets it 1.2 m away; the old rule stood at the table's
    /// height but 0.6 m away, in the air if the table ends in between (Codex review).
    func testWithoutAFloorTheObjectStandsWhereTheViewMeetsTheTable() {
        XCTAssertEqual(stand(floorY: nil, levelSurface: SIMD3(0.1, -0.4, -1.2)), SIMD3(0.1, -0.4, -1.2))
    }

    func testWithoutAFloorASurfaceAboveTheCameraIsNotUsed() {
        XCTAssertNil(stand(floorY: nil, levelSurface: SIMD3(0, 0.8, -1)))
        XCTAssertNil(stand(floorY: nil, levelSurface: nil))
    }

    func testDistanceIsLimited() {
        XCTAssertEqual(place(forward: SIMD3(0, 0, -1), surface: SIMD3(0, 0, -0.3)).z, -PhonePlacement.minimumDistanceM)
        XCTAssertEqual(place(forward: SIMD3(0, 0, -1), surface: SIMD3(0, 0, -9)).z, -PhonePlacement.distanceM)
    }
}
