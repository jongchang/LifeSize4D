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

    /// Returns copies moved by `offsets` (object space), one per offset.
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
}

/// The RealityKit buffers behind one splat resource.
@MainActor struct SplatBuffers {
    typealias Stride = SplatAttributeExporter.Stride
    private static let alignment = 16

    let count: Int
    let position: LowLevelBuffer
    let scale: LowLevelBuffer
    let rotation: LowLevelBuffer
    let opacity: LowLevelBuffer
    let color: LowLevelBuffer

    /// Filled on the CPU, like Apple's sample "Gaussian splats on visionOS" does.
    init(_ arrays: SplatArrays) throws {
        count = arrays.count
        position = try Self.makeBuffer(arrays.positions)
        scale = try Self.makeBuffer(arrays.scales)
        rotation = try Self.makeBuffer(arrays.rotations)
        opacity = try Self.makeBuffer(arrays.opacities)
        color = try Self.makeBuffer(arrays.colors)
    }

    /// New, unfilled buffers that share `other`'s colors (colors do not change over time). Fill them with `replace`.
    init(sameColorsAs other: SplatBuffers) throws {
        count = other.count
        position = try Self.makeBuffer(byteCount: count * Stride.position)
        scale = try Self.makeBuffer(byteCount: count * Stride.scale)
        rotation = try Self.makeBuffer(byteCount: count * Stride.rotation)
        opacity = try Self.makeBuffer(byteCount: count * Stride.opacity)
        color = other.color
    }

    /// Buffers for the GPU to write new contents into. RealityKit waits for `commandBuffer` before it draws them.
    func replace(using commandBuffer: MTLCommandBuffer) -> SplatAttributeExporter.Outputs {
        .init(position: position.replace(using: commandBuffer), scale: scale.replace(using: commandBuffer),
              rotation: rotation.replace(using: commandBuffer), opacity: opacity.replace(using: commandBuffer))
    }

    /// Throws when RealityKit refuses the buffers, for example above the platform's splat limit.
    func makeComponent(settings: ARSettings) throws -> GaussianSplatComponent {
        let resource = GaussianSplatResource(try .init(
            count: count,
            position: .init(buffer: position, format: .float3, stride: Stride.position, offset: 0),
            scale: .init(buffer: scale, format: .float3, stride: Stride.scale, offset: 0),
            rotation: .init(buffer: rotation, format: .float4, stride: Stride.rotation, offset: 0),
            opacity: .init(buffer: opacity, format: .float, stride: Stride.opacity, offset: 0),
            sphericalHarmonics: (.init(buffer: color, format: .float3, stride: Stride.color, offset: 0), .zero)))
        resource.scaleActivation = .identity
        resource.opacityActivation = .identity
        resource.sortingMode = settings.sorting.mode
        resource.projectionMode = settings.projection.mode
        if let colorSpace = CGColorSpace(name: settings.colorEncoding.colorSpaceName) { resource.colorSpace = colorSpace }
        return GaussianSplatComponent(resource)
    }

    private static func makeBuffer(byteCount: Int) throws -> LowLevelBuffer {
        let capacity = (byteCount + alignment - 1) / alignment * alignment
        return try LowLevelBuffer(descriptor: .init(capacity: capacity, sizeMultiple: alignment))
    }

    private static func makeBuffer(_ values: [Float]) throws -> LowLevelBuffer {
        let buffer = try makeBuffer(byteCount: values.count * MemoryLayout<Float>.stride)
        buffer.withUnsafeMutableBytes { destination in
            values.withUnsafeBytes { destination.copyMemory(from: $0) }
        }
        return buffer
    }
}
