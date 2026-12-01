import XCTest
@testable import SplatCore

final class FrameTelemetryTests: XCTestCase {
    private let depthOff = FrameRunConditions(isDepthPassEnabled: false, renderQuality: nil)
    private let depthOn = FrameRunConditions(isDepthPassEnabled: true, renderQuality: nil)

    private func makeInfo(model: String = "RealityDevice14,1") -> FrameRunInfo {
        FrameRunInfo(buildTime: "2026-11-30T14:02:11Z", isFoveationEnabled: false, layout: "layered", viewCount: 1,
                     assetName: "penguin_walk", assetSplatCount: 60091, osVersion: "27.2.0", deviceModel: model)
    }

    private func makeSample(intervalMs: Double?, gpuStartS: Double?, gpuEndS: Double?) -> FrameSample {
        FrameSample(frameID: 7, drawableIndex: 1, target: "builtIn", commandBufferID: 12, intervalMs: intervalMs,
                    sortMs: 0.4321, encodeMs: 0.05, gpuStartS: gpuStartS, gpuEndS: gpuEndS, splats: 60091,
                    trackingState: "tracked", t: 0.25, thermalState: "nominal")
    }

    // MARK: - CSV text

    func testHeaderMatchesAnalysisScriptFormat() {
        let quality = FrameRunConditions(isDepthPassEnabled: true, renderQuality: 0.504)
        let lines = FrameCSV.header(info: makeInfo(), conditions: quality, segment: 2, startedAt: "2026-11-30T14:03:00Z")
            .split(separator: "\n", omittingEmptySubsequences: false)
        XCTAssertEqual(lines.count, 3)   // metadata, columns, empty after the last newline
        XCTAssertEqual(lines[0], "# build=2026-11-30T14:02:11Z,depthPass=true,quality=0.50,foveation=false,layout=layered,"
                       + "views=1,segment=2,started=2026-11-30T14:03:00Z,asset=penguin_walk,splatsTotal=60091,"
                       + "os=27.2.0,device=RealityDevice14;1,depthCull=false")
        // Same names and order as tools/fixtures/frames-synthetic-*.csv (issue #12).
        XCTAssertEqual(lines[1], "frameID,drawableIndex,target,commandBufferID,intervalMs,sortMs,encodeMs,gpuStartS,"
                       + "gpuEndS,splats,trackingState,t,thermalState")
        XCTAssertEqual(lines[2], "")
    }

    func testQualityIsNoneWithoutFoveation() {
        let header = FrameCSV.header(info: makeInfo(), conditions: depthOff, segment: 1, startedAt: "x")
        XCTAssertTrue(header.contains(",quality=none,"))
        XCTAssertTrue(header.contains(",depthPass=false,"))
    }

    /// Depth pass culling is recorded only while the depth pass is on (issue #5), and a change starts a new file.
    func testDepthCullIsRecordedOnlyWithTheDepthPass() {
        let culled = FrameRunConditions(isDepthPassEnabled: true, renderQuality: nil, isDepthCullEnabled: true)
        XCTAssertTrue(FrameCSV.header(info: makeInfo(), conditions: culled, segment: 1, startedAt: "x")
            .contains(",depthCull=true\n"))
        XCTAssertNotEqual(culled, FrameRunConditions(isDepthPassEnabled: true, renderQuality: nil))
        let depthOffCulled = FrameRunConditions(isDepthPassEnabled: false, renderQuality: nil, isDepthCullEnabled: true)
        XCTAssertFalse(depthOffCulled.isDepthCullEnabled)
        XCTAssertEqual(depthOffCulled, FrameRunConditions(isDepthPassEnabled: false, renderQuality: nil))
    }

    func testRowFormatsEveryColumn() {
        let row = FrameCSV.row(makeSample(intervalMs: 11.1111, gpuStartS: 1234.5, gpuEndS: 1234.5041234))
        XCTAssertEqual(row, "7,1,builtIn,12,11.111,0.432,0.050,1234.500000,1234.504123,60091,tracked,0.2500,nominal\n")
        XCTAssertEqual(row.dropLast().split(separator: ",", omittingEmptySubsequences: false).count,
                       FrameCSV.columns.count)
    }

    func testMissingValuesAreEmptyCells() {
        let row = FrameCSV.row(makeSample(intervalMs: nil, gpuStartS: nil, gpuEndS: nil))
        XCTAssertEqual(row, "7,1,builtIn,12,,0.432,0.050,,,60091,tracked,0.2500,nominal\n")
    }

    // MARK: - Interval average

