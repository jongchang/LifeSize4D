import XCTest
import simd
@testable import ScenePath

/// Reference values from the original web code run in node 22 (2026-11-18):
/// bezier-math.js buildNaturalSplinePath + evaluatePathAt, object-animator.js _interpolateCatmullRom(·, 100),
/// _computeYawAngles, _interpolatePath(center = 0, heightOffset = 0), on the points below.
let webPoints: [SIMD3<Float>] = [SIMD3(0, 0, 0), SIMD3(1, 0, 0.5), SIMD3(2, 0, -0.3), SIMD3(3.5, 0, 0.2), SIMD3(4, 0, 1.5)]

final class CurveTests: XCTestCase {
    func testCentripetalPassesThroughPoints() {
        let pts = [floor(0, 0), floor(1, 2), floor(1.3, 2.1), floor(3, 0), floor(4, 1)]
        for closed in [false, true] {
            let c = CatmullRom(points: pts, closed: closed)
            for s in 0..<c.segmentCount {
                assertClose(c.point(segment: s, u: 0), pts[s], 1e-5)
                assertClose(c.point(segment: s, u: 1), pts[(s + 1) % pts.count], 1e-5)
            }
        }
    }

    func testCentripetalDoesNotOvershootShortSegment() {
        // A short segment between far points: uniform Catmull-Rom bulges far off the 10 cm chord.
        let pts = [floor(0, 0), floor(2, 2), floor(2.1, 2), floor(4, 0)]
        func bulge(_ alpha: Float) -> Float {
            let c = CatmullRom(points: pts, alpha: alpha)
            var worst: Float = 0
            for i in 0...100 {
                let p = c.point(segment: 1, u: Float(i) / 100)
                // distance from the chord segment (2,2)-(2.1,2)
                let x = min(max(p.x, 2), 2.1)
                worst = max(worst, simd_distance(p, floor(x, 2)))
            }
            return worst
        }
        let centripetal = bulge(0.5), uniform = bulge(0)
        XCTAssertLessThan(centripetal, 0.03)
        XCTAssertGreaterThan(uniform, 2 * centripetal)
    }

    func testWebAnimatorMatchesWebCode() {
        let p = WebAnimatorPlayback(controlPoints: webPoints)
        XCTAssertEqual(p.samples.count, 100)
        let samples: [(Int, SIMD3<Float>)] = [
            (0, SIMD3(0, 0, 0)), (17, SIMD3(0.6531945307580447, 0, 0.4226229234493697)),
            (50, SIMD3(2.025654463211856, 0, -0.30266505479238875)), (73, SIMD3(3.4464031190385644, 0, 0.154960275131686)),
            (99, SIMD3(4, 0, 1.5)),
        ]
        for (i, v) in samples { assertClose(p.samples[i], v, 2e-6, "sample \(i)") }
        let yaws: [(Int, Float)] = [(0, -0.5003100296010647), (17, -0.42444367840371267), (50, 0.059169178828467395),
                                    (73, -0.6923310690477896), (99, -1.2347831196866805)]
        for (i, y) in yaws { assertClose(p.yawAngles[i], y, 2e-5, "yaw \(i)") }
        let poses: [(Float, Int, SIMD3<Float>, Float)] = [
            (0.123, 1, SIMD3(0.4285754576682033, 0, 0.29413964994295577), -0.5663674893899425),
            (0.5, 1, SIMD3(2.000301968774574, 0, -0.29942481647409724), 0.09314374767018851),
            (0.987, -1, SIMD3(3.986950382304836, 0, 1.4612436968398403), 1.893908999551624),
        ]
        for (t, dir, pos, yaw) in poses {
            let r = p.pose(t: t, direction: dir)
            assertClose(r.position, pos, 2e-6, "pose t \(t)")
            assertClose(r.yaw, yaw, 2e-5, "pose yaw t \(t)")
        }
    }

    /// bezier-math.js evaluatePathAt: uniform in segments, not in distance.
    func webEvaluate(_ c: WebEditorCurve<SIMD3<Float>>, _ t: Float) -> SIMD3<Float> {
        let total = t * Float(c.segmentCount)
        let seg = min(Int(total.rounded(.down)), c.segmentCount - 1)
        return c.point(segment: seg, u: min(total - Float(seg), 1))
    }

