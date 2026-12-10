import Metal
import XCTest
import simd
@testable import SplatCore

/// The phone camera image and the LiDAR depth behind the splats (issue #87), with made-up camera textures.
/// The view is `renderOriginView`: 32x32 pixels, a splat at the origin, the eye 1 m away, near plane 0.1 m.
final class CameraBackgroundTests: XCTestCase {
    private static let imageSize = 32
    private static let near: Float = 0.1
    private static let center = imageSize / 2 * imageSize + imageSize / 2
    /// What ARKit returns for a portrait screen in shape: the top left of the screen is the bottom left of the landscape image.
    private static let portrait = simd_float3x2(SIMD2(0, -1), SIMD2(1, 0), SIMD2(0, 1))
    private static let upright = simd_float3x2(SIMD2(1, 0), SIMD2(0, 1), .zero)

    func testImageColorComesOutAsLinearLight() throws {
        let scene = try Scene(isSplatInView: false)
        for color in [SIMD3<Float>(200, 120, 60), SIMD3(255, 255, 255), SIMD3(0, 0, 0), SIMD3(20, 60, 220)] {
            let image = try scene.render(scene.input(color: color)).color
            let expected = SplatAttributeExporter.linear(fromSRGB: color / 255)
            for channel in 0..<3 {
                let value = Float(Float16(bitPattern: image[Self.center * 4 + channel]))
                XCTAssertEqual(value, expected[channel], accuracy: 0.02, "\(color) channel \(channel)")
            }
            XCTAssertEqual(Float16(bitPattern: image[Self.center * 4 + 3]), 0, "nothing virtual here")
        }
    }

    func testHiddenImageIsBlackAndKeepsTheDepth() throws {
        let scene = try Scene(isSplatInView: false)
        scene.background.isImageHidden = true
        let result = try scene.render(scene.input(distances: [2]))
        XCTAssertEqual(Array(result.color[0..<3]), [0, 0, 0])
        XCTAssertGreaterThan(result.depth[Self.center], 0)
    }

    /// A 2x2 image, turned for a portrait screen: every corner of the screen shows the right corner of the image.
    func testPortraitTransformTurnsImageAndDepthTogether() throws {
        let scene = try Scene(isSplatInView: false)
        scene.background.occlusionBiasM = 0
        // Rows of the image. Screen: top left = image bottom left, top right = image top left.
        var input = try scene.input(luma: [10, 80, 160, 250], distances: [1, 2, 4, 8], width: 2)
        input.viewToImage = Self.portrait
        let result = try scene.render(input)
        let size = Self.imageSize
        let corners: [(pixel: Int, luma: Float, distance: Float)] = [(0, 160, 4), (size - 1, 10, 1),
                                                                     ((size - 1) * size, 250, 8), (size * size - 1, 80, 2)]
        for corner in corners {
            let expected = SplatAttributeExporter.linear(fromSRGB: SIMD3(repeating: corner.luma / 255)).x
            XCTAssertEqual(Float(Float16(bitPattern: result.color[corner.pixel * 4])), expected, accuracy: 0.01)
            XCTAssertEqual(result.depth[corner.pixel], Self.near / corner.distance, accuracy: 1e-5)
        }
    }

    func testRealObjectInFrontHidesTheSplat() throws {
        let scene = try Scene(isSplatInView: true)
        func isSplatVisible(distances: [Float]?, bias: Float = 0) throws -> Bool {
            scene.background.occlusionBiasM = bias
            let image = try scene.render(scene.input(color: .zero, distances: distances)).color
            return Float16(bitPattern: image[Self.center * 4]) > 0.1
        }
        XCTAssertTrue(try isSplatVisible(distances: nil))
        XCTAssertTrue(try isSplatVisible(distances: [2]), "wall behind the splat")
        XCTAssertFalse(try isSplatVisible(distances: [0.5]), "chair in front of the splat")
        XCTAssertTrue(try isSplatVisible(distances: [0]), "no measurement hides nothing")
        XCTAssertFalse(try isSplatVisible(distances: [0.97]), "floor measured 3 cm too near cuts the splat")
        XCTAssertTrue(try isSplatVisible(distances: [0.97], bias: 0.05), "the bias gives it back")
    }

    /// Black camera image, white splat 1 m away.
    func testPersonInFrontCoversTheSplat() throws {
        let scene = try Scene(isSplatInView: true)
        func isSplatVisible(personAt distance: Float, matte: UInt8 = 255, lidar: Float? = nil) throws -> Bool {
            var input = try scene.input(color: .zero, distances: lidar.map { [$0] })
            input.people = try scene.people(matte: matte, distance: distance)
            return Float16(bitPattern: try scene.render(input).color[Self.center * 4]) > 0.1
        }
        XCTAssertFalse(try isSplatVisible(personAt: 0.5))
        XCTAssertTrue(try isSplatVisible(personAt: 1.2), "behind the splat, tested per pixel")
        XCTAssertTrue(try isSplatVisible(personAt: 3), "far behind the splat")
        XCTAssertTrue(try isSplatVisible(personAt: 0.5, matte: 0, lidar: 0.5), "outside the outline the coarse LiDAR depth of the person is dropped")
        XCTAssertFalse(try isSplatVisible(personAt: 2, lidar: 0.5), "a chair in front still hides the splat")
    }

