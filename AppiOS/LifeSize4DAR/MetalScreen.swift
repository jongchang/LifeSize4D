import MetalKit
import SwiftUI

/// M: the view of `MetalStage`.
struct MetalScreen: UIViewRepresentable {
    let model: ARModel
    let sessionKey: ARSettings.SessionKey
    let renderScale: ARSettings.RenderScale
    let frameRate: ARSettings.FrameRate

    final class Coordinator {
        var sessionKey: ARSettings.SessionKey?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> ScaledMetalView {
        let view = ScaledMetalView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        view.autoResizeDrawable = false
        view.renderScale = renderScale.factor
        view.colorPixelFormat = MetalStage.rendererConfiguration.colorFormat
        view.depthStencilPixelFormat = MetalStage.rendererConfiguration.depthFormat
        view.preferredFramesPerSecond = frameRate.framesPerSecond
        (view.layer as? CAMetalLayer)?.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        view.delegate = model.makeMetalStage()
        return view
    }

    func updateUIView(_ view: ScaledMetalView, context: Context) {
        view.renderScale = renderScale.factor
        view.preferredFramesPerSecond = frameRate.framesPerSecond
        guard context.coordinator.sessionKey != sessionKey, let stage = model.stage else { return }
        context.coordinator.sessionKey = sessionKey
        Task { await model.runSession(of: stage) }
    }

    static func dismantleUIView(_ view: ScaledMetalView, coordinator: Coordinator) {
        view.isPaused = true
        view.delegate = nil
    }
}

/// An `MTKView` whose drawable has `renderScale` times the screen's pixels in each direction (issue #88). Near the object
/// the splats cover the screen and filling the pixels is most of the GPU time, so fewer pixels draw faster. The layer
/// stretches the smaller image over the screen.
final class ScaledMetalView: MTKView {
    var renderScale: CGFloat = 1 {
        didSet { if renderScale != oldValue { setNeedsLayout() } }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let scale = traitCollection.displayScale * renderScale
        let size = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
        guard size.width > 0, size.height > 0, size != drawableSize else { return }
        drawableSize = size
        AppLog.write("Metal drawable \(Int(size.width))x\(Int(size.height)) px, render scale \(renderScale)")
    }
}
