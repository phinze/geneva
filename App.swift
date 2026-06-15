import SwiftUI

@main
struct GenevaApp: App {
    /// The demo canvas: a tiny clock face. Every frame the renderer calls
    /// onTick before reading the bitmap, so we clear and repaint the time.
    /// The version stamp only trips on the frame where the drawn seconds
    /// actually change, so the renderer rebuilds its vertex buffers once a
    /// second rather than every frame; the gradient keeps animating in the
    /// shader regardless. Seconds tick visibly.
    let canvas: GenevaCanvas = {
        let c = GenevaCanvas(width: 64, height: 24)
        c.onTick = { canvas, now in
            canvas.clear()
            canvas.drawCentered(.clock(format: .hhmmss), now: now)
        }
        return c
    }()

    var body: some Scene {
        WindowGroup("geneva") {
            RendererView(canvas: canvas)
                .frame(minWidth: 600, minHeight: 600)
        }
    }
}
