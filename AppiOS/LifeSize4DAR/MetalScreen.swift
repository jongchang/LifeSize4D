import MetalKit
import SwiftUI

/// M: the view of `MetalStage`.
struct MetalScreen: UIViewRepresentable {
    /// The camera delivers 60 images per second.
    private static let framesPerSecond = 60

    let model: ARModel
    let sessionKey: ARSettings.SessionKey

    final class Coordinator {
        var sessionKey: ARSettings.SessionKey?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        view.colorPixelFormat = MetalStage.rendererConfiguration.colorFormat
        view.depthStencilPixelFormat = MetalStage.rendererConfiguration.depthFormat
        view.preferredFramesPerSecond = Self.framesPerSecond
        (view.layer as? CAMetalLayer)?.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        view.delegate = model.makeMetalStage()
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {
        guard context.coordinator.sessionKey != sessionKey, let stage = model.stage else { return }
        context.coordinator.sessionKey = sessionKey
        Task { await model.runSession(of: stage) }
    }

    static func dismantleUIView(_ view: MTKView, coordinator: Coordinator) {
        view.isPaused = true
        view.delegate = nil
    }
}
