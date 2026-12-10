import SwiftUI

/// iPhone AR app that shows the 4DGS penguin at life size on the real floor (issue #85). It compares RealityKit's
/// Gaussian splats with our Metal renderer; this first step only has the RealityKit side.
@main
struct LifeSize4DARApp: App {
    @State private var model = ARModel()

    var body: some Scene {
        WindowGroup {
            ContentView(model: model)
                .statusBarHidden()
                .persistentSystemOverlays(.hidden)
        }
    }
}
