import CoreGraphics
import Metal
import RealityKit
import simd
import SplatCore

/// One set of splats as plain arrays, in the layout RealityKit's buffers use.
struct SplatArrays {
    var positions: [Float] = []         // 3 per splat
    var scales: [Float] = []            // 3 per splat, standard deviations
    var rotations: [Float] = []         // 4 per splat: w, x, y, z
    var opacities: [Float] = []         // 1 per splat
    var colors: [Float] = []            // 3 per splat: zeroth-order coefficients
    var count: Int { opacities.count }

    /// Bytes of one splat over the five arrays (3 + 3 + 4 + 1 + 3 floats).
    static let bytesPerSplat = 14 * MemoryLayout<Float>.stride
    // Values of the splats in `probe`: tiny, transparent and all at the origin.
    private static let probeScaleM: Float = 0.001
    private static let probeRotationComponent: Float = 0.5     // (0.5, 0.5, 0.5, 0.5) is a unit quaternion

    /// `count` transparent splats for finding the splat limit; nothing is meant to be drawn.
    static func probe(count: Int) -> SplatArrays {
        SplatArrays(positions: .init(repeating: 0, count: count * 3), scales: .init(repeating: probeScaleM, count: count * 3),
                    rotations: .init(repeating: probeRotationComponent, count: count * 4),
                    opacities: .init(repeating: 0, count: count), colors: .init(repeating: 0, count: count * 3))
    }

    /// Appends `offsets.count` copies moved by `offsets` (object space) and drops the original.
    func repeated(at offsets: [SIMD3<Float>]) -> SplatArrays {
        var result = SplatArrays()
        for offset in offsets {
            for index in 0..<count {
                result.positions.append(positions[3 * index] + offset.x)
                result.positions.append(positions[3 * index + 1] + offset.y)
                result.positions.append(positions[3 * index + 2] + offset.z)
            }
            result.scales += scales
            result.rotations += rotations
            result.opacities += opacities
            result.colors += colors
        }
        return result
    }

    /// Builds a splat component from CPU-filled buffers, like Apple's sample "Gaussian splats on visionOS" does.
    /// Throws when RealityKit refuses the buffers, for example above the platform's splat limit.
    @MainActor func makeComponent(settings: ARSettings) throws -> GaussianSplatComponent {
        typealias Stride = SplatAttributeExporter.Stride
        let resource = GaussianSplatResource(try .init(
            count: count,
            position: Self.makeDescriptor(positions, format: .float3, stride: Stride.position),
            scale: Self.makeDescriptor(scales, format: .float3, stride: Stride.scale),
            rotation: Self.makeDescriptor(rotations, format: .float4, stride: Stride.rotation),
            opacity: Self.makeDescriptor(opacities, format: .float, stride: Stride.opacity),
            sphericalHarmonics: (Self.makeDescriptor(colors, format: .float3, stride: Stride.color), .zero)))
        resource.scaleActivation = .identity
        resource.opacityActivation = .identity
        resource.sortingMode = settings.sorting.mode
        resource.projectionMode = settings.projection.mode
        if let colorSpace = CGColorSpace(name: settings.colorEncoding.colorSpaceName) { resource.colorSpace = colorSpace }
        return GaussianSplatComponent(resource)
    }

    private static let bufferAlignment = 16

    private static func makeDescriptor(_ values: [Float], format: MTLAttributeFormat,
                                       stride: Int) throws -> GaussianSplatResource.BufferDescriptor {
        let byteCount = values.count * MemoryLayout<Float>.stride
        let capacity = (byteCount + bufferAlignment - 1) / bufferAlignment * bufferAlignment
        let buffer = try LowLevelBuffer(descriptor: .init(capacity: capacity, sizeMultiple: bufferAlignment))
        buffer.withUnsafeMutableBytes { destination in
            values.withUnsafeBytes { destination.copyMemory(from: $0) }
        }
        return .init(buffer: buffer, format: format, stride: stride, offset: 0)
    }
}

