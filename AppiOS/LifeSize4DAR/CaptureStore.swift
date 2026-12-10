import Metal
import MetalPerformanceShaders
import RealityKit

/// Copies one rendered frame (color and depth) to Documents as raw bytes with a JSON description;
/// `tools/ios_capture_to_png.py` turns it into a PNG on the Mac. It runs inside RealityKit's post-process step, which is
/// installed only while a capture is pending, so it does not change normal frames.
final class CaptureStore: @unchecked Sendable {
    /// Frames to wait after the post-process step is installed, so that a transition is not captured.
    private static let warmUpFrameCount = 15

    private struct Request {
        var name: String
        var framesLeft: Int
        var completion: @Sendable ([String: Any]) -> Void
    }

    private let lock = NSLock()
    private var request: Request?

    /// Asks for one capture. `completion` gets the description of the written files, on an arbitrary thread. A file that was
    /// not written has no `file` entry: `skipped` says why for a texture left out on purpose, `errors` for a failure.
    func requestCapture(name: String, completion: @escaping @Sendable ([String: Any]) -> Void) {
        lock.withLock { request = Request(name: name, framesLeft: Self.warmUpFrameCount, completion: completion) }
    }

    /// Drops the pending request. Returns false when there was none (the frame was already taken).
    @discardableResult func cancelCapture() -> Bool {
        lock.withLock {
            defer { request = nil }
            return request != nil
        }
    }

    /// Passes the frame through to the screen and captures it when a request is due. Render thread.
    func process(device: MTLDevice, commandBuffer: MTLCommandBuffer, color: MTLTexture, depth: MTLTexture,
                 target: MTLTexture, projection: float4x4) {
        passThrough(device: device, commandBuffer: commandBuffer, source: color, target: target)
        guard let due = takeDueRequest() else { return }

        var description: [String: Any] = [
            "name": due.name,
            "projection": (0..<4).flatMap { column in (0..<4).map { projection[column][$0] } },
            "targetPixelFormat": target.pixelFormat.rawValue,
        ]
        var files: [(label: String, url: URL, buffer: MTLBuffer)] = []
        var errors: [String] = []
        for (label, texture) in [("color", color), ("depth", depth)] {
            var info: [String: Any] = ["pixelFormat": texture.pixelFormat.rawValue, "width": texture.width,
                                       "height": texture.height, "sampleCount": texture.sampleCount]
            do {
                let copy = try copyToBuffer(texture, device: device, commandBuffer: commandBuffer)
                let fileName = "\(due.name)-\(label).raw"
                info["file"] = fileName
                info["bytesPerRow"] = copy.bytesPerRow
                files.append((label, AppFiles.documents.appendingPathComponent(fileName), copy.buffer))
            } catch {
                // Other textures may be left out on purpose, but the color image is what a capture is for.
                if error.isSkipped, label != Self.requiredLabel {
                    info["skipped"] = "\(error)"
                } else {
                    errors.append("\(label): \(error)")
                }
            }
            description[label] = info
        }
        if !errors.isEmpty { description["errors"] = errors }
        let result = UncheckedBox(value: (description, files))
        commandBuffer.addCompletedHandler { commandBuffer in
            var (description, files) = result.value
            description["commandBufferStatus"] = commandBuffer.status.rawValue
            description["gpuTimeMs"] = (commandBuffer.gpuEndTime - commandBuffer.gpuStartTime) * 1000
            var errors = description["errors"] as? [String] ?? []
            if commandBuffer.status != .completed {
                // The copies may not have run, so their bytes are not written.
                errors.append("GPU copy did not complete (status \(commandBuffer.status.rawValue)): "
                              + (commandBuffer.error.map { "\($0)" } ?? "no error"))
                files.forEach { Self.dropFile(of: $0.label, from: &description) }
                files = []
            }
            for file in files {
                let data = Data(bytesNoCopy: file.buffer.contents(), count: file.buffer.length, deallocator: .none)
                do {
                    try data.write(to: file.url)
                } catch {
                    errors.append("\(file.label): \(error)")
                    Self.dropFile(of: file.label, from: &description)
                }
            }
            if !errors.isEmpty { description["errors"] = errors }
            due.completion(description)
        }
    }

    // MARK: - Private

    /// The texture a capture cannot do without.
    private static let requiredLabel = "color"

    /// Why `copyToBuffer` did not copy a texture.
    private enum CopyFailure: Error, CustomStringConvertible {
        case noReader(MTLPixelFormat)
        case multisampled
        case memoryless
        case noBuffer
        case noEncoder