    func testWebEditorMatchesWebCode() {
        let c = WebEditorCurve(points: webPoints)
        let ref: [(Float, SIMD3<Float>)] = [
            (0.1, SIMD3(0.418, 0, 0.34340000000000004)), (0.37, SIMD3(1.4211657142857144, 0, 0.12751725714285717)),
            (0.5, SIMD3(2, 0, -0.3)), (0.83, SIMD3(3.770976, 0, 0.5800959999999998)), (1, SIMD3(4, 0, 1.5)),
        ]
        for (t, v) in ref { assertClose(webEvaluate(c, t), v, 2e-6, "t \(t)") }
    }

    /// The web draws one curve (natural cubic) but moves objects along another (uniform Catmull-Rom).
    /// Not an error in this package; the number goes to README.
    func testWebEditorVsAnimatorGap() {
        let editor = ArcLengthTable(curve: WebEditorCurve(points: webPoints), spacing: 0.005)
        let animator = ArcLengthTable(curve: WebAnimatorCurve(points: webPoints), spacing: 0.005)
        var worst: Float = 0
        for p in animator.samples {
            worst = max(worst, editor.samples.map { simd_distance($0, p) }.min()!)
        }
        print(String(format: "web editor curve vs web animator curve: max gap %.1f mm on a 4.5-unit path", worst * 1000))
        XCTAssertGreaterThan(worst, 0.001)
        XCTAssertLessThan(worst, 0.5)
    }

    func testArcLengthCircle() {
        let n = 16
        let pts = (0..<n).map { i -> FloorPoint in
            let a = Float(i) / Float(n) * 2 * .pi
            return floor(cos(a), sin(a))
        }
        let table = ArcLengthTable(curve: CatmullRom(points: pts, closed: true), spacing: 0.01)
        assertClose(table.length, 2 * .pi, 2 * .pi * 0.003)
        for k in 1..<table.samples.count {
            assertClose(simd_distance(table.samples[k - 1], table.samples[k]), 0.01, 2e-4, "spacing at \(k)")
        }
        for s in stride(from: Float(0), to: table.length + 1, by: 0.37) {
            let p = table.position(at: s), t = table.tangent(at: s)
            assertClose(simd_length(p), 1, 0.003, "on the circle")
            XCTAssertLessThan(abs(simd_dot(t, simd_normalize(p))), 0.01, "tangent ⟂ radius at \(s)")
        }
        assertClose(table.position(at: table.length + 0.5), table.position(at: 0.5), 1e-4, "closed wraps")
        // A 16-point Catmull-Rom circle is not exactly round: curvature peaks near the knots (radius ~0.92).
        XCTAssertGreaterThan(table.minimumTurnRadius(), 0.85)
        let fine = (0..<64).map { i -> FloorPoint in
            let a = Float(i) / 64 * 2 * .pi
            return floor(cos(a), sin(a))
        }
        let fineTable = ArcLengthTable(curve: CatmullRom(points: fine, closed: true), spacing: 0.01)
        assertClose(fineTable.minimumTurnRadius(), 1, 0.03, "64 points: close to the true radius")
    }

    func testArcLengthStraightOpen() {
        let table = ArcLengthTable(curve: CatmullRom(points: [floor(0, 0), floor(3, 0)]), spacing: 0.01)
        assertClose(table.length, 3, 1e-4)
        assertClose(table.position(at: 1.234), floor(1.234, 0), 1e-4)
        assertClose(table.position(at: -1), floor(0, 0), 1e-5, "clamped")
        assertClose(table.position(at: 5), floor(3, 0), 1e-5, "clamped")
        assertClose(table.tangent(at: 0), floor(1, 0), 1e-5)
        assertClose(table.tangent(at: 3), floor(1, 0), 1e-5)
        XCTAssertEqual(table.minimumTurnRadius(), .infinity)
    }

    func testTenMeterPathTableSize() {
        let table = ArcLengthTable(curve: CatmullRom(points: [floor(0, 0), floor(10, 0)]), spacing: 0.01)
        XCTAssertEqual(table.samples.count, 1001)
    }
}
