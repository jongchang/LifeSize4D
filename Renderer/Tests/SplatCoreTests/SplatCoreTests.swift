import XCTest
import simd
@testable import SplatCore

/// Builds a synthetic .splatv in memory (docs/SPLATV_SPEC.md section 1).
struct TestSplat {
    var p: SIMD3<Float>
    var velocity: SIMD3<Float> = .zero      // m0, m1, m2
    var alpha: UInt8 = 255
    var trbfCenter: Float = 0
    var trbfScale: Float = 0.5
}

func half(_ v: Float) -> UInt32 { UInt32(Float16(v).bitPattern) }
func pack(_ a: Float, _ b: Float) -> UInt32 { half(a) | (half(b) << 16) }

func makeSplatv(_ splats: [TestSplat], padding: Int = 0) -> Data {
    var words: [UInt32] = []
    for s in splats {
        var w = [UInt32](repeating: 0, count: 16)
        w[0] = s.p.x.bitPattern; w[1] = s.p.y.bitPattern; w[2] = s.p.z.bitPattern
        w[3] = pack(1, 0); w[4] = pack(0, 0)                    // identity quaternion (w, x, y, z)
        w[5] = pack(0.01, 0.01); w[6] = pack(0.01, 0)
        w[7] = 0x00ffffff | (UInt32(s.alpha) << 24)
        w[8] = pack(s.velocity.x, s.velocity.y); w[9] = pack(s.velocity.z, 0)
        w[15] = pack(s.trbfCenter, s.trbfScale)
        words += w
    }
    words += [UInt32](repeating: 0, count: 16 * padding)
    let json = "[{\"type\":\"splat\",\"size\":\(words.count * 4),\"texwidth\":4096,\"texheight\":1,\"cameras\":[]}]"
    var data = Data()
    var magic: UInt32 = 0x674b
    var jsonLen = UInt32(json.utf8.count)
    data.append(Data(bytes: &magic, count: 4))
    data.append(Data(bytes: &jsonLen, count: 4))
    data.append(json.data(using: .utf8)!)
    words.withUnsafeBytes { data.append(contentsOf: $0) }
    return data
}

final class SplatCoreTests: XCTestCase {
    func testParserDropsPaddingAndDecodesMotion() throws {
        let data = makeSplatv([TestSplat(p: SIMD3(1, 2, 3), velocity: SIMD3(0.5, 0, 0), trbfCenter: 0.25),
                               TestSplat(p: SIMD3(-1, 0, 0), alpha: 0)], padding: 3)
        let asset = try SplatvAsset(data: data, name: "test")
        XCTAssertEqual(asset.sourceCount, 5)
        XCTAssertEqual(asset.count, 1)                 // alpha 0 and padding removed
        XCTAssertEqual(asset.raw.count, 16)
        let p = asset.position(0, t: 0.75)             // dt = 0.5 -> x = 1 + 0.5 * 0.5
        XCTAssertEqual(p.x, 1.25, accuracy: 1e-4)
        XCTAssertEqual(p.y, 2, accuracy: 1e-6)
        XCTAssertEqual(p.z, 3, accuracy: 1e-6)
    }

    func testBadMagicThrows() {
        var data = makeSplatv([TestSplat(p: .zero)])
        data[0] = 0
        XCTAssertThrowsError(try SplatvAsset(data: data, name: "bad"))
    }

    func testSorterIsBackToFrontAndAppliesTemporalCut() throws {
        // Distances from the eye at the origin: 1, 5, 3, 2 and one splat (trbf_scale 0.4) that is cut at t = 0.9.
        // (With trbf_center 0 and trbf_scale 0.5 a splat is cut at t = 1: (1 / 0.5)^2 = 4 > 3.912.)
        let splats = [TestSplat(p: SIMD3(0, 0, -1)), TestSplat(p: SIMD3(0, 0, -5)), TestSplat(p: SIMD3(3, 0, 0)),
                      TestSplat(p: SIMD3(0, 2, 0)), TestSplat(p: SIMD3(0, 0, -4), trbfCenter: 0, trbfScale: 0.4)]
        let asset = try SplatvAsset(data: makeSplatv(splats), name: "sort")
        let sorter = SplatSorter(capacity: asset.count)
        var out = [UInt32](repeating: 99, count: asset.count)
        let n = out.withUnsafeMutableBufferPointer {
            sorter.sort(inputs: [.init(asset: asset, baseIndex: 0, eyeObject: .zero, worldScale: 1, t: 0.9)], output: $0.baseAddress!)
        }
        XCTAssertEqual(n, 4)                           // (0.9 / 0.4)^2 = 5.06 > 3.912 -> cut
        XCTAssertEqual(Array(out[0..<n]), [1, 2, 3, 0])
        // At t = 0 the fifth splat is visible and sits between distance 5 and 3.
        let n0 = out.withUnsafeMutableBufferPointer {
            sorter.sort(inputs: [.init(asset: asset, baseIndex: 0, eyeObject: .zero, worldScale: 1, t: 0)], output: $0.baseAddress!)
        }
        XCTAssertEqual(n0, 5)
        XCTAssertEqual(out, [1, 4, 2, 3, 0])
    }

