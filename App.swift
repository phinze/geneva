import SwiftUI

@main
struct PhosphorCanvasApp: App {
    /// The demo canvas: a tiny clock face. Every frame the renderer calls
    /// onTick before reading the bitmap, so we clear and repaint the time;
    /// because the bitmap actually changes each second the version stamp
    /// trips and the renderer rebuilds its vertex buffers. Seconds tick
    /// visibly.
    let canvas: PhosphorCanvas = {
        let c = PhosphorCanvas(width: 64, height: 24)
        c.onTick = { canvas, now in
            canvas.clear()
            canvas.drawCentered(.clock(format: .hhmmss), now: now)
        }
        return c
    }()

    var body: some Scene {
        WindowGroup("phosphor-canvas") {
            RendererView(canvas: canvas)
                .frame(minWidth: 600, minHeight: 600)
        }
    }
}
