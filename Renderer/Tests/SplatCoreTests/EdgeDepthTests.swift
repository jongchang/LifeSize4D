import Metal
import XCTest
import simd
@testable import SplatCore

/// Edge depth (issue #50): with it on, every pixel whose final alpha is above 1/255 has depth > 0. Pixels that already
/// had depth (room mesh, splat depth pass) keep it, the others get the view depth of their object's centroid, and the
/// color is untouched.
final class EdgeDepthTests: XCTestCase {
    private static let threshold = SplatRenderer.edgeDepthAlphaThreshold
    /// SplatMath.reverseZProjection: depth = near / view distance, near = 0.1. The eye is at z = 1 looking at -z.
    private static func depth(atViewDistance distance: Float) -> Float { 0.1 / distance }

    func testSupportedOnAppleSilicon() throws {
        let device = try metalDevice()
        try XCTSkipUnless(device.supportsFamily(.apple7), "edge depth needs an Apple GPU")
        let renderer = try makeRenderer(device: device, objects: [])
        XCTAssertTrue(renderer.isEdgeDepthSupported, renderer.edgeDepthUnsupportedReason ?? "")
    }

    /// The bug: a faint splat (alpha 60 / 255 < 0.35) leaves color with depth 0. With edge depth every colored pixel
    /// gets the centroid depth, nothing else gets depth, and the color bits stay the same.
    func testFaintSplatGetsItsCentroidDepth() throws {
        let scene = try EdgeDepthScene(objects: [.init(splats: [TestSplat(p: .zero, alpha: 60, scale: 0.1)])])
        let off = try scene.render(isEdgeDepthEnabled: false)
        XCTAssertGreaterThan(off.coloredCount, 20, "the splat is visible")
        XCTAssertFalse(off.depth.contains { $0 > 0 }, "below the depth threshold: no depth without edge depth")

        let on = try scene.render(isEdgeDepthEnabled: true)
        XCTAssertEqual(on.color, off.color, "edge depth writes no color")
        for i in on.depth.indices {
            if on.alpha(i) > Self.threshold {
                XCTAssertEqual(on.depth[i], Self.depth(atViewDistance: 1), accuracy: 1e-6, "pixel \(i)")
            } else {
                XCTAssertEqual(on.depth[i], 0, "pixel \(i): no color, no depth")
            }
        }
    }

    /// An opaque core over a faint, larger splat behind it: the depth pass writes the core, edge depth fills only the
    /// rest of the colored pixels and leaves the core's depth exactly as it was.
    func testExistingSplatDepthIsKept() throws {
        let scene = try EdgeDepthScene(objects: [.init(splats: [
            TestSplat(p: SIMD3(0, 0, -0.3), alpha: 40, scale: 0.15),
            TestSplat(p: .zero, alpha: 230, scale: 0.05),
        ])])
        let off = try scene.render(isEdgeDepthEnabled: false)
        let on = try scene.render(isEdgeDepthEnabled: true)
        XCTAssertEqual(on.color, off.color)
        var filled = 0
        for i in on.depth.indices {
            if off.depth[i] > 0 {
                XCTAssertEqual(on.depth[i], off.depth[i], "pixel \(i): depth from the depth pass must not change")
            } else if on.alpha(i) > Self.threshold {
                XCTAssertGreaterThan(on.depth[i], 0, "pixel \(i)")
                filled += 1
            }
        }
        XCTAssertGreaterThan(off.depth.filter { $0 > 0 }.count, 10, "the core writes depth")
        XCTAssertGreaterThan(filled, 20, "the faint rim is filled")
    }

    /// With the splat depth pass off, edge depth covers every colored pixel at the centroid depth.
    func testWithoutDepthPassEveryColoredPixelGetsTheCentroidDepth() throws {
        let scene = try EdgeDepthScene(objects: [.init(splats: [TestSplat(p: .zero, alpha: 230, scale: 0.08)])])
        let on = try scene.render(isEdgeDepthEnabled: true, writeDepth: false)
        XCTAssertGreaterThan(on.coloredCount, 20)
        for i in on.depth.indices where on.alpha(i) > Self.threshold {
            XCTAssertEqual(on.depth[i], Self.depth(atViewDistance: 1), accuracy: 1e-6, "pixel \(i)")
        }
    }