    func testSorterMergesObjectsByWorldDistance() throws {
        let a = try SplatvAsset(data: makeSplatv([TestSplat(p: SIMD3(0, 0, -1)), TestSplat(p: SIMD3(0, 0, -3))]), name: "a")
        let b = try SplatvAsset(data: makeSplatv([TestSplat(p: SIMD3(0, 0, -1))]), name: "b")   // scale 2 -> 2 m away
        let sorter = SplatSorter(capacity: 3)
        var out = [UInt32](repeating: 99, count: 3)
        let n = out.withUnsafeMutableBufferPointer {
            sorter.sort(inputs: [.init(asset: a, baseIndex: 0, eyeObject: .zero, worldScale: 1, t: 0),
                                 .init(asset: b, baseIndex: 2, eyeObject: .zero, worldScale: 2, t: 0)], output: $0.baseAddress!)
        }
        XCTAssertEqual(n, 3)
        XCTAssertEqual(out, [1, 2, 0])                 // 3 m, 2 m (object b), 1 m
        XCTAssertEqual(sorter.centroids.count, 2)
        XCTAssertEqual(sorter.centroids[0].z, -2, accuracy: 1e-5)
    }

    func testAxisConventionIsAProperRotation() {
        for axis in [AxisConvention.splatvDefault,
                     AxisConvention(up: SIMD3(0, -1, 0), forward: SIMD3(1, 0, 0)),      // cat_rotate
                     AxisConvention(up: SIMD3(0, 1, 0), forward: SIMD3(-0.55, 0, -0.83))] {   // flamingo
            let a = axis.fileToCanonical
            XCTAssertEqual(simd_determinant(a), 1, accuracy: 1e-5)
            let up = a * simd_normalize(axis.up)
            let forward = a * simd_normalize(axis.forward)
            XCTAssertEqual(simd_distance(up, SIMD3(0, 1, 0)), 0, accuracy: 1e-5)
            XCTAssertEqual(simd_distance(forward, SIMD3(0, 0, 1)), 0, accuracy: 1e-5)
        }
        XCTAssertEqual(AxisConvention.parseAxis("-y"), SIMD3(0, -1, 0))
        XCTAssertNil(AxisConvention.parseAxis("up"))
    }

    func testGroundingPutsLowestPointOnTheFloorAtRealHeight() throws {
        // A 2-unit tall column of splats along file +y from y = -0.5 to 1.5, plus one faint floater far below.
        var splats = (0...200).map { TestSplat(p: SIMD3(0.3, -0.5 + Float($0) * 0.01, -0.2)) }
        splats.append(TestSplat(p: SIMD3(0, -3, 0), alpha: 10))
        let asset = try SplatvAsset(data: makeSplatv(splats), name: "column")
        let g = GroundingInfo.compute(asset: asset, axis: .splatvDefault, steps: 5)
        XCTAssertEqual(g.fileHeight, 2.0, accuracy: 0.03)
        XCTAssertEqual(g.lowestUp, -0.5, accuracy: 0.02)
        XCTAssertEqual(g.rawLowestUp, -3, accuracy: 1e-4)          // the floater is ignored for grounding
        let m = g.groundedTransform(realHeightM: 1.0)
        let bottom = m * SIMD4<Float>(0.3, -0.5, -0.2, 1)
        let top = m * SIMD4<Float>(0.3, 1.5, -0.2, 1)
        XCTAssertEqual(bottom.y, 0, accuracy: 0.01)
        XCTAssertEqual(top.y, 1.0, accuracy: 0.02)
        XCTAssertEqual(bottom.x, 0, accuracy: 0.01)                 // centered horizontally
        XCTAssertEqual(bottom.z, 0, accuracy: 0.01)
    }

    func testPlaybackPingPongAndScrub() {
        var p = Playback(mode: .pingpong, durationS: 2)
        XCTAssertEqual(p.advance(to: 10), 0)           // first call only sets the clock
        XCTAssertEqual(p.advance(to: 10.2), 0.1, accuracy: 1e-5)
        for i in 1...9 { p.advance(to: 10.2 + Double(i) * 0.2) }     // 2.0 s elapsed -> t = 1
        XCTAssertEqual(p.t, 1, accuracy: 1e-4)
        p.advance(to: 12.2)                            // on the way back
        XCTAssertEqual(p.t, 0.9, accuracy: 1e-4)
        p.isPaused = true
        p.advance(to: 13)
        XCTAssertEqual(p.t, 0.9, accuracy: 1e-4)
        p.scrub(to: 0.25)
        XCTAssertEqual(p.t, 0.25)
    }

    func testProjectionAndViewHelpers() {
        let proj = SplatMath.reverseZProjection(focalPx: SIMD2(800, 800), sizePx: SIMD2(800, 800), near: 0.1)
        let clip = proj * SIMD4<Float>(0, 0, -2, 1)    // 2 m in front
        XCTAssertEqual(clip.z / clip.w, 0.05, accuracy: 1e-6)       // near / distance
        let cam = SplatMath.orbitCamera(yawDeg: 0, elevDeg: 0, dist: 3)
        XCTAssertEqual(simd_distance(cam.position, SIMD3(0, 0, -3)), 0, accuracy: 1e-6)
        let view = SplatMath.viewMatrixFromOpenCVCamera(rotation: cam.rotation, position: cam.position)
        let origin = view * SIMD4<Float>(0, 0, 0, 1)   // file origin is 3 units in front: z = -3 in right/up/back
        XCTAssertEqual(origin.z, -3, accuracy: 1e-5)
        let up = view * SIMD4<Float>(0, 1, 0, 0)       // OpenCV camera: file +y is down on screen
        XCTAssertEqual(up.y, -1, accuracy: 1e-6)
    }
}