    func testIntervalMeanDividesBySamplesActuallyAdded() {
        // 60 Hz: 90 frames per log window. The first frame of the run has no interval.
        let intervalMs = 16.67
        var stats = FrameIntervalStats()
        for frame in 0..<90 where frame > 0 { stats.add(intervalMs) }
        XCTAssertEqual(stats.sampleCount, 89)
        XCTAssertEqual(stats.meanMs, intervalMs, accuracy: 1e-9)

        stats.reset()
        for _ in 0..<90 { stats.add(intervalMs) }
        XCTAssertEqual(stats.sampleCount, 90)
        XCTAssertEqual(stats.meanMs, intervalMs, accuracy: 1e-9)
        // The old log divided this window by 89: 1.1% too long.
        XCTAssertGreaterThan(stats.sumMs / 89 - intervalMs, 0.18)
    }

    func testIntervalStatsKeepMaxAndHandleEmptyWindow() {
        var stats = FrameIntervalStats()
        XCTAssertEqual(stats.meanMs, 0)
        stats.add(11.1)
        stats.add(22.2)
        XCTAssertEqual(stats.maxMs, 22.2)
        XCTAssertEqual(stats.meanMs, 16.65, accuracy: 1e-9)
    }

    // MARK: - Gate

    func testFirstFrameOpensFileOneAndKeepsRecording() {
        var gate = FrameCSVGate()
        XCTAssertEqual(gate.next(depthOff), .record(segment: 1, startsNewFile: true))
        XCTAssertEqual(gate.next(depthOff), .record(segment: 1, startsNewFile: false))
        XCTAssertEqual(gate.segmentConditions, depthOff)
    }

    func testChangeWaitsForSettleFramesThenOpensNextFile() {
        var gate = FrameCSVGate(settleFrames: 3)
        _ = gate.next(depthOff)
        XCTAssertEqual(gate.next(depthOn), .skip)
        XCTAssertEqual(gate.next(depthOn), .skip)
        XCTAssertEqual(gate.next(depthOn), .record(segment: 2, startsNewFile: true))
        XCTAssertEqual(gate.next(depthOn), .record(segment: 2, startsNewFile: false))
    }

    func testChangingAgainRestartsTheSettleCount() {
        // Quality slider drag: every frame differs, so no file opens until it stops.
        var gate = FrameCSVGate(settleFrames: 2)
        _ = gate.next(depthOff)
        XCTAssertEqual(gate.next(FrameRunConditions(isDepthPassEnabled: false, renderQuality: 0.3)), .skip)
        XCTAssertEqual(gate.next(FrameRunConditions(isDepthPassEnabled: false, renderQuality: 0.4)), .skip)
        XCTAssertEqual(gate.next(FrameRunConditions(isDepthPassEnabled: false, renderQuality: 0.4)),
                       .record(segment: 2, startsNewFile: true))
    }

    func testReturningToTheOpenConditionsContinuesTheSameFile() {
        var gate = FrameCSVGate(settleFrames: 3)
        _ = gate.next(depthOff)
        XCTAssertEqual(gate.next(depthOn), .skip)
        XCTAssertEqual(gate.next(depthOff), .record(segment: 1, startsNewFile: false))
        // The settle count starts over.
        XCTAssertEqual(gate.next(depthOn), .skip)
        XCTAssertEqual(gate.next(depthOn), .skip)
        XCTAssertEqual(gate.next(depthOn), .record(segment: 2, startsNewFile: true))
    }

    func testFramesPerFileStopsTheFileUntilConditionsChange() {
        var gate = FrameCSVGate(settleFrames: 1, framesPerFile: 2)
        XCTAssertEqual(gate.next(depthOff), .record(segment: 1, startsNewFile: true))
        XCTAssertEqual(gate.next(depthOff), .record(segment: 1, startsNewFile: false))
        XCTAssertEqual(gate.next(depthOff), .skip)
        XCTAssertEqual(gate.next(depthOn), .record(segment: 2, startsNewFile: true))
        XCTAssertEqual(gate.next(depthOn), .record(segment: 2, startsNewFile: false))
        XCTAssertEqual(gate.next(depthOn), .skip)
    }

    func testZeroFramesPerFileMeansNoLimit() {
        XCTAssertNil(FrameCSVGate(framesPerFile: 0).framesPerFile)
    }

    func testRenderQualityIsComparedAtHeaderResolution() {
        XCTAssertEqual(FrameRunConditions(isDepthPassEnabled: false, renderQuality: 0.5001),
                       FrameRunConditions(isDepthPassEnabled: false, renderQuality: 0.4999))
        XCTAssertNotEqual(FrameRunConditions(isDepthPassEnabled: false, renderQuality: 0.5),
                          FrameRunConditions(isDepthPassEnabled: false, renderQuality: 0.51))
    }
}
