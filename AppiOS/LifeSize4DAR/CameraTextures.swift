import ARKit
import CoreVideo
import Metal
import SplatCore

/// Gives the camera image and the LiDAR depth of an AR frame to Metal without copying them.
final class CameraTextures {
    /// The app is portrait only. ARKit counts the angle clockwise from landscape right.
    static let portraitAngle: CGFloat = 90

    private let cache: CVMetalTextureCache
    /// Half the camera resolution: 960x720 for a 1920x1440 image.
    private let matteGenerator: ARMatteGenerator
    private var hasLoggedFormats = false

    init(device: MTLDevice) throws {
        var cache: CVMetalTextureCache?
        CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &cache)
        guard let cache else { throw SplatSource.SourceError.metalUnavailable }
        self.cache = cache
        matteGenerator = ARMatteGenerator(device: device, matteResolution: .half)
    }

    /// Input for `CameraBackground`. The textures stay valid until `commandBuffer` has finished. Nil when the camera
    /// buffer is in a format we do not know.
    func makeInput(frame: ARFrame, viewportSize: CGSize, commandBuffer: MTLCommandBuffer) -> CameraBackground.Input? {
        let depthMap = frame.smoothedSceneDepth?.depthMap
        logFormats(image: frame.capturedImage, depthMap: depthMap)
        guard CVPixelBufferGetPixelFormatType(frame.capturedImage) == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
              let luma = makeTexture(frame.capturedImage, plane: 0, format: .r8Unorm),
              let chroma = makeTexture(frame.capturedImage, plane: 1, format: .rg8Unorm),
              let lumaTexture = CVMetalTextureGetTexture(luma), let chromaTexture = CVMetalTextureGetTexture(chroma) else {
            return nil
        }
        let distances = depthMap.flatMap { map in
            CVPixelBufferGetPixelFormatType(map) == kCVPixelFormatType_DepthFloat32
                ? makeTexture(map, plane: 0, format: .r32Float) : nil
        }
        let inUse = UncheckedBox(value: (luma, chroma, distances))
        commandBuffer.addCompletedHandler { _ in withExtendedLifetime(inUse) {} }

        let toImage = frame.displayTransform(viewRotationAngle: Self.portraitAngle, viewportSize: viewportSize).inverted()
        var input = CameraBackground.Input(luma: lumaTexture, chroma: chromaTexture, distances: distances.flatMap(CVMetalTextureGetTexture),
                                      viewToImage: simd_float3x2(SIMD2(Float(toImage.a), Float(toImage.b)),
                                                                 SIMD2(Float(toImage.c), Float(toImage.d)),
                                                                 SIMD2(Float(toImage.tx), Float(toImage.ty))))
        if frame.segmentationBuffer != nil, frame.estimatedDepthData != nil {
            input.people = .init(matte: matteGenerator.generateMatte(from: frame, commandBuffer: commandBuffer),
                                 distances: matteGenerator.generateDilatedDepth(from: frame, commandBuffer: commandBuffer))
        }
        return input
    }

    private func makeTexture(_ buffer: CVPixelBuffer, plane: Int, format: MTLPixelFormat) -> CVMetalTexture? {
        let isPlanar = CVPixelBufferIsPlanar(buffer)
        let width = isPlanar ? CVPixelBufferGetWidthOfPlane(buffer, plane) : CVPixelBufferGetWidth(buffer)
        let height = isPlanar ? CVPixelBufferGetHeightOfPlane(buffer, plane) : CVPixelBufferGetHeight(buffer)
        var texture: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(kCFAllocatorDefault, cache, buffer, nil, format, width, height, plane, &texture)
        return texture
    }

    /// One log line as soon as both buffers are there.
    private func logFormats(image: CVPixelBuffer, depthMap: CVPixelBuffer?) {
        guard !hasLoggedFormats, let depthMap else { return }
        hasLoggedFormats = true
        func describe(_ buffer: CVPixelBuffer) -> String {
            let code = withUnsafeBytes(of: CVPixelBufferGetPixelFormatType(buffer).bigEndian) { String(decoding: $0, as: UTF8.self) }
            return "\(CVPixelBufferGetWidth(buffer))x\(CVPixelBufferGetHeight(buffer)) \(code)"
        }
        AppLog.write("camera image \(describe(image)), depth map \(describe(depthMap))")
    }
}