    /// The translucent ghost layer (issue #9) never writes depth. Its pixels get the ghost's centroid depth, the placed
    /// object's rim gets the placed object's.
    func testGhostPixelsGetTheGhostDepth() throws {
        let ghostOffset = SIMD3<Float>(0.25, 0, -0.5)
        let objects: [EdgeDepthScene.Object] = [
            .init(splats: [TestSplat(p: .zero, alpha: 230, scale: 0.06)]),
            .init(splats: [TestSplat(p: .zero, alpha: 230, scale: 0.06)], offset: ghostOffset, opacity: 0.3),
        ]
        let scene = try EdgeDepthScene(objects: objects)
        let placedOnly = try scene.render(isEdgeDepthEnabled: false, opacities: [1, 0])
        let ghostOnly = try scene.render(isEdgeDepthEnabled: false, opacities: [0, 0.3])
        let off = try scene.render(isEdgeDepthEnabled: false)
        let on = try scene.render(isEdgeDepthEnabled: true)
        XCTAssertEqual(on.color, off.color)

        var ghostPixels = 0, rimPixels = 0
        for i in on.depth.indices where off.depth[i] == 0 {
            let isPlaced = placedOnly.alpha(i) > Self.threshold
            let isGhost = ghostOnly.alpha(i) > Self.threshold
            if isGhost && !isPlaced {
                XCTAssertEqual(on.depth[i], Self.depth(atViewDistance: 1 - ghostOffset.z), accuracy: 1e-6, "pixel \(i)")
                ghostPixels += 1
            } else if isPlaced && !isGhost {
                XCTAssertEqual(on.depth[i], Self.depth(atViewDistance: 1), accuracy: 1e-6, "pixel \(i)")
                rimPixels += 1
            }
        }
        XCTAssertGreaterThan(ghostPixels, 20)
        XCTAssertGreaterThan(rimPixels, 20)
    }

    /// A room-mesh stand-in (a wall behind the left half of a faint splat) keeps its depth; only the colored pixels in
    /// front of nothing are filled.
    func testRoomMeshDepthIsKept() throws {
        let scene = try EdgeDepthScene(objects: [.init(splats: [TestSplat(p: .zero, alpha: 60, scale: 0.1)])],
                                       wall: (min: SIMD3(-1, -1, -0.6), max: SIMD3(0, 1, -0.5)))
        let off = try scene.render(isEdgeDepthEnabled: false)
        let on = try scene.render(isEdgeDepthEnabled: true)
        XCTAssertEqual(on.color, off.color)
        let wallDepth = Self.depth(atViewDistance: 1.5)
        var wallPixels = 0, filled = 0
        for i in on.depth.indices {
            if off.depth[i] > 0 {
                XCTAssertEqual(off.depth[i], wallDepth, accuracy: 1e-6, "only the wall writes depth here")
                XCTAssertEqual(on.depth[i], off.depth[i], "pixel \(i): the wall's depth must not change")
                wallPixels += 1
            } else if on.alpha(i) > Self.threshold {
                XCTAssertEqual(on.depth[i], Self.depth(atViewDistance: 1), accuracy: 1e-6, "pixel \(i)")
                filled += 1
            }
        }
        XCTAssertGreaterThan(wallPixels, 100)
        XCTAssertGreaterThan(filled, 10)
    }

