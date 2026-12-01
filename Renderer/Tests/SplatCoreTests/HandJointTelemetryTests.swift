import SplatCore
import XCTest
import simd

final class HandJointTelemetryTests: XCTestCase {
    private func sample(joints: [HandJointSample.Joint]?) -> HandJointSample {
        HandJointSample(timestamp: 12.5, hand: "right", isHandTracked: true, fidelity: "high",
                        anchorPosition: SIMD3(0.1, 1.2, -0.3), anchorOrientation: simd_quatf(angle: 0, axis: SIMD3(0, 1, 0)),
                        joints: joints)
    }

    private func cells(_ line: String) -> [Substring] {
        line.dropLast().split(separator: ",", omittingEmptySubsequences: false)
    }

    func testColumnCount() {
        XCTAssertEqual(HandJointCSV.jointNames.count, 27)
        XCTAssertEqual(HandJointCSV.columns.count, 11 + 27 * 4)
        XCTAssertEqual(Set(HandJointCSV.columns).count, HandJointCSV.columns.count, "column names are unique")
    }

    func testRowWithSkeleton() {
        var joints = (0..<27).map { HandJointSample.Joint(position: SIMD3(Float($0) * 0.01, 0, 0), isTracked: true) }
        joints[4] = .init(position: SIMD3(0.05, 0.02, -0.01), isTracked: false)   // thumb tip
        let line = HandJointCSV.row(sample(joints: joints))
        XCTAssertTrue(line.hasSuffix("\n"))
        let row = cells(line)
        XCTAssertEqual(row.count, HandJointCSV.columns.count)
        XCTAssertEqual(row[0], "12.500000")
        XCTAssertEqual(row[1], "right")
        XCTAssertEqual(row[10], "1.000000", "identity quaternion w")
        let thumbTip = HandJointCSV.columns.firstIndex(of: "thumbTipX")!
        XCTAssertEqual(Array(row[thumbTip..<thumbTip + 4]), ["0.0500", "0.0200", "-0.0100", "0"])
    }

    func testRowWithoutSkeletonHasEmptyJointCells() {
        let row = cells(HandJointCSV.row(sample(joints: nil)))
        XCTAssertEqual(row.count, HandJointCSV.columns.count)
        XCTAssertTrue(row[11...].allSatisfy { $0.isEmpty })
    }

    func testSampleFromTransforms() {
        let rotation = simd_quatf(angle: .pi / 2, axis: SIMD3(0, 1, 0))
        var originFromAnchor = simd_float4x4(rotation)
        originFromAnchor.columns.3 = SIMD4(0.2, 1.1, -0.4, 1)
        var joint = matrix_identity_float4x4
        joint.columns.3 = SIMD4(0.03, 0, 0.08, 1)
        let built = HandJointSample(timestamp: 1, hand: "left", isHandTracked: true, fidelity: "",
                                    originFromAnchor: originFromAnchor, jointTransforms: [(joint, true)])
        XCTAssertEqual(built.anchorPosition, SIMD3(0.2, 1.1, -0.4))
        XCTAssertEqual(abs(simd_dot(built.anchorOrientation.vector, rotation.vector)), 1, accuracy: 1e-5)
        XCTAssertEqual(built.joints?.first?.position, SIMD3(0.03, 0, 0.08))
        // Room position = anchor pose · joint position.
        let room = originFromAnchor * SIMD4(built.joints![0].position, 1)
        XCTAssertEqual(room.x, 0.2 + 0.08, accuracy: 1e-5)   // +90° about y takes +z to +x
        XCTAssertEqual(room.z, -0.4 - 0.03, accuracy: 1e-5)
    }

    func testFileNameAndHeader() {
        let conditions = HandRecordingConditions(lighting: .dim, ring: .ring, sleeve: .sleeve)
        XCTAssertEqual(HandJointCSV.fileName(stamp: "20261201-210000-000", conditions: conditions),
                       "hands-20261201-210000-000-dim-ring-sleeve.csv")
        let header = HandJointCSV.header(conditions: conditions, startedAt: "2026-12-01T12:00:00Z", build: "b",
                                         os: "visionOS 27.2", device: "RealityDevice14,1")
        let lines = header.split(separator: "\n")
        XCTAssertEqual(lines.count, 2)
        XCTAssertTrue(lines[0].hasPrefix("# started=2026-12-01T12:00:00Z,lighting=dim,ring=ring,sleeve=sleeve,jointFrame=handAnchor"))
        XCTAssertEqual(lines[1].split(separator: ",").count, HandJointCSV.columns.count)
    }

    func testJointNameCheck() {
        XCTAssertEqual(HandJointCSV.mismatchedJointNames(HandJointCSV.jointNames), [])
        var names = HandJointCSV.jointNames
        names.swapAt(1, 2)
        XCTAssertEqual(HandJointCSV.mismatchedJointNames(names).count, 2)
        XCTAssertEqual(HandJointCSV.mismatchedJointNames(Array(names.prefix(26))).last, "26: <missing> (expected forearmArm)")
    }
}
