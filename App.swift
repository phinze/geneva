import SwiftUI

@main
struct PhosphorCanvasApp: App {
    var body: some Scene {
        WindowGroup("phosphor-canvas") {
            RendererView()
                .frame(minWidth: 600, minHeight: 600)
        }
    }
}