        /// A texture this app does not read, as opposed to a copy that could not be set up.
        var isSkipped: Bool {
            switch self {
            case .noReader, .multisampled, .memoryless: true
            case .noBuffer, .noEncoder: false
            }
        }

        var description: String {
            switch self {
            case .noReader(let format): "no reader for pixel format \(format.rawValue)"
            case .multisampled: "multisampled texture"
            case .memoryless: "memoryless texture"
            case .noBuffer: "could not make the copy buffer"
            case .noEncoder: "could not make the blit encoder"
            }
        }
    }

    private struct UncheckedBox<Value>: @unchecked Sendable { let value: Value }

    /// Removes the file of `label` from `description`, for a file that was not written.
    private static func dropFile(of label: String, from description: inout [String: Any]) {
        guard var info = description[label] as? [String: Any] else { return }
        info["file"] = nil
        info["bytesPerRow"] = nil
        description[label] = info
    }

    private func takeDueRequest() -> Request? {
        lock.withLock {
            guard let current = request else { return nil }
            guard current.framesLeft <= 0 else {
                request?.framesLeft -= 1
                return nil
            }
            request = nil
            return current
        }
    }

    private func passThrough(device: MTLDevice, commandBuffer: MTLCommandBuffer, source: MTLTexture, target: MTLTexture) {
        if source.pixelFormat == target.pixelFormat, source.width == target.width, source.height == target.height,
           source.sampleCount == target.sampleCount {
            guard let blit = commandBuffer.makeBlitCommandEncoder() else {
                // Nothing reaches the screen this frame. The step runs only while a capture is pending, so this is rare.
                AppLog.write("capture: could not make the blit encoder for the screen copy")
                return
            }
            blit.copy(from: source, to: target)
            blit.endEncoding()
        } else {
            MPSImageBilinearScale(device: device).encode(commandBuffer: commandBuffer, sourceTexture: source,
                                                         destinationTexture: target)
        }
    }

    /// Encodes a copy of `texture` into a new shared buffer. Throws why it did not, which also says whether the texture was
    /// left out on purpose; the description still names the format.
    private func copyToBuffer(_ texture: MTLTexture, device: MTLDevice,
                              commandBuffer: MTLCommandBuffer) throws(CopyFailure) -> (buffer: MTLBuffer, bytesPerRow: Int) {
        let bytesPerPixel: Int
        switch texture.pixelFormat {
        case .rgba16Float, .bgra10_xr, .bgra10_xr_srgb: bytesPerPixel = 8
        case .bgra8Unorm, .bgra8Unorm_srgb, .rgba8Unorm, .rgba8Unorm_srgb, .bgr10_xr, .bgr10_xr_srgb, .rgb10a2Unorm,
             .bgr10a2Unorm, .rg11b10Float, .depth32Float, .r32Float: bytesPerPixel = 4
        default: throw .noReader(texture.pixelFormat)
        }
        guard texture.sampleCount == 1 else { throw .multisampled }
        guard texture.storageMode != .memoryless else { throw .memoryless }
        let bytesPerRow = texture.width * bytesPerPixel
        guard let buffer = device.makeBuffer(length: bytesPerRow * texture.height, options: .storageModeShared) else {
            throw .noBuffer
        }
        guard let blit = commandBuffer.makeBlitCommandEncoder() else { throw .noEncoder }
        blit.copy(from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(),
                  sourceSize: MTLSize(width: texture.width, height: texture.height, depth: 1),
                  to: buffer, destinationOffset: 0, destinationBytesPerRow: bytesPerRow,
                  destinationBytesPerImage: buffer.length)
        blit.endEncoding()
        return (buffer, bytesPerRow)
    }
}

/// RealityView's post-process hook for `CaptureStore`.
struct CaptureEffect: PostProcessEffect {
    let store: CaptureStore

    func postProcess(context: borrowing PostProcessEffectContext<any MTLCommandBuffer>) {
        store.process(device: context.device, commandBuffer: context.commandBuffer, color: context.sourceColorTexture,
                      depth: context.sourceDepthTexture, target: context.targetColorTexture,
                      projection: context.projection)
    }
}

/// A capture whose files were not all written; `reasons` come from the description's `errors`.
struct CaptureError: Error, CustomStringConvertible {
    let reasons: [String]
    var description: String { reasons.joined(separator: "; ") }
}
