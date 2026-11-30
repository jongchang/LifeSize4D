import XCTest
import simd
@testable import ScenePath

final class FloorPathTests: XCTestCase {
    func testRDPStraightNoisyLine() {
        let pts = (0...300).map { i -> FloorPoint in floor(Float(i) * 0.01, 0.01 * sin(Float(i) * 0.7)) }
        XCTAssertEqual(simplifyRDP(pts, tolerance: 0.03).count, 2)
    }

    func testRDPKeepsCorner() {
        var pts = (0...200).map { floor(Float($0) * 0.01, 0) }
        pts += (1...200).map { floor(2, Float($0) * 0.01) }
        let s = simplifyRDP(pts, tolerance: 0.03)
        XCTAssertEqual(s.count, 3)
        assertClose(s[1], floor(2, 0), 1e-6)
    }

    func testStrokeCollectorSpacing() {
        var c = StrokeCollector()
        for i in 0...300 { c.add(floor(Float(i) * 0.01, 0)) }
        c.finish()
        for k in 1..<(c.points.count - 1) {
            XCTAssertGreaterThanOrEqual(simd_distance(c.points[k - 1], c.points[k]), 0.05 - 1e-5)
        }
        XCTAssertGreaterThan(c.points.count, 50)
        XCTAssertLessThan(c.points.count, 62)
        XCTAssertGreaterThan(c.points.last!.x, 2.98, "pen-up keeps the end")
    }

    func circleStroke(radius: Float, gap: Float) -> [FloorPoint] {
        var c = StrokeCollector()
        let end = 2 * Float.pi - gap / radius
        for i in 0...2000 {
            let a = end * Float(i) / 2000
            c.add(floor(radius * cos(a), radius * sin(a)))
        }
        c.finish()
        return c.points
    }

    func testBuilderClosesLoop() {
        let r = FloorPathBuilder().build(stroke: circleStroke(radius: 1, gap: 0.15))
        XCTAssertNotNil(r)
        XCTAssertTrue(r!.path.isClosed)
        assertClose(r!.path.length, 2 * .pi, 2 * .pi * 0.04)
    }

    func testBuilderOpenAndTiny() {
        var pts = (0...100).map { floor(Float($0) * 0.02, 0) }
        pts += (1...100).map { floor(2, Float($0) * 0.02) }
        let r = FloorPathBuilder().build(stroke: pts)
        XCTAssertFalse(r!.path.isClosed)
        assertClose(r!.path.position(at: 0), floor(0, 0), 1e-5)
        assertClose(r!.path.position(at: r!.path.length), floor(2, 2), 1e-5)
        XCTAssertNil(FloorPathBuilder().build(stroke: [floor(0, 0), floor(0.1, 0)]))
    }

    func testSmoothingWidensTightTurns() {
        let zigzag = (0...12).map { i in floor(Float(i) * 0.3, i % 2 == 0 ? 0 : 0.25) }
        var b = FloorPathBuilder()
        let raw = b.build(stroke: zigzag)!
        b.minimumTurnRadius = 0.3
        let smoothed = b.build(stroke: zigzag)!
        XCTAssertGreaterThan(smoothed.smoothingPasses, 0)
        XCTAssertGreaterThan(smoothed.turnRadius, raw.turnRadius)
        print(String(format: "zigzag: tightest turn %.3f m raw -> %.3f m after %d passes", raw.turnRadius,
                     smoothed.turnRadius, smoothed.smoothingPasses))
    }

    func testDots() {
        let p = FloorPath(controlPoints: [floor(0, 0), floor(10, 0)], closed: false)
        XCTAssertEqual(p.dots(step: 0.1).count, 101)
    }

    func testWebInterpolationKeepsEnds() {
        let pts = webPoints.map { FloorPoint($0.x, $0.z) }
        let p = FloorPath(controlPoints: pts, closed: true, interpolation: .webCatmullRom)
        XCTAssertFalse(p.isClosed, "the web has no closed paths")
        assertClose(p.position(at: 0), pts[0], 1e-5)
        assertClose(p.position(at: p.length), pts[4], 1e-5)
    }
}