    /// Off (the default) leaves the pass descriptor plain, so the output is the same as before edge depth existed.
    func testDisabledLeavesThePassPlain() throws {
        let device = try metalDevice()
        let renderer = try makeRenderer(device: device, objects: [SplatObject(asset: try makeAsset([TestSplat(p: .zero)]))])
        XCTAssertFalse(renderer.isEdgeDepthEnabled, "off by default")
        let commandBuffer = try XCTUnwrap(device.makeCommandQueue()?.makeCommandBuffer())
        var frame = try XCTUnwrap(renderer.prepareFrame(commandBuffer: commandBuffer, eyeWorld: SIMD3(0, 0, 1)))
        let pass = MTLRenderPassDescriptor()
        pass.depthAttachment.texture = try makeTarget(device: device, format: .depth32Float)
        renderer.configureEdgeDepth(pass: pass, frame: &frame)
        XCTAssertNil(pass.stencilAttachment.texture)
        XCTAssertFalse(frame.isEdgeDepthActive)
        XCTAssertEqual(renderer.edgeDepthUsage, SplatRenderer.EdgeDepthUsage(), "off is not counted as skipped")
        commandBuffer.commit()
    }

    /// An enabled, supported pass that cannot get its stencil draws plain and is counted with the reason, so the app
    /// log does not call it "on" (Codex review of PR #58). A failed stencil allocation cannot be forced on a Mac; a
    /// pass without a depth texture takes the same path.
    func testSkippedPassIsCountedWithItsReason() throws {
        let device = try metalDevice()
        let renderer = try makeRenderer(device: device, objects: [SplatObject(asset: try makeAsset([TestSplat(p: .zero)]))])
        renderer.isEdgeDepthEnabled = true
        let commandBuffer = try XCTUnwrap(device.makeCommandQueue()?.makeCommandBuffer())
        var frame = try XCTUnwrap(renderer.prepareFrame(commandBuffer: commandBuffer, eyeWorld: SIMD3(0, 0, 1)))

        let withoutDepth = MTLRenderPassDescriptor()
        renderer.configureEdgeDepth(pass: withoutDepth, frame: &frame)
        XCTAssertFalse(frame.isEdgeDepthActive)
        XCTAssertNil(withoutDepth.stencilAttachment.texture)

        let withDepth = MTLRenderPassDescriptor()
        withDepth.depthAttachment.texture = try makeTarget(device: device, format: .depth32Float)
        renderer.configureEdgeDepth(pass: withDepth, frame: &frame)
        XCTAssertTrue(frame.isEdgeDepthActive)

        var expected = SplatRenderer.EdgeDepthUsage()
        expected.activePasses = 1
        expected.skippedPasses = 1
        expected.lastSkipReason = .noDepthTexture
        XCTAssertEqual(renderer.takeEdgeDepthUsage(), expected)
        XCTAssertEqual(renderer.edgeDepthUsage, SplatRenderer.EdgeDepthUsage(), "taking the usage starts a new count")
        commandBuffer.commit()
    }
}

// MARK: - GPU helpers

private let imageSize = 64

private func metalDevice() throws -> MTLDevice {
    guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal is not available") }
    return device
}

private func makeAsset(_ splats: [TestSplat]) throws -> SplatvAsset {
    try SplatvAsset(data: makeSplatv(splats.map { var s = $0; s.rgb = SIMD3(200, 120, 60); return s }), name: "edge")
}

private func makeRenderer(device: MTLDevice, objects: [SplatObject]) throws -> SplatRenderer {
    let renderer = try SplatRenderer(device: device, configuration: .init(colorFormat: .rgba16Float,
                                                                          depthFormat: .depth32Float, viewCount: 1))
    renderer.colorMode = .gamma
    try renderer.setObjects(objects)
    return renderer
}

private func makeTarget(device: MTLDevice, format: MTLPixelFormat) throws -> MTLTexture {
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: imageSize, height: imageSize, mipmapped: false)
    d.usage = [.renderTarget, .shaderRead]
    d.storageMode = .shared
    guard let texture = device.makeTexture(descriptor: d) else { throw SplatRenderer.RendererError.allocationFailed }
    return texture
}

/// Splats seen from 1 m along +z (64 x 64, focal 64 px), optionally in front of a wall drawn as a depth-only occluder.
private struct EdgeDepthScene {
    struct Object {
        var splats: [TestSplat]
        var offset: SIMD3<Float> = .zero
        var opacity: Float = 1
    }

