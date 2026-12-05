import XCTest
@testable import SplatCore

final class FloorRecoveryTests: XCTestCase {
    func testRecordedRecoverySpikeNeverMovesTheRenderedFloor() {
        var recovery = FloorRecovery()
        var floorY: Float = 0
        XCTAssertEqual(recovery.step(tracking: .noAnchor, sensedY: 0, renderedY: floorY,
                                     hadDetectedFloor: true, time: -1), .hold)

        for frame in 0..<109 {
            let decision = recovery.step(tracking: .tracked, sensedY: 0.669, renderedY: floorY,
                                         hadDetectedFloor: true, time: Double(frame) / 90)
            XCTAssertEqual(decision, frame == 0 ? .deferLargeChange : .hold)
            if decision == .accept { floorY = 0.669 }
            XCTAssertEqual(floorY, 0, accuracy: 0.03)
        }
        XCTAssertEqual(recovery.step(tracking: .tracked, sensedY: 0.001, renderedY: floorY,
                                     hadDetectedFloor: true, time: 109.0 / 90), .accept)
    }

    func testSmallRecoveryChangesAndFirstFloorDetectionApplyImmediately() {
        var recovering = FloorRecovery()
        _ = recovering.step(tracking: .limited, sensedY: 0, renderedY: 0, hadDetectedFloor: true, time: 0)
        XCTAssertEqual(recovering.step(tracking: .tracked, sensedY: -0.03, renderedY: 0,
                                       hadDetectedFloor: true, time: 1), .accept)

        var firstDetection = FloorRecovery()
        _ = firstDetection.step(tracking: .noAnchor, sensedY: 0, renderedY: 0, hadDetectedFloor: false, time: 0)
        XCTAssertEqual(firstDetection.step(tracking: .tracked, sensedY: 0.8, renderedY: -1.6,
                                           hadDetectedFloor: false, time: 1), .accept)
    }

    func testLateLargeChangeMustStabilizeAndMovementRestartsTheTimer() {
        var recovery = FloorRecovery()
        _ = recovery.step(tracking: .limited, sensedY: 0, renderedY: 0, hadDetectedFloor: true, time: 0)
        XCTAssertEqual(recovery.step(tracking: .tracked, sensedY: 0.01, renderedY: 0,
                                     hadDetectedFloor: true, time: 1), .accept)
        XCTAssertEqual(recovery.step(tracking: .tracked, sensedY: 0.4, renderedY: 0.01,
                                     hadDetectedFloor: true, time: 2), .deferLargeChange)
        XCTAssertEqual(recovery.step(tracking: .tracked, sensedY: 0.48, renderedY: 0.01,
                                     hadDetectedFloor: true, time: 3), .hold)
        XCTAssertEqual(recovery.step(tracking: .tracked, sensedY: 0.49, renderedY: 0.01,
                                     hadDetectedFloor: true, time: 4.49), .hold)
        XCTAssertEqual(recovery.step(tracking: .tracked, sensedY: 0.49, renderedY: 0.01,
                                     hadDetectedFloor: true, time: 4.5), .accept)
    }

    func testSteadyTrackingDoesNotFilterChanges() {
        var recovery = FloorRecovery()
        XCTAssertEqual(recovery.step(tracking: .tracked, sensedY: 0.7, renderedY: 0,
                                     hadDetectedFloor: true, time: 1), .accept)
    }
}
