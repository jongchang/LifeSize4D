import SpaceModel
import XCTest
import simd

final class LayoutDocumentTests: XCTestCase {
    private let marks = (SIMD3<Float>(0.2, -1.6, -1.0), SIMD3<Float>(1.7, -1.6, -1.3))

    private func makeDocument(frame: FloorFrame) -> LayoutDocument {
        let window = LayoutDocument.Window(
            current: .init(distanceM: 1.5, offsetXM: 0.6, offsetZM: 0, yawDegrees: 30),
            original: .init(distanceM: 1.5, offsetXM: 0, offsetZM: 0, yawDegrees: 0),
            revision: .init(distanceM: 1.5, offsetXM: 0.6, offsetZM: 0, yawDegrees: 30),
            shown: "revision")
        let placements = LayoutDocument.Placements(current: FloorPose(x: 0.6, z: -1.5, yaw: 0.52),
                                                   original: FloorPose(x: 0, z: -1.5, yaw: 0),
                                                   revision: FloorPose(x: 0.6, z: -1.5, yaw: 0.52))
        return LayoutDocument(savedAt: "2026-12-01T21:00:00Z", frame: frame, floorSource: "fakeBelowHead",
                              asset: .init(id: "penguin_walk", realHeightM: 1.0),
                              roomAnchor: FloorPose(x: 0, z: 0, yaw: .pi), window: window, roomPlacements: placements,
                              playback: .init(t: 0.25, paused: true),
                              color: .init(exposureEV: -0.5, temperature: 0.3, saturation: 0.8))
    }

    func testRoundTrip() throws {
        let frame = try XCTUnwrap(FloorFrame(origin: marks.0, directionPoint: marks.1))
        let document = makeDocument(frame: frame)
        let decoded = try LayoutDocument.decode(document.encoded())
        XCTAssertEqual(decoded, document)
        XCTAssertEqual(decoded.type, "lifesize4d_layout")
        XCTAssertEqual(decoded.version, 1)
    }

    func testRestoringInTheSameSessionGivesTheSavedRoomValues() throws {
        let frame = try XCTUnwrap(FloorFrame(origin: marks.0, directionPoint: marks.1))
        let document = makeDocument(frame: frame)
        assertClose(document.roomAnchor(in: frame), FloorPose(x: 0, z: 0, yaw: .pi), 1e-5)
        assertClose(document.roomPlacements(in: frame).current, FloorPose(x: 0.6, z: -1.5, yaw: 0.52), 1e-5)
        assertClose(document.roomPlacements(in: frame).original!, FloorPose(x: 0, z: -1.5, yaw: 0), 1e-5)
        XCTAssertEqual(document.baselineDifferenceCM(to: frame), 0)
    }

    /// Save in one session, re-mark the same physical points in another (the room moved rigidly), restore:
    /// the anchor and every placement move with the room.
    func testRestoringInAnotherSessionFollowsTheMarks() throws {
        let frameA = try XCTUnwrap(FloorFrame(origin: marks.0, directionPoint: marks.1))
        let document = try LayoutDocument.decode(makeDocument(frame: frameA).encoded())
        let motion = RoomMotion(yaw: 0.35, translation: SIMD3(0.3, 0.1, -0.2))
        let frameB = try XCTUnwrap(FloorFrame(origin: motion.apply(marks.0), directionPoint: motion.apply(marks.1)))
        assertClose(document.roomAnchor(in: frameB), motion.apply(FloorPose(x: 0, z: 0, yaw: .pi)), 1e-5)
        let restored = document.roomPlacements(in: frameB)
        assertClose(restored.current, motion.apply(FloorPose(x: 0.6, z: -1.5, yaw: 0.52)), 1e-5)
        assertClose(restored.revision!, motion.apply(FloorPose(x: 0.6, z: -1.5, yaw: 0.52)), 1e-5)
        assertClose(document.baselineDifferenceCM(to: frameB), 0, 1e-3)
        XCTAssertEqual(document.placements.points.count, 3)
    }

    func testRejectsOtherFilesAndNewerVersions() throws {
        let frame = try XCTUnwrap(FloorFrame(origin: marks.0, directionPoint: marks.1))
        var document = makeDocument(frame: frame)
        document.type = "lifesize4d_scene"
        XCTAssertThrowsError(try LayoutDocument.decode(document.encoded())) {
            XCTAssertEqual($0 as? LayoutDocumentError, .wrongType("lifesize4d_scene"))
        }
        document.type = LayoutDocument.typeName
        document.version = 2
        XCTAssertThrowsError(try LayoutDocument.decode(document.encoded())) {
            XCTAssertEqual($0 as? LayoutDocumentError, .unsupportedVersion(2))
        }
        let other = Data(#"{"type": "lifesize4d_scene", "version": 1, "objects": []}"#.utf8)
        XCTAssertThrowsError(try LayoutDocument.decode(other)) {
            XCTAssertEqual($0 as? LayoutDocumentError, .wrongType("lifesize4d_scene"))
        }
    }

    func testOptionalVariantsMayBeMissing() throws {
        let frame = try XCTUnwrap(FloorFrame(origin: marks.0, directionPoint: marks.1))
        var document = makeDocument(frame: frame)
        document.window = .init(current: document.window.current)
        document.placements = .init(current: document.placements.current)
        let json = String(decoding: try document.encoded(), as: UTF8.self)
        XCTAssertFalse(json.contains("revision"), "nil variants are left out")
        XCTAssertEqual(try LayoutDocument.decode(Data(json.utf8)), document)
    }

    func testStableKeys() throws {
        let frame = try XCTUnwrap(FloorFrame(origin: marks.0, directionPoint: marks.1))
        let json = String(decoding: try makeDocument(frame: frame).encoded(), as: UTF8.self)
        for key in ["\"savedAt\"", "\"marks\"", "\"baselineM\"", "\"asset\"", "\"realHeightM\"", "\"anchor\"",
                    "\"window\"", "\"offsetXM\"", "\"shown\"", "\"placements\"", "\"playback\"", "\"exposureEV\""] {
            XCTAssertTrue(json.contains(key), key)
        }
    }
}