    struct Image {
        let color: [UInt16]
        let depth: [Float]
        func alpha(_ pixel: Int) -> Float { Float(Float16(bitPattern: color[pixel * 4 + 3])) }
        var coloredCount: Int { depth.indices.filter { alpha($0) > SplatRenderer.edgeDepthAlphaThreshold }.count }
    }

    let device: MTLDevice
    let renderer: SplatRenderer
    let extras: SceneExtrasRenderer
    let wall: OccluderMesh?
    let opacities: [Float]

    init(objects: [Object], wall: (min: SIMD3<Float>, max: SIMD3<Float>)? = nil) throws {
        device = try metalDevice()
        let splatObjects = try objects.map {
            SplatObject(asset: try makeAsset($0.splats), model: SplatMath.translation($0.offset), opacity: $0.opacity)
        }
        renderer = try makeRenderer(device: device, objects: splatObjects)
        try XCTSkipUnless(renderer.isEdgeDepthSupported, renderer.edgeDepthUnsupportedReason ?? "edge depth unsupported")
        extras = try SceneExtrasRenderer(splatRenderer: renderer)
        extras.occluderBiasM = 0
        let device = self.device
        self.wall = try wall.map { box in
            try XCTUnwrap(SceneExtrasRenderer.makeBox(device: device, min: box.min, max: box.max))
        }
        opacities = objects.map(\.opacity)
    }

    /// Renders in the app's order: occluders -> translucent layer -> splats -> edge depth.
    func render(isEdgeDepthEnabled: Bool, writeDepth: Bool = true, opacities: [Float]? = nil) throws -> Image {
        for (index, opacity) in (opacities ?? self.opacities).enumerated() {
            renderer.updateObject(index, opacity: opacity)
        }
        renderer.isEdgeDepthEnabled = isEdgeDepthEnabled
        let color = try makeTarget(device: device, format: .rgba16Float)
        let depth = try makeTarget(device: device, format: .depth32Float)
        guard let commandBuffer = device.makeCommandQueue()?.makeCommandBuffer() else {
            throw SplatRenderer.RendererError.allocationFailed
        }
        let eye = SIMD3<Float>(0, 0, 1)
        guard var frame = renderer.prepareFrame(commandBuffer: commandBuffer, eyeWorld: eye) else {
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
        renderer.configureEdgeDepth(pass: pass, frame: &frame)
        XCTAssertEqual(frame.isEdgeDepthActive, isEdgeDepthEnabled)
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else {
            throw SplatRenderer.RendererError.allocationFailed
        }
        let sizePx = SIMD2<Float>(Float(imageSize), Float(imageSize))
        encoder.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(imageSize), height: Double(imageSize),
                                        znear: 0, zfar: 1))
        renderer.updateViews([ViewUniforms(viewMatrix: SplatMath.lookAt(eye: eye, target: .zero),
                                           projectionMatrix: SplatMath.reverseZProjection(focalPx: sizePx, sizePx: sizePx),
                                           viewportSize: sizePx)], frame: frame)
        if let wall { extras.encodeOccluders([wall], encoder: encoder, frame: frame) }
        renderer.encodeTranslucentLayer(encoder: encoder, frame: frame)
        renderer.encodeDraw(encoder: encoder, frame: frame, writeDepth: writeDepth)
        renderer.encodeEdgeDepth(encoder: encoder, frame: frame)
        encoder.endEncoding()
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        if let error = commandBuffer.error { throw error }

        let region = MTLRegionMake2D(0, 0, imageSize, imageSize)
        var colorBits = [UInt16](repeating: 0, count: imageSize * imageSize * 4)
        colorBits.withUnsafeMutableBytes { color.getBytes($0.baseAddress!, bytesPerRow: imageSize * 8, from: region, mipmapLevel: 0) }
        var depthValues = [Float](repeating: 0, count: imageSize * imageSize)
        depthValues.withUnsafeMutableBytes { depth.getBytes($0.baseAddress!, bytesPerRow: imageSize * 4, from: region, mipmapLevel: 0) }
        return Image(color: colorBits, depth: depthValues)
    }
}