    /// Constant "noise" of -0.2: the splat gets 20% darker, the camera image around it stays as it is.
    func testGrainChangesOnlyTheSplat() throws {
        let scene = try Scene(isSplatInView: true)
        let input = try scene.input()
        let descriptor = MTLTextureDescriptor()
        descriptor.textureType = .type3D
        descriptor.pixelFormat = .rgba16Float
        descriptor.storageMode = .shared
        let noise = try XCTUnwrap(scene.device.makeTexture(descriptor: descriptor))
        var value = SIMD4<Float16>(-0.2, -0.2, -0.2, 1)
        noise.replace(region: MTLRegionMake3D(0, 0, 0, 1, 1, 1), mipmapLevel: 0, slice: 0, withBytes: &value, bytesPerRow: 8, bytesPerImage: 8)
        func render(intensity: Float) throws -> [UInt16] {
            try renderOriginView(scene.renderer, device: scene.device,
                                 drawFirst: { scene.background.encode(input, encoder: $0, near: Self.near) },
                                 drawLast: { scene.background.encodeGrain(input, noise: noise, intensity: intensity, offset: .zero, encoder: $0) }).color
        }
        let (clean, grainy) = (try render(intensity: 0), try render(intensity: 0.5))
        XCTAssertEqual(Float(Float16(bitPattern: grainy[Self.center * 4])), Float(Float16(bitPattern: clean[Self.center * 4])) * 0.8,
                       accuracy: 0.02)
        XCTAssertEqual(grainy[0], clean[0], "corner: camera image only")
    }

    func testDepthIsNearOverDistancePlusBias() throws {
        let scene = try Scene(isSplatInView: false)
        scene.background.occlusionBiasM = 0.05
        let depth = try scene.render(scene.input(distances: [1.95])).depth
        XCTAssertEqual(depth[Self.center], Self.near / 2, accuracy: 1e-6)
    }

    /// Only the depth row changes: the same pixel, and near / distance as depth.
    func testReverseZProjectionKeepsTheImageOfAnotherProjection() {
        // Off-center, depth 0 at the near plane and 1 at the far plane.
        let other = simd_float4x4(SIMD4(2.1, 0, 0, 0), SIMD4(0, 1.3, 0, 0), SIMD4(0.02, -0.01, -1.001, -1), SIMD4(0, 0, -0.1001, 0))
        let point = SIMD4<Float>(0.3, -0.4, -2, 1)
        let expected = other * point
        let clip = SplatMath.reverseZProjection(imageOf: other, near: Self.near) * point
        XCTAssertEqual(clip.x / clip.w, expected.x / expected.w, accuracy: 1e-6)
        XCTAssertEqual(clip.y / clip.w, expected.y / expected.w, accuracy: 1e-6)
        XCTAssertEqual(clip.z / clip.w, Self.near / 2, accuracy: 1e-6)
    }

    // MARK: - Helpers

    private struct Scene {
        let device: MTLDevice
        let renderer: SplatRenderer
        let background: CameraBackground

        /// A white splat at the origin, or behind the eye to see the background alone.
        init(isSplatInView: Bool) throws {
            guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal is not available") }
            let configuration = SplatRenderer.Configuration(colorFormat: .rgba16Float, depthFormat: .depth32Float, viewCount: 1)
            self.device = device
            renderer = try SplatRenderer(device: device, configuration: configuration)
            background = try CameraBackground(device: device, configuration: configuration)
            let asset = try SplatvAsset(data: makeSplatv([TestSplat(p: isSplatInView ? .zero : SIMD3(0, 0, 5), scale: 0.1)]), name: "one")
            try renderer.setObjects([SplatObject(asset: asset, solidOpacity: true)])
        }

        func render(_ input: CameraBackground.Input) throws -> (color: [UInt16], depth: [Float]) {
            let near = CameraBackgroundTests.near
            return try renderOriginView(renderer, device: device,
                                        drawFirst: { background.encode(input, encoder: $0, near: near) },
                                        drawLast: { background.encodePeople(input, encoder: $0, near: near, farthestM: 1.5) })
        }

        /// One flat color (8-bit sRGB values), stored the way a camera stores it.
        func input(color: SIMD3<Float> = SIMD3(128, 128, 128), distances: [Float]? = nil) throws -> CameraBackground.Input {
            let luma = simd_dot(color, SIMD3(0.299, 0.587, 0.114))
            let cb = (color.z - luma) / 1.772 + 128, cr = (color.x - luma) / 1.402 + 128
            return try input(luma: [UInt8(luma.rounded())], chroma: [UInt8(min(cb.rounded(), 255)), UInt8(min(cr.rounded(), 255))],
                             distances: distances, width: 1)
        }

        /// Square images of `width` pixels; the chroma is one pixel.
        func input(luma: [UInt8], chroma: [UInt8] = [128, 128], distances: [Float]?, width: Int) throws -> CameraBackground.Input {
            CameraBackground.Input(luma: try texture(.r8Unorm, width: width, values: luma),
                                   chroma: try texture(.rg8Unorm, width: 1, values: chroma),
                                   distances: try distances.map { try texture(.r32Float, width: width, values: $0) },
                                   viewToImage: CameraBackgroundTests.upright)
        }

        func people(matte: UInt8, distance: Float) throws -> CameraBackground.People {
            CameraBackground.People(matte: try texture(.r8Unorm, width: 1, values: [matte]),
                                    distances: try texture(.r32Float, width: 1, values: [distance]))
        }

        private func texture<Value>(_ format: MTLPixelFormat, width: Int, values: [Value]) throws -> MTLTexture {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: width, mipmapped: false)
            descriptor.storageMode = .shared
            let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
            let byteCount = values.count * MemoryLayout<Value>.stride
            values.withUnsafeBytes {
                texture.replace(region: MTLRegionMake2D(0, 0, width, width), mipmapLevel: 0, withBytes: $0.baseAddress!,
                                bytesPerRow: byteCount / width)
            }
            return texture
        }
    }
}
