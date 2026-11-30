import XCTest
import simd
@testable import ScenePath

final class FormatTests: XCTestCase {
    // Same shape as path-editor.js savePath.
    let pathJSON = """
    {"version":"1.0","type":"bezier_object_path","settings":{"duration":5,"camDistance":3,"camAzimuth":0,"camElevation":15},
     "controlPoints":[{"id":3,"position":[0.1,0.2,0.3]},{"id":4,"position":[1,0.2,0.3]},[2,0.2,0.5]]}
    """

    func testWebPathFileDecodeAndRoundTrip() throws {
        let f = try WebPathFile.decode(Data(pathJSON.utf8))
        XCTAssertEqual(f.controlPoints.count, 3)
        XCTAssertEqual(f.controlPoints[0].id, 3)
        XCTAssertEqual(f.controlPoints[2].position, [2, 0.2, 0.5], "bare array accepted like object-animator.js")
        XCTAssertEqual(f.settings?.duration, 5)
        let again = try WebPathFile.decode(try f.encoded())
        XCTAssertEqual(again, f)
        XCTAssertThrowsError(try WebPathFile.decode(Data(#"{"type":"other","controlPoints":[]}"#.utf8)))
    }

    func splatv(json: String, trailing: Int = 64) -> Data {
        var d = Data()
        var magic = UInt32(0x674b).littleEndian, len = UInt32(json.utf8.count).littleEndian
        d.append(Data(bytes: &magic, count: 4))
        d.append(Data(bytes: &len, count: 4))
        d.append(Data(json.utf8))
        d.append(Data(repeating: 7, count: trailing))
        return d
    }

    let sceneJSON = """
    [{"type":"splat","version":"1.0","size":64,"texwidth":4096,"texheight":1,"gaussian_count":2,
      "layers":[{"name":"map","type":"map","count":1,"start_index":0,"end_index":1,"position":[0,0,0],"rotation":[0,0,0],"scale":1,"path":null},
                {"name":"penguin_walk.splatv","type":"object","count":1,"start_index":1,"end_index":2,"position":[2,-0.7,5],
                 "rotation":[180,0,0],"scale":0.5,
                 "path":{"controlPoints":[{"position":[2,-0.7,5],"target":null},{"position":[3,-0.7,5],"target":null},{"position":[2,-0.7,6],"target":null}],
                         "settings":{"duration":10,"pathSpeed":0.5,"walkSpeed":1}}}],
      "path":null,"exported_at":"2026-11-18T00:00:00Z","composer_version":"1.0.0"}]
    """

    func testSplatvHeader() throws {
        let h = try WebSplatv.header(from: splatv(json: sceneJSON))
        XCTAssertEqual(h.gaussianCount, 2)
        XCTAssertEqual(h.layers?.count, 2)
        let l = h.layers![1]
        XCTAssertEqual(l.startIndex, 1)
        XCTAssertEqual(l.rotation, [180, 0, 0])
        XCTAssertEqual(l.path?.controlPoints.count, 3)
        XCTAssertNil(h.layers![0].path)

        var bad = splatv(json: sceneJSON)
        bad[0] = 0
        XCTAssertThrowsError(try WebSplatv.header(from: bad))
        XCTAssertThrowsError(try WebSplatv.header(from: splatv(json: sceneJSON).prefix(20)))

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("scenepath_test_\(UUID().uuidString).splatv")
        try splatv(json: sceneJSON, trailing: 4096).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(try WebSplatv.readHeader(url: url), h)
    }

    func testWebRotationOrder() {
        assertClose(WebRotation.matrix(degrees: SIMD3(90, 0, 0)) * SIMD3(0, 1, 0), SIMD3(0, 0, 1), 1e-6)
        // R = Rz·Ry·Rx: x → Ry(90) → (0,0,−1) → Rz(90) keeps it.
        assertClose(WebRotation.matrix(degrees: SIMD3(0, 90, 90)) * SIMD3(1, 0, 0), SIMD3(0, 0, -1), 1e-6)
    }

    func testRoomTransformDefaultAndRoundTrip() {
        let t = WebRoomTransform(metersPerUnit: 2)
        assertClose(t.toRoom3(SIMD3(1, 2, 3)), SIMD3(2, -4, -6), 1e-5, "Rx(π): web −y up → room +y")
        XCTAssertEqual(simd_determinant(t.rotation), 1, accuracy: 1e-5)

        let tilted = WebRoomTransform(webUp: SIMD3(0, -1, 0.2), metersPerUnit: 0.7, webOrigin: SIMD3(1, 2, 3),
                                      roomOrigin: floor(1, 2), roomYaw: 0.7)
        assertClose(tilted.rotation * simd_normalize(SIMD3<Float>(0, -1, 0.2)), SIMD3(0, 1, 0), 1e-5)
        XCTAssertEqual(simd_determinant(tilted.rotation), 1, accuracy: 1e-5)
        for p in [SIMD3<Float>(0.3, -0.2, 4), SIMD3(-2, 1, 0.5)] {
            let r = tilted.toRoom3(p)
            assertClose(tilted.toWeb(FloorPoint(r.x, r.z), heightM: r.y), p, 1e-4)
        }
        assertClose(tilted.toRoom(SIMD3(1, 2, 3)), floor(1, 2), 1e-6, "web origin lands on the room origin")
    }

    func testPlaneNormalAndEigen() {
        var pts = [SIMD3<Float>]()
        for i in 0..<5 { for j in 0..<4 { let x = Float(i) * 0.7, z = Float(j) * 0.9 - 1; pts.append(SIMD3(x, 0.1 * x, z)) } }
        let n = WebRoomTransform.planeNormal(pts)!
        assertClose(n, simd_normalize(SIMD3(0.1, -1, 0)), 1e-4, "oriented to the web default up")
        XCTAssertNil(WebRoomTransform.planeNormal([SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(2, 0.001, 0)]), "on a line")

        let q = simd_float3x3(simd_quatf(angle: 0.8, axis: simd_normalize(SIMD3(1, 2, 3))))
        let a = q * simd_float3x3(diagonal: SIMD3(3, 1, 2)) * q.transpose
        let (values, vectors) = symmetricEigen(a)
        assertClose(values, SIMD3(1, 2, 3), 1e-5)
        assertClose(abs(simd_dot(vectors.columns.0, q.columns.1)), 1, 1e-5)
    }

    func testMetersPerUnit() {
        assertClose(WebRoomTransform.metersPerUnit(realHeightM: 1, webLayerScale: 0.5, fileHeight: 1.4931), 1.33949, 1e-4)
    }

    func testWebImportLayer() throws {
        let h = try WebSplatv.header(from: splatv(json: sceneJSON))
        let layer = h.layers![1]
        let asset = WebAssetInfo(fileHeight: 1.4931, realHeightM: 1.0)
        let t = WebImport.transform(reference: layer, asset: asset, roomOrigin: floor(0, -1.5))
        // Rx(180) turns the penguin's file +y into web −y = the web default up.
        assertClose(t.webUp, SIMD3(0, -1, 0), 1e-5)
        let mpu: Float = 1 / (0.5 * 1.4931)
        assertClose(t.metersPerUnit, mpu, 1e-5)
        let o = WebImport.object(layer: layer, asset: asset, assetFile: "penguin_walk.splatv", transform: t)
        assertClose(o.placement.position, floor(0, -1.5), 1e-5)
        assertClose(o.placement.yaw, .pi / 2, 1e-5, "file +x forward → room +x → yaw 90°")
        XCTAssertEqual(o.path?.interpolation, .webCatmullRom)
        let pts = o.path!.points
        assertClose(pts[0], floor(0, -1.5), 1e-5)
        assertClose(pts[1], floor(mpu, -1.5), 1e-5)
        assertClose(pts[2], floor(0, -1.5 - mpu), 1e-5, "web +z → room −z under Rx(π)")
        XCTAssertEqual(o.web?.name, "penguin_walk.splatv")
        XCTAssertEqual(o.web?.pathSettings?.pathSpeed, 0.5)
        XCTAssertEqual(o.realHeightM, 1.0)
    }

    func testWebExportFollowsOurCurve() throws {
        // A hand-drawn-like S curve, exported for the web, played back the way the web plays it.
        let path = FloorPath(controlPoints: [floor(0, 0), floor(1, -1), floor(0, -2), floor(1, -3)], closed: false)
        let t = WebRoomTransform(metersPerUnit: 1)
        let file = WebExport.pathFile(path, transform: t, metersPerSecond: 0.5)
        XCTAssertLessThanOrEqual(file.controlPoints.count, 50)
        assertClose(Float(file.settings!.duration!), path.length / 0.5, 1e-3)
        let playback = WebAnimatorPlayback(controlPoints: file.controlPoints.map(\.vector))
        var worst: Float = 0
        for s in playback.samples {
            let q = t.toRoom(s)
            worst = max(worst, path.table.samples.map { simd_distance($0, q) }.min()!)
        }
        print(String(format: "export → web animator: %d points, max deviation %.1f mm on a %.2f m path",
                     file.controlPoints.count, worst * 1000, path.length))
        XCTAssertLessThan(worst, 0.03)
        // Its web playback speed is nearly uniform in distance (equal spacing).
        var steps = [Float]()
        for i in 1..<playback.samples.count { steps.append(simd_distance(playback.samples[i - 1], playback.samples[i])) }
        // The web's first and last segments start/end slow (end points are duplicated, half tangent); judge the rest.
        let perSegment = Int((Float(playback.samples.count) / Float(file.controlPoints.count - 1)).rounded(.up))
        let interior = Array(steps[perSegment..<(steps.count - perSegment)])
        print(String(format: "web playback step ratio max/min: all %.2f, without end segments %.2f",
                     steps.max()! / steps.min()!, interior.max()! / interior.min()!))
        XCTAssertLessThan(interior.max()! / interior.min()!, 1.3)

        let loop = FloorPath(controlPoints: [floor(0, 0), floor(1, 0), floor(1, 1), floor(0, 1)], closed: true)
        let lf = WebExport.pathFile(loop, transform: t)
        XCTAssertEqual(lf.controlPoints.first!.position, lf.controlPoints.last!.position, "closed → start repeated")
    }

    func testSceneDocumentRoundTrip() throws {
        let path = SceneObject.PathData(interpolation: .centripetalCatmullRom, closed: false,
                                        points: [floor(0, 0), floor(1, -1), floor(0, -2)], strideMPerPass: nil)
        let obj = SceneObject(id: "a", asset: "penguin_walk.splatv", realHeightM: 1.0,
                              placement: .init(position: floor(0.2, -1.5), yaw: 0.3),
                              playback: .init(mode: .loop, durationS: 3, t: 0.25, paused: true), path: path)
        var doc = SceneDocument(space: .init(floorY: -0.02), objects: [obj])
        doc.webTransform = WebRoomTransform(metersPerUnit: 1.34)
        let data = try doc.encoded()
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(text.contains("\"lifesize4d_scene\""))
        XCTAssertTrue(text.contains("\"centripetalCatmullRom\""))
        XCTAssertEqual(try SceneDocument.decode(data), doc)
        XCTAssertNotNil(doc.objects[0].path?.makePath())
        XCTAssertEqual(obj.shownHeightM, 1.0)

        XCTAssertThrowsError(try SceneDocument.decode(Data(text.replacingOccurrences(of: "lifesize4d_scene", with: "x").utf8)))
        XCTAssertThrowsError(try SceneDocument.decode(Data(text.replacingOccurrences(of: "\"version\" : 1", with: "\"version\" : 2").utf8))) {
            XCTAssertEqual($0 as? SceneDocumentError, .unsupportedVersion(2))
        }
    }
}
