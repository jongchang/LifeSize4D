import Metal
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
    var scale: Float = 0.01
    var rgb: SIMD3<UInt8> = SIMD3(255, 255, 255)
    var rotation = SIMD4<Float>(1, 0, 0, 0) // (w, x, y, z)
}

func half(_ v: Float) -> UInt32 { UInt32(Float16(v).bitPattern) }
func pack(_ a: Float, _ b: Float) -> UInt32 { half(a) | (half(b) << 16) }

func makeSplatv(_ splats: [TestSplat], padding: Int = 0) -> Data {
    var words: [UInt32] = []
    for s in splats {
        var w = [UInt32](repeating: 0, count: 16)
        w[0] = s.p.x.bitPattern; w[1] = s.p.y.bitPattern; w[2] = s.p.z.bitPattern
        w[3] = pack(s.rotation.x, s.rotation.y); w[4] = pack(s.rotation.z, s.rotation.w)
        w[5] = pack(s.scale, s.scale); w[6] = pack(s.scale, 0)
        w[7] = UInt32(s.rgb.x) | (UInt32(s.rgb.y) << 8) | (UInt32(s.rgb.z) << 16) | (UInt32(s.alpha) << 24)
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

    func testObjectUniformsLayoutIsUnchanged() {
        // Must match struct ObjectUniforms in SplatShaders.metal: the color fields reuse the old padding.
        XCTAssertEqual(MemoryLayout<ObjectUniforms>.stride, 96)
        XCTAssertEqual(MemoryLayout<ObjectUniforms>.offset(of: \ObjectUniforms.flags), 80)
        XCTAssertEqual(MemoryLayout<ObjectUniforms>.offset(of: \ObjectUniforms.exposure), 84)
        XCTAssertEqual(MemoryLayout<ObjectUniforms>.offset(of: \ObjectUniforms.temperature), 88)
        XCTAssertEqual(MemoryLayout<ObjectUniforms>.offset(of: \ObjectUniforms.saturation), 92)
    }

    func testColorAdjustmentReference() {
        let c = SIMD3<Float>(0.6, 0.4, 0.2)
        XCTAssertTrue(ColorAdjustment.neutral.isNeutral)
        XCTAssertEqual(ColorAdjustment.neutral.apply(to: c), c)
        XCTAssertFalse(ColorAdjustment(exposure: 0.5).isNeutral)
        XCTAssertEqual(ColorAdjustment(exposure: 0.5).apply(to: c), c * 0.5)
        let warm = ColorAdjustment(temperature: 1).apply(to: c)       // R x 2^0.5, B x 2^-0.5, G unchanged
        XCTAssertEqual(warm.x, 0.6 * sqrt(2), accuracy: 1e-6)
        XCTAssertEqual(warm.y, 0.4, accuracy: 1e-6)
        XCTAssertEqual(warm.z, 0.2 / sqrt(2), accuracy: 1e-6)
        let gray = ColorAdjustment(saturation: 0).apply(to: c)
        let luma = simd_dot(c, ColorAdjustment.lumaWeights)
        XCTAssertEqual(simd_distance(gray, SIMD3(repeating: luma)), 0, accuracy: 1e-6)
        let clamped = ColorAdjustment(exposure: 4, saturation: 2).apply(to: c)
        XCTAssertEqual(clamped, simd_clamp(clamped, SIMD3(repeating: 0), SIMD3(repeating: 1)))
        XCTAssertEqual(clamped.x, 1)
    }

    /// One splat rendered by the real shader: the adjustment changes rgb / a exactly as the CPU reference and
    /// leaves alpha and depth bit-identical.
    func testColorAdjustmentChangesColorButNotAlphaOrDepth() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal is not available") }
        let rgb8 = SIMD3<UInt8>(200, 120, 60)
        let asset = try SplatvAsset(data: makeSplatv([TestSplat(p: .zero, alpha: 200, scale: 0.1, rgb: rgb8)]),
                                    name: "one")
        let renderer = try SplatRenderer(device: device, configuration: .init(colorFormat: .rgba16Float,
                                                                              depthFormat: .depth32Float, viewCount: 1))
        renderer.colorMode = .gamma                    // file values as they are, so rgb / a == file color / 255
        try renderer.setObjects([SplatObject(asset: asset)])
        let base = try renderCenterPixel(renderer, device: device)
        let fileColor = SIMD3<Float>(rgb8) / 255
        XCTAssertGreaterThan(base.alpha, 0.5)
        XCTAssertEqual(simd_distance(base.rgb / base.alpha, fileColor), 0, accuracy: 2e-3)

        for adjustment in [ColorAdjustment(exposure: 0.8, temperature: 0.6, saturation: 0.5),   // no clamping
                           ColorAdjustment(exposure: 4, temperature: -1, saturation: 1.5)] {    // clamps to [0, 1]
            renderer.updateObject(0, colorAdjustment: adjustment)
            let adjusted = try renderCenterPixel(renderer, device: device)
            XCTAssertEqual(adjusted.alpha, base.alpha, "alpha must not change")
            XCTAssertEqual(adjusted.depth, base.depth, "depth must not change")
            let expected = adjustment.apply(to: fileColor)
            XCTAssertEqual(simd_distance(adjusted.rgb / adjusted.alpha, expected), 0, accuracy: 2e-3,
                           "\(adjustment)")
        }
        renderer.updateObject(0, colorAdjustment: .neutral)
        let neutral = try renderCenterPixel(renderer, device: device)
        XCTAssertEqual(neutral.rgb, base.rgb, "neutral must be bit-identical")
        XCTAssertEqual(neutral.alpha, base.alpha)
    }

    // MARK: - Translucent layer (issue #9)

    func testPartitionMovesTheLayerToTheEndKeepingTheOrder() {
        var indices: [UInt32] = [7, 0, 5, 1, 6, 2]     // back to front; 5..<8 is the translucent object
        var scratch = [UInt32](repeating: 0, count: indices.count)
        let frontCount = indices.withUnsafeMutableBufferPointer { list in
            scratch.withUnsafeMutableBufferPointer { buffer in
                SplatRenderer.partition(list.baseAddress!, count: list.count, layerRanges: [5..<8],
                                        scratch: buffer.baseAddress!)
            }
        }
        XCTAssertEqual(frontCount, 3)
        XCTAssertEqual(indices, [0, 1, 2, 7, 5, 6])
    }

    /// Opacity 0 hides an object: it is not sorted or drawn, and the pixel is bit-identical to rendering without it.
    func testHiddenObjectChangesNothing() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal is not available") }
        let asset = try oneSplatAsset(rgb: SIMD3(200, 120, 60))
        let renderer = try makeTestRenderer(device: device)
        try renderer.setObjects([SplatObject(asset: asset)])
        let single = try renderCenterPixel(renderer, device: device)
        try renderer.setObjects([SplatObject(asset: asset),
                                 SplatObject(asset: asset, model: SplatMath.translation(SIMD3(0, 0, 0.3)), opacity: 0)])
        let withHidden = try renderCenterPixel(renderer, device: device)
        XCTAssertEqual(withHidden.drawCount, single.drawCount)
        XCTAssertEqual(withHidden.rgb, single.rgb)
        XCTAssertEqual(withHidden.alpha, single.alpha)
        XCTAssertEqual(withHidden.depth, single.depth)
    }

    /// A translucent object is the object composited at its opacity: premultiplied rgb and alpha scaled, no depth.
    func testTranslucentObjectIsCompositedAtItsOpacity() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal is not available") }
        let renderer = try makeTestRenderer(device: device)
        try renderer.setObjects([SplatObject(asset: try oneSplatAsset(rgb: SIMD3(200, 120, 60)))])
        let solid = try renderCenterPixel(renderer, device: device)
        renderer.updateObject(0, opacity: PlacementComparison.ghostOpacity)
        let ghost = try renderCenterPixel(renderer, device: device)
        let opacity = PlacementComparison.ghostOpacity
        XCTAssertGreaterThan(solid.alpha, 0.5)
        XCTAssertEqual(ghost.alpha, opacity * solid.alpha, accuracy: 2e-3)
        XCTAssertEqual(simd_distance(ghost.rgb, opacity * solid.rgb), 0, accuracy: 2e-3)
        XCTAssertGreaterThan(solid.depth, 0)
        XCTAssertEqual(ghost.depth, 0, "the translucent layer never writes depth")
    }

    /// Two objects on one line of sight. The translucent layer lies under the other object: right when the ghost is
    /// behind it, and also what happens when the ghost is in front (the known limit: the layer is drawn first).
    func testTranslucentLayerLiesUnderTheOtherObjects() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal is not available") }
        let renderer = try makeTestRenderer(device: device)
        let opaqueAsset = try oneSplatAsset(rgb: SIMD3(220, 40, 40))
        let ghostAsset = try oneSplatAsset(rgb: SIMD3(40, 60, 220))
        let opacity = PlacementComparison.ghostOpacity
        try renderer.setObjects([SplatObject(asset: opaqueAsset)])
        let opaque = try renderCenterPixel(renderer, device: device)
        for ghostZ: Float in [-0.3, 0.3] {                // behind, in front (the eye is at z = 1)
            let ghostModel = SplatMath.translation(SIMD3(0, 0, ghostZ))
            try renderer.setObjects([SplatObject(asset: ghostAsset, model: ghostModel)])
            let ghostAlone = try renderCenterPixel(renderer, device: device)
            try renderer.setObjects([SplatObject(asset: opaqueAsset),
                                     SplatObject(asset: ghostAsset, model: ghostModel, opacity: opacity)])
            let both = try renderCenterPixel(renderer, device: device)
            // opaque over (opacity x ghost), premultiplied.
            let expectedRGB = opaque.rgb + (1 - opaque.alpha) * opacity * ghostAlone.rgb
            let expectedAlpha = opaque.alpha + (1 - opaque.alpha) * opacity * ghostAlone.alpha
            XCTAssertEqual(simd_distance(both.rgb, expectedRGB), 0, accuracy: 3e-3, "ghost z \(ghostZ)")
            XCTAssertEqual(both.alpha, expectedAlpha, accuracy: 3e-3, "ghost z \(ghostZ)")
            XCTAssertEqual(both.depth, opaque.depth, "only the opaque object writes depth")
            XCTAssertEqual(both.drawCount, 2)
        }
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

