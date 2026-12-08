import ARKit
import RealityKit
import SwiftUI

/// R2: the same scene in ARView.
struct ARViewScreen: UIViewRepresentable {
    let model: ARModel
    let settings: ARSettings
    let isCapturing: Bool

    final class Coordinator {
        var sessionKey: ARSettings.SessionKey?
        var isCapturing = false
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> ARView {
        let view = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
        let stage = model.makeStage(framework: .arView, session: view.session)
        view.scene.addAnchor(stage.floorAnchor)
        view.scene.addAnchor(stage.placedAnchor)
        stage.subscriptions = [
            view.scene.subscribe(to: GaussianSplatEvents.RenderingChanged.self) { model.renderingChanged($0) },
            view.scene.subscribe(to: SceneEvents.Update.self) { model.sceneUpdated(deltaTime: $0.deltaTime) },
        ]
        return view
    }

    func updateUIView(_ view: ARView, context: Context) {
        view.environment.background = settings.isCameraImageHidden ? .color(.black) : .cameraFeed()
        var understanding: ARView.Environment.SceneUnderstanding.Options = []
        if settings.isOcclusionOn { understanding.insert(.occlusion) }
        if settings.isShadowOn { understanding.insert(.receivesLighting) }
        view.environment.sceneUnderstanding.options = understanding

        var options: ARView.RenderOptions = []
        if !settings.isShadowOn { options.insert(.disableGroundingShadows) }
        if !settings.isPersonOcclusionOn { options.insert(.disablePersonOcclusion) }
        if !settings.isGrainOn { options.insert(.disableCameraGrain) }
        if !settings.isMotionBlurOn { options.insert(.disableMotionBlur) }
        view.renderOptions = options

        if context.coordinator.isCapturing != isCapturing {
            context.coordinator.isCapturing = isCapturing
            view.renderCallbacks.postProcess = isCapturing ? makePostProcess() : nil
        }
        if context.coordinator.sessionKey != settings.sessionKey, let stage = model.stage {
            context.coordinator.sessionKey = settings.sessionKey
            Task { await model.runSession(of: stage) }
        }
    }

    static func dismantleUIView(_ view: ARView, coordinator: Coordinator) {
        view.session.pause()
    }

    private func makePostProcess() -> (ARView.PostProcessContext) -> Void {
        let store = model.captureStore
        return { context in
            store.process(device: context.device, commandBuffer: context.commandBuffer, color: context.sourceColorTexture,
                          depth: context.sourceDepthTexture, target: context.targetColorTexture,
                          projection: context.projection)
        }
    }
}
