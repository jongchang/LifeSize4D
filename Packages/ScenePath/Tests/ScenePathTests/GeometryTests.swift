import XCTest
import simd
@testable import ScenePath

final class GeometryTests: XCTestCase {
    func testFloorHit45Degrees() {
        let ray = Ray(origin: SIMD3(0, 1.6, 0), direction: SIMD3(0, -1, -1))
        let hit = intersectFloor(ray, floorY: 0)
        XCTAssertNotNil(hit)
        assertClose(hit!, SIMD3(0, 0, -1.6), 1e-5)
    }

    func testFloorHitUsesFloorHeight() {
        let hit = intersectFloor(Ray(origin: .zero, direction: SIMD3(0, -1, 0)), floorY: -1.6)
        assertClose(hit!, SIMD3(0, -1.6, 0), 1e-6)
    }

    func testFloorRejectsGrazingAndUpward() {
        let a5: Float = 5 * .pi / 180, a10: Float = 10 * .pi / 180
        XCTAssertNil(intersectFloor(Ray(origin: SIMD3(0, 1.6, 0), direction: SIMD3(0, -sin(a5), -cos(a5))), floorY: 0))
        let hit = intersectFloor(Ray(origin: SIMD3(0, 1.6, 0), direction: SIMD3(0, -sin(a10), -cos(a10))), floorY: 0)
        assertClose(hit!.z, -1.6 / tan(a10), 1e-3)
        XCTAssertNil(intersectFloor(Ray(origin: SIMD3(0, 1.6, 0), direction: SIMD3(0, 0.1, -1)), floorY: 0))
        XCTAssertNil(intersectFloor(Ray(origin: SIMD3(0, 1.6, 0), direction: SIMD3(0, -sin(a10), -cos(a10))), floorY: 0,
                                    maxDistance: 5), "beyond max distance")
    }

    let proxy = PickProxy(base: SIMD3(0, 0, -3), radius: 0.2, height: 1.0)

    func testCylinderSideHitCentered() {
        let hit = proxy.intersect(Ray(origin: SIMD3(0, 0.5, 0), direction: SIMD3(0, 0, -1)))
        assertClose(hit!.t, 2.8, 1e-5)
        assertClose(hit!.centeredness, 0, 1e-6)
    }

    func testCylinderSideHitOffCenter() {
        let hit = proxy.intersect(Ray(origin: SIMD3(0.15, 0.5, 0), direction: SIMD3(0, 0, -1)))
        assertClose(hit!.t, 3 - (0.04 - 0.0225).squareRoot(), 1e-5)
        assertClose(hit!.centeredness, 0.75, 1e-5)
    }

    func testCylinderMissAndOverTop() {
        XCTAssertNil(proxy.intersect(Ray(origin: SIMD3(0.25, 0.5, 0), direction: SIMD3(0, 0, -1))))
        XCTAssertNil(proxy.intersect(Ray(origin: SIMD3(0, 1.2, 0), direction: SIMD3(0, 0, -1))))
    }

    func testCylinderTopCapAndInside() {
        let top = proxy.intersect(Ray(origin: SIMD3(0.05, 2, -3), direction: SIMD3(0, -1, 0)))
        assertClose(top!.t, 1.0, 1e-5)
        let inside = proxy.intersect(Ray(origin: SIMD3(0, 0.5, -3), direction: SIMD3(1, 0, 0)))
        XCTAssertEqual(inside?.t, 0)
    }

    func testProxyRadius() {
        // penguin_walk: footprint RMS in file units × 0.6697 m/unit; small objects get the 0.15 m minimum.
        assertClose(PickProxy.radius(footprintRMS: 0.2, scale: 0.6697), 0.26788, 1e-5)
        assertClose(PickProxy.radius(footprintRMS: 0.05, scale: 0.6697), 0.15, 1e-6)
        assertClose(PickProxy.radius(footprintRMS: 0.05, scale: 0.6697, margin: 0.1), 0.25, 1e-6)
    }

    func testPickPrefersAimedObjectBehind() {
        let front = PickProxy(base: SIMD3(0, 0, -2), radius: 0.2, height: 1)
        let back = PickProxy(base: SIMD3(0.3, 0, -4), radius: 0.2, height: 1)
        // Aimed at the back object's axis: passes the front one 0.15 m off its axis (centeredness 0.75).
        let atBack = Ray(origin: SIMD3(0, 0.5, 0), direction: SIMD3(0.3, 0, -4))
        XCTAssertEqual(pick(atBack, among: [front, back]), 1)
        let straight = Ray(origin: SIMD3(0, 0.5, 0), direction: SIMD3(0, 0, -1))
        XCTAssertEqual(pick(straight, among: [front, back]), 0)
        // Two objects on one line, both centered: the nearer one.
        let behind = PickProxy(base: SIMD3(0, 0, -4), radius: 0.2, height: 1)
        XCTAssertEqual(pick(straight, among: [behind, front]), 1)
        XCTAssertNil(pick(Ray(origin: SIMD3(0, 0.5, 0), direction: SIMD3(1, 0, 0)), among: [front, back]))
    }
}