// MARK: - GPU helpers

private let testImageSize = 32

/// Renderer for the 32x32 single-view tests, blending the file's sRGB values as they are (gamma mode).
private func makeTestRenderer(device: MTLDevice) throws -> SplatRenderer {
    let renderer = try SplatRenderer(device: device, configuration: .init(colorFormat: .rgba16Float,
                                                                          depthFormat: .depth32Float, viewCount: 1))
    renderer.colorMode = .gamma
    return renderer
}

/// One splat at the origin, alpha 200 / 255, 0.1 units wide.
private func oneSplatAsset(rgb: SIMD3<UInt8>) throws -> SplatvAsset {
    try SplatvAsset(data: makeSplatv([TestSplat(p: .zero, alpha: 200, scale: 0.1, rgb: rgb)]), name: "one")
}

/// Renders the renderer's objects into a 32x32 view looking at the origin from 1 m along +z and returns the
/// center pixel (premultiplied rgb in the blend space, alpha), its depth (depth pass on) and the splats drawn.
/// Same order as the app: translucent layer, then the other splats.
private func renderCenterPixel(_ renderer: SplatRenderer, device: MTLDevice) throws
    -> (rgb: SIMD3<Float>, alpha: Float, depth: Float, drawCount: Int) {
    let size = testImageSize
    func target(_ format: MTLPixelFormat) throws -> MTLTexture {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: size, height: size, mipmapped: false)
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
    let sizePx = SIMD2<Float>(Float(size), Float(size))
    encoder.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(size), height: Double(size), znear: 0, zfar: 1))
    renderer.updateViews([ViewUniforms(viewMatrix: SplatMath.lookAt(eye: eye, target: .zero),
                                       projectionMatrix: SplatMath.reverseZProjection(focalPx: sizePx, sizePx: sizePx),
                                       viewportSize: sizePx)], frame: frame)
    renderer.encodeTranslucentLayer(encoder: encoder, frame: frame)
    renderer.encodeDraw(encoder: encoder, frame: frame, writeDepth: true)
    encoder.endEncoding()
    commandBuffer.commit()
    commandBuffer.waitUntilCompleted()
    if let error = commandBuffer.error { throw error }

    let center = MTLRegionMake2D(size / 2, size / 2, 1, 1)
    var half = [UInt16](repeating: 0, count: 4)
    half.withUnsafeMutableBytes { color.getBytes($0.baseAddress!, bytesPerRow: 8, from: center, mipmapLevel: 0) }
    var depthValue: Float = 0
    withUnsafeMutableBytes(of: &depthValue) { depth.getBytes($0.baseAddress!, bytesPerRow: 4, from: center, mipmapLevel: 0) }
    let rgba = half.map { Float(Float16(bitPattern: $0)) }
    return (SIMD3(rgba[0], rgba[1], rgba[2]), rgba[3], depthValue, frame.drawCount)
}
