import Metal
import XCTest
import simd
@testable import SplatCore

/// Depth pass culling (issue #5): the culled depth pipeline drops splats the depth test would drop anyway and shrinks
/// the quads of the others, so it writes the same depth while the color pass is untouched.
final class DepthCullTests: XCTestCase {
    private static let threshold: Float = 0.35

    func testQuadRadiusCoversTheKeptDisc() throws {
        XCTAssertNil(SplatRenderer.depthCullQuadRadius(alpha: 0.34, threshold: Self.threshold), "nothing is kept")
        for alpha: Float in [0.35, 0.5, 0.78, 1] {
            let radius = try XCTUnwrap(SplatRenderer.depthCullQuadRadius(alpha: alpha, threshold: Self.threshold))
            // Without the margin the radius is where B = exp(-r^2) alpha falls to the threshold: kept pixels lie inside.
            let edge = radius - SplatRenderer.depthCullMargin
            XCTAssertEqual(exp(-edge * edge) * alpha, Self.threshold, accuracy: 1e-5, "alpha \(alpha)")
            XCTAssertLessThan(radius, SplatRenderer.plainQuadRadius)
        }
        XCTAssertEqual(SplatRenderer.depthCullQuadRadius(alpha: 1, threshold: 0.001), SplatRenderer.plainQuadRadius,
                       "never larger than the plain quad")
    }

    /// One splat the depth pass keeps: same color bits, same depth value, the same pixels up to rounding at the threshold.
    func testCulledDepthMatchesThePlainDepthPass() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal is not available") }
        let renderer = try makeRenderer(device: device, alpha: 200)
        let plain = try renderOriginView(renderer, device: device)
        renderer.isDepthCullEnabled = true
        let culled = try renderOriginView(renderer, device: device)

        XCTAssertEqual(culled.color, plain.color, "the color pass must not change")
        let plainWritten = plain.depth.filter { $0 > 0 }
        let culledWritten = culled.depth.filter { $0 > 0 }
        XCTAssertGreaterThan(plainWritten.count, 50)
        XCTAssertLessThanOrEqual(abs(culledWritten.count - plainWritten.count), 2, "only threshold rounding may differ")
        XCTAssertEqual(Set(culledWritten), Set(plainWritten), "one splat: the same depth value wherever it is written")
    }

    /// A splat below the depth threshold writes no depth either way; the culled pipeline skips it.
    func testSplatBelowTheThresholdWritesNoDepthEitherWay() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal is not available") }
        let renderer = try makeRenderer(device: device, alpha: 60)      // 60 / 255 = 0.24 < 0.35
        let plain = try renderOriginView(renderer, device: device)
        renderer.isDepthCullEnabled = true
        let culled = try renderOriginView(renderer, device: device)
        XCTAssertEqual(culled.color, plain.color)
        XCTAssertTrue(plain.color.contains { $0 > 0 }, "the splat is visible")
        XCTAssertFalse(plain.depth.contains { $0 > 0 })
        XCTAssertFalse(culled.depth.contains { $0 > 0 })
    }
}

// MARK: - GPU helpers

private let imageSize = 32

/// One splat at the origin, 0.1 units wide, `alpha` / 255.
private func makeRenderer(device: MTLDevice, alpha: UInt8) throws -> SplatRenderer {
    let renderer = try SplatRenderer(device: device, configuration: .init(colorFormat: .rgba16Float,
                                                                          depthFormat: .depth32Float, viewCount: 1))
    renderer.colorMode = .gamma
    let asset = try SplatvAsset(data: makeSplatv([TestSplat(p: .zero, alpha: alpha, scale: 0.1,
                                                            rgb: SIMD3(200, 120, 60))]), name: "one")
    try renderer.setObjects([SplatObject(asset: asset)])
    return renderer
}

/// Renders a 32x32 view of the origin from 1 m along +z with the depth pass on and returns all color bits (RGBA16F)
/// and depth values. `drawFirst` and `drawLast` encode into the same pass before and after the splats.
func renderOriginView(_ renderer: SplatRenderer, device: MTLDevice,
                      drawFirst: (MTLRenderCommandEncoder) -> Void = { _ in },
                      drawLast: (MTLRenderCommandEncoder) -> Void = { _ in }) throws -> (color: [UInt16], depth: [Float]) {
    func target(_ format: MTLPixelFormat) throws -> MTLTexture {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: imageSize, height: imageSize,
                                                         mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: d) else { throw SplatRenderer.RendererError.allocationFailed }
        return texture
    }
    let color = try target(.rgba16Float)
    let depth = try target(.depth32Float)
    guard let queue = device.makeCommandQueue(), let commandBuffer = queue.makeCommandBuffer() else {
        throw SplatRenderer.RendererError.allocationFailed
    }
    let eye = SIMD3<Float>(0, 0, 1)
    guard let frame = renderer.prepareFrame(commandBuffer: commandBuffer, eyeWorld: eye) else {
        throw SplatRenderer.RendererError.allocationFailed
    }
    let pass = MTLRenderPassDescriptor()
    pass.colorAttachments[0].texture = color
    pass.colorAttachments[0].loadAction = .clear
    pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
    pass.colorAttachments[0].storeAction = .store
    pass.depthAttachment.texture = depth
    pass.depthAttachment.loadAction = .clear
    pass.depthAttachment.clearDepth = 0
    pass.depthAttachment.storeAction = .store
    guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else {
        throw SplatRenderer.RendererError.allocationFailed
    }
    let sizePx = SIMD2<Float>(Float(imageSize), Float(imageSize))
    encoder.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(imageSize), height: Double(imageSize),
                                    znear: 0, zfar: 1))
    renderer.updateViews([ViewUniforms(viewMatrix: SplatMath.lookAt(eye: eye, target: .zero),
                                       projectionMatrix: SplatMath.reverseZProjection(focalPx: sizePx, sizePx: sizePx),
                                       viewportSize: sizePx)], frame: frame)
    drawFirst(encoder)
    renderer.encodeDraw(encoder: encoder, frame: frame, writeDepth: true)
    drawLast(encoder)
    encoder.endEncoding()
    commandBuffer.commit()
    commandBuffer.waitUntilCompleted()
    if let error = commandBuffer.error { throw error }

    let region = MTLRegionMake2D(0, 0, imageSize, imageSize)
    var colorBits = [UInt16](repeating: 0, count: imageSize * imageSize * 4)
    colorBits.withUnsafeMutableBytes { color.getBytes($0.baseAddress!, bytesPerRow: imageSize * 8, from: region, mipmapLevel: 0) }
    var depthValues = [Float](repeating: 0, count: imageSize * imageSize)
    depthValues.withUnsafeMutableBytes { depth.getBytes($0.baseAddress!, bytesPerRow: imageSize * 4, from: region, mipmapLevel: 0) }
    return (colorBits, depthValues)
}
