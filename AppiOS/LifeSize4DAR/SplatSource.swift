import Metal
import simd
import SplatCore

/// A 4D asset with its place on the floor and its GPU evaluation, all from SplatCore.
@MainActor final class SplatSource {
    enum SourceError: Error { case assetMissing, metalUnavailable, evaluationFailed }

    private static let penguinName = "penguin_walk"
    private static let defaultHeightM: Float = 1
    /// Distance between copies in the splat load check.
    private static let copySpacingM: Float = 0.8
    private static let copiesPerRow = 4
    /// Contact shadow radius, the same as in the visionOS app: twice the RMS footprint.
    private static let shadowRadiusPerFootprint: Float = 2

    /// File space -> standing point: +y up, +z forward, feet at y = 0, meters.
    let groundedTransform: simd_float4x4
    /// For updates that RealityKit waits for (`LowLevelBuffer.replace`). Never wait for these on the main thread.
    let updateQueue: MTLCommandQueue
    /// For `makeArrays`, which waits for the GPU.
    private let arrayQueue: MTLCommandQueue
    let meta: AssetMeta?
    let asset: SplatvAsset
    /// Radius of the contact shadow the Metal renderer draws. Nil: no shadow.
    let shadowRadiusM: Float?
    private let exporter: SplatAttributeExporter

    private init(asset: SplatvAsset, meta: AssetMeta?, groundedTransform: simd_float4x4, shadowRadiusM: Float?) throws {
        guard let device = MTLCreateSystemDefaultDevice(), let updateQueue = device.makeCommandQueue(),
              let arrayQueue = device.makeCommandQueue() else {
            throw SourceError.metalUnavailable
        }
        self.asset = asset
        self.meta = meta
        self.groundedTransform = groundedTransform
        self.shadowRadiusM = shadowRadiusM
        self.updateQueue = updateQueue
        self.arrayQueue = arrayQueue
        exporter = try SplatAttributeExporter(device: device, asset: asset)
    }

    /// The bundled penguin at its real height.
    static func penguin() throws -> SplatSource {
        guard let url = Bundle.main.url(forResource: penguinName, withExtension: "splatv"),
              let metaURL = Bundle.main.url(forResource: "\(penguinName).meta", withExtension: "json"),
              let meta = AssetMeta.load(url: metaURL) else { throw SourceError.assetMissing }
        let asset = try SplatvAsset(url: url)
        let grounding = GroundingInfo.compute(asset: asset, axis: AxisConvention(meta: meta), solidOpacity: true)
        let heightM = meta.realHeightM.map(Float.init) ?? defaultHeightM
        return try SplatSource(asset: asset, meta: meta, groundedTransform: grounding.groundedTransform(realHeightM: heightM),
                               shadowRadiusM: grounding.footprintRMS * grounding.scale(realHeightM: heightM) * shadowRadiusPerFootprint)
    }

    /// Two patches that swap places (`SortTestAsset`).
    static func sortTest() throws -> SplatSource {
        try SplatSource(asset: SortTestAsset.make(), meta: nil, groundedTransform: matrix_identity_float4x4, shadowRadiusM: nil)
    }

    /// Encodes the evaluation at `time` into `outputs`. Solid, like the visionOS app: the file's temporal opacity is one
    /// global fade (DESIGN.md section 8).
    func encode(commandBuffer: MTLCommandBuffer, time: Float, outputs: SplatAttributeExporter.Outputs) -> Bool {
        exporter.encode(commandBuffer: commandBuffer, time: time, isSolid: true, outputs: outputs)
    }

    /// The same into an open compute encoder, which stays open.
    func encode(encoder: MTLComputeCommandEncoder, time: Float, outputs: SplatAttributeExporter.Outputs) {
        exporter.encode(encoder: encoder, time: time, isSolid: true, outputs: outputs)
    }

    /// Evaluates at `time` and returns `copyCount` copies in file space. Waits for the GPU.
    func makeArrays(time: Float, copyCount: Int, isLinear: Bool) throws -> SplatArrays {
        typealias Stride = SplatAttributeExporter.Stride
        let count = exporter.count
        func makeBuffer(_ stride: Int) throws -> MTLBuffer {
            guard let buffer = arrayQueue.device.makeBuffer(length: count * stride, options: .storageModeShared) else {
                throw SourceError.evaluationFailed
            }
            return buffer
        }
        let outputs = SplatAttributeExporter.Outputs(position: try makeBuffer(Stride.position), scale: try makeBuffer(Stride.scale),
                                                     rotation: try makeBuffer(Stride.rotation), opacity: try makeBuffer(Stride.opacity))
        guard let commandBuffer = arrayQueue.makeCommandBuffer(),
              encode(commandBuffer: commandBuffer, time: time, outputs: outputs) else { throw SourceError.evaluationFailed }
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        guard commandBuffer.status == .completed else { throw commandBuffer.error ?? SourceError.evaluationFailed }

        func values(_ buffer: MTLBuffer) -> [Float] {
            let floatCount = buffer.length / MemoryLayout<Float>.stride
            return Array(UnsafeBufferPointer(start: buffer.contents().assumingMemoryBound(to: Float.self), count: floatCount))
        }
        let arrays = SplatArrays(positions: values(outputs.position), scales: values(outputs.scale),
                                 rotations: values(outputs.rotation), opacities: values(outputs.opacity),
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
