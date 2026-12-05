import SpaceModel
import XCTest
import simd

final class RegistrationTests: XCTestCase {
    private func frame(_ origin: SIMD3<Float>, _ direction: SIMD3<Float>) throws -> FloorFrame {
        try XCTUnwrap(FloorFrame(origin: origin, directionPoint: direction))
    }

    func testSameMarksHaveNoDeviation() throws {
        let a = try frame(SIMD3(0, -1.6, -1), SIMD3(1.5, -1.6, -1))
        let deviation = FrameDeviation(from: a, to: a, localPoints: [SIMD2(1, -1)])
        XCTAssertEqual(deviation.originCM, 0)
        XCTAssertEqual(deviation.directionPointCM, 0)
        XCTAssertEqual(deviation.yawDegrees, 0)
        XCTAssertEqual(deviation.objectCM, 0)
    }

    func testShiftedMarks() throws {
        let a = try frame(SIMD3(0, 0, 0), SIMD3(1.5, 0, 0))
        let b = try frame(SIMD3(0.01, 0, 0), SIMD3(1.51, 0, 0))
        let deviation = FrameDeviation(from: a, to: b, localPoints: [SIMD2(0.5, 2)])
        assertClose(deviation.originCM, 1, 1e-4)
        assertClose(deviation.directionPointCM, 1, 1e-4)
        assertClose(deviation.yawDegrees, 0, 1e-4)
        assertClose(deviation.baselineCM, 0, 1e-4)
        assertClose(deviation.objectCM!, 1, 1e-4, "a pure shift moves every point by the shift")
    }

    func testOneDegreeTurnMovesAnObjectTwoMetersAwayBy3Point49Centimeters() throws {
        let a = try frame(SIMD3(0, 0, 0), SIMD3(1.5, 0, 0))
        let angle: Float = .pi / 180
        // Turn the direction mark by +1° about the origin (counterclockwise seen from above: toward -z).
        let b = try frame(SIMD3(0, 0, 0), SIMD3(1.5 * cos(angle), 0, -1.5 * sin(angle)))
        let deviation = FrameDeviation(from: a, to: b, localPoints: [SIMD2(2, 0)])
        assertClose(deviation.yawDegrees, 1, 1e-3)
        assertClose(deviation.objectCM!, 2 * 2 * sin(angle / 2) * 100, 1e-3)   // chord of a 1° arc at r = 2 m
        assertClose(deviation.objectCM!, 3.49, 0.01)
        XCTAssertNil(FrameDeviation(from: a, to: b).objectCM)
    }

    func testPredictedObjectError() {
        // 1 cm per mark, 1.5 m baseline, object 2 m from the origin: 1 + 2·√2·1/1.5 ≈ 2.89 cm.
        assertClose(FrameDeviation.predictedObjectErrorM(markErrorM: 0.01, baselineM: 1.5, distanceM: 2), 0.02886, 1e-4)
    }

    private func record(deviation: FrameDeviation? = nil) throws -> RegistrationRecord {
        RegistrationRecord(time: "2026-12-01T21:00:00Z", session: "run,1", attempt: 2, input: "test",
                           frame: try frame(SIMD3(0, -1.6, -1), SIMD3(1.5, -1.6, -1)), floorSource: "fakeBelowHead",
                           deviation: deviation)
    }

    func testCSVRowHasOneCellPerColumn() throws {
        let first = try record()
        let a = first.frame
        let b = try frame(SIMD3(0.01, -1.6, -1.005), SIMD3(1.49, -1.6, -1.01))
        var second = try record(deviation: FrameDeviation(from: a, to: b, localPoints: [SIMD2(1, 1)]))
        second.savedBaselineDiffCM = -0.5
        second.rayOriginToHeadCM = 4.2
        for row in [RegistrationCSV.row(first), RegistrationCSV.row(second)] {
            XCTAssertEqual(row.split(separator: ",", omittingEmptySubsequences: false).count, RegistrationCSV.columns.count)
        }
        let cells = RegistrationCSV.row(first).split(separator: ",", omittingEmptySubsequences: false)
        XCTAssertEqual(cells[1], "run;1", "separators inside text are replaced")
        XCTAssertEqual(cells[9], "1.5000")
        XCTAssertEqual(cells.last, "", "missing values are empty cells")
        XCTAssertEqual(RegistrationCSV.header.split(separator: ",").count, RegistrationCSV.columns.count)
    }

    func testLogLine() throws {
        let line = try record().logDescription
        XCTAssertTrue(line.hasPrefix("registration: attempt 2 (test) | origin (0.000, -1.600, -1.000) direction (1.500, -1.000)"))
        XCTAssertTrue(line.contains("baseline 1.500 m yaw 0.0°"), "no negative zero for an axis along +x")
        XCTAssertFalse(line.contains("vs previous"))
        let short = RegistrationRecord(time: "", session: "", attempt: 1, input: "pinch",
                                       frame: try frame(.zero, SIMD3(0.5, 0, 0)), floorSource: "planeDetection")
        XCTAssertTrue(short.logDescription.contains("short baseline"))
    }

    func testCompatibleCSVReusesTheDefaultFile() throws {
        try withCSVDirectory { directory in
            let record = try record()
            let url = try RegistrationCSV.append(record, in: directory)
            XCTAssertEqual(url.lastPathComponent, "registration.csv")
            XCTAssertEqual(try RegistrationCSV.append(record, in: directory), url)
            let row = RegistrationCSV.row(record)
            XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "\(RegistrationCSV.header)\n\(row)\n\(row)\n")
        }
    }

    func testOldSchemaIsPreservedAndCompatibleRolloverIsReused() throws {
        try withCSVDirectory { directory in
            let original = directory.appendingPathComponent("registration.csv")
            let legacy = Data("time,input\n14:00,pinch\n".utf8)
            try legacy.write(to: original)
            let record = try record()

            let rotated = try RegistrationCSV.append(record, in: directory, at: Date(timeIntervalSince1970: 0))
            XCTAssertTrue(rotated.lastPathComponent.hasPrefix("registration-1970-01-01T000000"))
            let reused = try RegistrationCSV.append(record, in: directory)
            XCTAssertEqual(reused.resolvingSymlinksInPath(), rotated.resolvingSymlinksInPath())
            XCTAssertEqual(try Data(contentsOf: original), legacy)
            let row = RegistrationCSV.row(record)
            XCTAssertEqual(try String(contentsOf: rotated, encoding: .utf8), "\(RegistrationCSV.header)\n\(row)\n\(row)\n")
        }
    }

    func testCompatibleHeaderWithCRLFAndAnUnterminatedRowAppendsCleanly() throws {
        try withCSVDirectory { directory in
            let url = directory.appendingPathComponent("registration.csv")
            let record = try record()
            let row = RegistrationCSV.row(record)
            let existing = "\(RegistrationCSV.header)\r\n\(row)"
            try Data(existing.utf8).write(to: url)
            XCTAssertEqual(try RegistrationCSV.append(record, in: directory), url)
            XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "\(existing)\n\(row)\n")
        }
    }

    private func withCSVDirectory(_ test: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        try test(directory)
    }
}
