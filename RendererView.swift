import SwiftUI
import AppKit
import QuartzCore

struct RendererView: NSViewRepresentable {
    func makeNSView(context: Context) -> RendererNSView {
        RendererNSView()
    }

    func updateNSView(_ nsView: RendererNSView, context: Context) {}
}

final class RendererNSView: NSView {
    private var renderer: Renderer?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not implemented") }

    override func makeBackingLayer() -> CALayer {
        CAMetalLayer()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard renderer == nil,
              let window,
              let metalLayer = layer as? CAMetalLayer
        else { return }

        metalLayer.contentsScale = window.backingScaleFactor
        let r = Renderer(layer: metalLayer)
        r.start()
        self.renderer = r
        updateDrawableSize()
    }

    override func layout() {
        super.layout()
        updateDrawableSize()
    }

    private func updateDrawableSize() {
        guard let metalLayer = layer as? CAMetalLayer else { return }
        let scale = window?.backingScaleFactor ?? 2.0
        metalLayer.drawableSize = CGSize(
            width: max(1, bounds.width * scale),
            height: max(1, bounds.height * scale)
        )
    }
}
