import Metal
import XCTest
@testable import SplatCore

/// Render quality options (issue #88): each one changes the image only while it is on.
final class QualityTests: XCTestCase {
    /// One pixel at 1 m with the 32 px focal length of `renderOriginView`.
    private static let pixelM: Float = 1.0 / 32
    /// From a pixel corner (between four pixel centers) to a pixel center.
    private static let subpixelOffsets: [Float] = [0, 0.25, 0.5]
    /// A splat 0.13 px wide (one sigma) at 1 m.
    private static let subpixelScale: Float = 0.004

    /// T2: a splat smaller than a pixel. Without the filter, how much of it shows depends on where it falls between pixel
    /// centers (here from nothing to a full sample), which flickers as it moves. With the filter much less.
    func testMipFilterSteadiesASubpixelSplatAsItMoves() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal is not available") }
        func totals(isFiltered: Bool) throws -> [Float] {
            try Self.subpixelOffsets.map { offset in
                let renderer = try makeOneSplatRenderer(device: device, scale: Self.subpixelScale, offset: offset * Self.pixelM)
                renderer.quality = isFiltered ? .mipFilter : []
                return alphas(try renderOriginView(renderer, device: device).color).reduce(0, +)
            }
        }
        func spread(_ values: [Float]) -> Float { ((values.max() ?? 0) - (values.min() ?? 0)) / (values.max() ?? 1) }
        let plain = try totals(isFiltered: false)
        let filtered = try totals(isFiltered: true)
        XCTAssertGreaterThan(spread(plain), 0.9, "\(plain)")
        XCTAssertLessThan(spread(filtered), spread(plain) * 0.6, "\(filtered)")
        // The filter keeps the splat's integral, alpha * 2 pi sigma^2 (sigma = scale * focal length / distance).
        let sigmaPx = Self.subpixelScale / Self.pixelM
        let integral = Float(128) / 255 * 2 * .pi * sigmaPx * sigmaPx
        for total in filtered { XCTAssertEqual(total, integral, accuracy: integral * 0.5) }
    }

    /// T2: a splat several pixels wide hardly changes.
    func testMipFilterLeavesALargeSplatAlmostAsItIs() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal is not available") }
        let renderer = try makeOneSplatRenderer(device: device, scale: 0.1)
        let plain = alphas(try renderOriginView(renderer, device: device).color)
        renderer.quality = .mipFilter
        let filtered = alphas(try renderOriginView(renderer, device: device).color)
        let largestChange = zip(plain, filtered).map { abs($0 - $1) }.max() ?? 0
        XCTAssertGreaterThan(largestChange, 0, "the filter is on")
        XCTAssertLessThan(largestChange, 0.01)
    }

    /// T1: in the middle of the image the plane facing the eye is the image plane, so the splat looks the same.
    func testTangentPlaneMatchesThePlainProjectionInTheMiddle() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal is not available") }
        let renderer = try makeOneSplatRenderer(device: device, scale: 0.1)
        let plain = alphas(try renderOriginView(renderer, device: device).color)
        renderer.quality = .tangentPlane
        let tangent = alphas(try renderOriginView(renderer, device: device).color)
        XCTAssertNil(renderer.qualityFailure)
        XCTAssertGreaterThan(tangent.max() ?? 0, 0.4, "drawn")
        XCTAssertLessThan(zip(plain, tangent).map { abs($0 - $1) }.max() ?? 1, 0.005)
    }

    /// T1: off to the side (here 22 degrees) the two projections differ, but the splat stays about as large.
    func testTangentPlaneDiffersOffToTheSide() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal is not available") }
        let renderer = try makeOneSplatRenderer(device: device, scale: 0.05, offset: 0.4)
        let plain = alphas(try renderOriginView(renderer, device: device).color)
        renderer.quality = .tangentPlane
        let tangent = alphas(try renderOriginView(renderer, device: device).color)
        XCTAssertGreaterThan(zip(plain, tangent).map { abs($0 - $1) }.max() ?? 0, 0.005)
        XCTAssertEqual(tangent.reduce(0, +), plain.reduce(0, +), accuracy: plain.reduce(0, +) * 0.3)
    }

    /// Turning every option off again gives the plain image back, bit for bit.
    func testOffAgainIsThePlainImage() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal is not available") }
        let renderer = try makeOneSplatRenderer(device: device, scale: 0.01)
        let plain = try renderOriginView(renderer, device: device)
        renderer.quality = [.mipFilter, .tangentPlane]
        _ = try renderOriginView(renderer, device: device)
        renderer.quality = []
        let again = try renderOriginView(renderer, device: device)
        XCTAssertEqual(again.color, plain.color)
        XCTAssertEqual(again.depth, plain.depth)
    }

    /// Issue #94: a combination whose pipelines failed to build is drawn with the plain ones and says so every time it is
    /// drawn, also when it is chosen again after another combination (the cache then returns the plain pipelines).
    func testFailedQualityIsReportedEveryTimeItIsDrawn() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal is not available") }
        let renderer = try makeOneSplatRenderer(device: device, scale: 0.1)
        let build = renderer.makeQualityPipelines
        renderer.makeQualityPipelines = { quality, stencilFormat in
            if quality.contains(.mipFilter) { throw SplatRenderer.RendererError.allocationFailed }
            return try build(quality, stencilFormat)
        }
        let plain = try renderOriginView(renderer, device: device)
        XCTAssertEqual(renderer.appliedQuality, [])
        XCTAssertNil(renderer.qualityFailure)

        renderer.quality = .mipFilter
        let failed = try renderOriginView(renderer, device: device)
        XCTAssertEqual(failed.color, plain.color, "drawn with the plain pipelines")
        XCTAssertEqual(renderer.appliedQuality, [])
        XCTAssertNotNil(renderer.qualityFailure)

        renderer.quality = .tangentPlane
        _ = try renderOriginView(renderer, device: device)
        XCTAssertEqual(renderer.appliedQuality, .tangentPlane)
        XCTAssertNil(renderer.qualityFailure)

        renderer.quality = .mipFilter
        _ = try renderOriginView(renderer, device: device)
        XCTAssertEqual(renderer.appliedQuality, [], "from the cache")
        XCTAssertNotNil(renderer.qualityFailure, "from the cache")
    }

    /// Issue #94: the applied options belong to one frame. A frame whose splats are not drawn has none to report.
    func testAppliedQualityStartsOverWithEachFrame() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal is not available") }
        let renderer = try makeOneSplatRenderer(device: device, scale: 0.1)
        renderer.quality = .mipFilter
        _ = try renderOriginView(renderer, device: device)
        XCTAssertEqual(renderer.appliedQuality, .mipFilter)
        let commandBuffer = try XCTUnwrap(device.makeCommandQueue()?.makeCommandBuffer())
        _ = renderer.prepareFrame(commandBuffer: commandBuffer, eyeWorld: SIMD3(0, 0, 1))
        commandBuffer.commit()
        XCTAssertNil(renderer.appliedQuality)
    }
}

// MARK: - Helpers

/// One splat at (offset, offset, 0), half transparent, seen from 1 m by `renderOriginView` (32 px focal length). At 0
/// it falls on the corner between four pixel centers.
private func makeOneSplatRenderer(device: MTLDevice, scale: Float, offset: Float = 0) throws -> SplatRenderer {
    let renderer = try SplatRenderer(device: device, configuration: .init(colorFormat: .rgba16Float,
                                                                          depthFormat: .depth32Float, viewCount: 1))
    renderer.colorMode = .gamma
    let asset = try SplatvAsset(data: makeSplatv([TestSplat(p: SIMD3(offset, offset, 0), alpha: 128, scale: scale,
                                                            rgb: SIMD3(200, 120, 60))]), name: "one")
    try renderer.setObjects([SplatObject(asset: asset)])
    return renderer
}

/// The alpha channel of RGBA16F color bits.
private func alphas(_ color: [UInt16]) -> [Float] {
    stride(from: 3, to: color.count, by: 4).map { Float(Float16(bitPattern: color[$0])) }
}
