import CompositorServices
import SplatCore
import SwiftUI

// App structure follows Apple's sample "Interacting with virtual content blended with passthrough"
// (Compositor_Services_InteractionApp.swift, ImmersiveInteractionScene.swift): a small window plus a
// mixed-immersion ImmersiveSpace that hosts a CompositorLayer.

struct LayerConfiguration: CompositorLayerConfiguration {
    let settings: RenderSettings

    func makeConfiguration(capabilities: LayerRenderer.Capabilities, configuration: inout LayerRenderer.Configuration) {
        configuration.depthFormat = .depth32Float
        configuration.colorFormat = .rgba16Float

        let foveation = settings.foveation && capabilities.supportsFoveation
        configuration.isFoveationEnabled = foveation
        let options: LayerRenderer.Capabilities.SupportedLayoutsOptions = foveation ? [.foveationEnabled] : []
        let layouts = capabilities.supportedLayouts(options: options)
        configuration.layout = layouts.contains(.layered) ? .layered : .dedicated

        // Render quality requires foveation: with foveation off (simulator, or settings.foveation = false)
        // setting it fails layer creation with cp_layer_renderer_configuration_error_code_unsupported_render_quality
        // (-18, XROS27.2.sdk CompositorServices cp_error.h:116-119) and the process aborts.
        // Observed on the visionOS 27.2 simulator, 2026-11-18.
        if #available(visionOS 26.0, *), foveation {
            // Upper bound for the per-frame quality set in FrameRenderer (memory is sized for this).
            configuration.maxRenderQuality = LayerRenderer.RenderQuality(max(settings.renderQuality, capabilities.defaultRenderQuality.rawValue))
        }
    }
}

@Observable
final class AppModel {
    var showImmersiveSpace = false
    var immersiveSpaceIsShown = false
    var isFirstLaunch = true
    var settings = RenderSettings.fromEnvironment() {
        didSet {
            renderState.settings = settings
            // The room at the moment 'Auto (room light)' is turned on is the reference (issue #15).
            if settings.isAutoLightEnabled, !oldValue.isAutoLightEnabled { renderState.useCurrentRoomLightAsReference() }
        }
    }
    var isPaused = false { didSet { renderState.isPaused = isPaused } }
    /// Placement window values (PlacementControls.swift). Editing them after a save or switch makes an unsaved edit.
    var placementPose = PlacementPose.fromEnvironment() {
        didSet {
            comparison.noteEdited(placementPose)
            publishPlacement()
        }
    }
    /// Saved original / revision placements (PlacementModel.swift).
    var comparison = PlacementComparison()
    /// Draws the translucent ghost of the saved original while another placement is shown (issue #9).
    var isOriginalGhostEnabled = AppModel.isOriginalGhostEnabledFromEnvironment() { didSet { publishPlacement() } }
    /// Set when the LS4D_COMPARE_TEST hook has started (PlacementModel.swift), so it runs once per launch.
    @ObservationIgnored var hasStartedCompareTest = false
    let renderState = SharedRenderState()
    /// Floor marks and the saved layout (issue #11, FloorRegistrationModel.swift).
    let floorRegistration = FloorRegistrationModel()
    /// Hand joint log under Debug (issue #13, HandRecorder.swift).
    let handRecorder = HandRecorder()

    init() {
        renderState.settings = settings
        publishPlacement()
    }
}

@main
struct LifeSize4DApp: App {
    @State private var appModel = AppModel()
    @Environment(\.openImmersiveSpace) private var openImmersiveSpace
    @Environment(\.dismissImmersiveSpace) private var dismissImmersiveSpace

    static let immersiveSpaceID = "LifeSize4DSpace"

    var body: some Scene {
        WindowGroup {
            ControlView()
                .environment(appModel)
                .onAppear {
                    // Open the immersive space right away on first launch (as the Apple sample does).
                    if appModel.isFirstLaunch {
                        appModel.isFirstLaunch = false
                        appModel.showImmersiveSpace = true
                    }
                }
                .onChange(of: appModel.showImmersiveSpace) { _, show in
                    Task { @MainActor in
                        if show {
                            switch await openImmersiveSpace(id: Self.immersiveSpaceID) {
                            case .opened:
                                appModel.immersiveSpaceIsShown = true
                                appLog("immersive space opened")
                            default:
                                appModel.immersiveSpaceIsShown = false
                                appModel.showImmersiveSpace = false
                                appLog("immersive space failed to open")
                            }
                        } else if appModel.immersiveSpaceIsShown {
                            await dismissImmersiveSpace()
                            appModel.immersiveSpaceIsShown = false
                        }
                    }
                }
        }
        .windowResizability(.contentSize)

        ImmersiveSpace(id: Self.immersiveSpaceID) {
            CompositorLayer(configuration: LayerConfiguration(settings: appModel.settings)) { layerRenderer in
                do {
                    let renderer = try FrameRenderer(layerRenderer: layerRenderer, state: appModel.renderState)
                    renderer.start()
                    // Pinches in the space set floor marks (issue #11); main actor, like the Apple sample.
                    layerRenderer.onSpatialEvent = { appModel.handleFloorMarkEvents($0) }
                } catch {
                    appLog("failed to create the renderer: \(error)")
                }
            }
        }
        .immersionStyle(selection: .constant(.mixed), in: .mixed)
        // Hands are composited by depth against what we render (needs the splat depth pass to hide
        // a hand behind the object; device only).
        .upperLimbVisibility(.automatic)
    }
}
