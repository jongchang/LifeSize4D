import ARKit
import RealityKit
import SwiftUI

/// R1: RealityView with the rear camera. The AR session is ours, so that people segmentation and the light estimate are
/// available; `SpatialTrackingSession` connects it to RealityKit.
struct RealityViewScreen: View {
    let model: ARModel
    let settings: ARSettings
    let isCapturing: Bool
    @State private var stage: RealityKitStage?

    var body: some View {
        RealityView { content in
            let stage = model.makeStage(framework: .realityView, session: ARSession())
            content.camera = .spatialTracking
            content.add(stage.floorAnchor)
            content.add(stage.placedAnchor)
            content.add(stage.backdropAnchor)
            stage.subscriptions = [
                content.subscribe(to: GaussianSplatEvents.RenderingChanged.self) { model.renderingChanged($0) },
                content.subscribe(to: SceneEvents.Update.self) { model.sceneUpdated(deltaTime: $0.deltaTime) },
            ]
            apply(to: &content, stage: stage)
            self.stage = stage
        } update: { content in
            guard let stage else { return }
            apply(to: &content, stage: stage)
        }
        .task(id: SessionTaskID(hasStage: stage != nil, key: settings.sessionKey)) {
            guard let stage else { return }
            await model.runSession(of: stage)
        }
    }

    private struct SessionTaskID: Equatable {
        var hasStage: Bool
        var key: ARSettings.SessionKey
    }

    private func apply(to content: inout RealityViewCameraContent, stage: RealityKitStage) {
        content.renderingEffects.cameraGrain = settings.isGrainOn ? .enabled : .disabled
        content.renderingEffects.motionBlur = settings.isMotionBlurOn ? .enabled : .disabled
        content.renderingEffects.customPostProcessing = isCapturing ? .effect(CaptureEffect(store: model.captureStore)) : .none
        stage.backdropAnchor.isEnabled = settings.isCameraImageHidden
    }
}