/// The bundled penguin: file, size on the floor and 4D evaluation, all from SplatCore.
@MainActor final class PenguinSource {
    enum SourceError: Error { case assetMissing, metalUnavailable, evaluationFailed }

    static let assetName = "penguin_walk"
    static let defaultHeightM: Float = 1
    /// Distance between copies in the splat limit check.
    static let copySpacingM: Float = 0.8
    static let copiesPerRow = 4

    /// File space -> standing point: +y up, +z forward, feet at y = 0, meters.
    let groundedTransform: simd_float4x4
    private let asset: SplatvAsset
    private let exporter: SplatAttributeExporter
    private let device: MTLDevice
    private let queue: MTLCommandQueue

    init() throws {
        guard let url = Bundle.main.url(forResource: Self.assetName, withExtension: "splatv"),
              let metaURL = Bundle.main.url(forResource: "\(Self.assetName).meta", withExtension: "json"),
              let meta = AssetMeta.load(url: metaURL) else { throw SourceError.assetMissing }
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            throw SourceError.metalUnavailable
        }
        asset = try SplatvAsset(url: url)
        // Solid, like the visionOS app: the file's temporal opacity is one global fade (DESIGN.md section 8).
        let grounding = GroundingInfo.compute(asset: asset, axis: AxisConvention(meta: meta), solidOpacity: true)
        groundedTransform = grounding.groundedTransform(realHeightM: meta.realHeightM.map(Float.init) ?? Self.defaultHeightM)
        exporter = try SplatAttributeExporter(device: device, asset: asset)
        self.device = device
        self.queue = queue
    }

    /// Evaluates the penguin at `time` and returns `copyCount` copies in file space. Waits for the GPU.
    func makeArrays(time: Float, copyCount: Int, isLinear: Bool) throws -> SplatArrays {
        typealias Stride = SplatAttributeExporter.Stride
        let count = exporter.count
        guard let commandBuffer = queue.makeCommandBuffer(),
              let position = device.makeBuffer(length: count * Stride.position, options: .storageModeShared),
              let scale = device.makeBuffer(length: count * Stride.scale, options: .storageModeShared),
              let rotation = device.makeBuffer(length: count * Stride.rotation, options: .storageModeShared),
              let opacity = device.makeBuffer(length: count * Stride.opacity, options: .storageModeShared),
              exporter.encode(commandBuffer: commandBuffer, time: time, isSolid: true,
                              outputs: .init(position: position, scale: scale, rotation: rotation, opacity: opacity)) else {
            throw SourceError.evaluationFailed
        }
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        guard commandBuffer.status == .completed else { throw commandBuffer.error ?? SourceError.evaluationFailed }

        func values(_ buffer: MTLBuffer) -> [Float] {
            let floatCount = buffer.length / MemoryLayout<Float>.stride
            return Array(UnsafeBufferPointer(start: buffer.contents().assumingMemoryBound(to: Float.self), count: floatCount))
        }
        let arrays = SplatArrays(positions: values(position), scales: values(scale), rotations: values(rotation),
                                 opacities: values(opacity),
                                 colors: SplatAttributeExporter.zerothOrderCoefficients(asset: asset, isLinear: isLinear))
        guard copyCount > 1 else { return arrays }
        return arrays.repeated(at: (0..<copyCount).map(copyOffset))
    }

    /// Copies stand in rows behind the first one. Returns the offset in file space.
    private func copyOffset(_ index: Int) -> SIMD3<Float> {
        let offsetM = SIMD4(Float(index % Self.copiesPerRow) * Self.copySpacingM, 0,
                            -Float(index / Self.copiesPerRow) * Self.copySpacingM, 0)
        let offset = groundedTransform.inverse * offsetM
        return SIMD3(offset.x, offset.y, offset.z)
    }
}
