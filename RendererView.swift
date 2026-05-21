import SwiftUI
import AppKit
import QuartzCore

struct RendererView: NSViewRepresentable {
    let canvas: PhosphorCanvas

    func makeNSView(context: Context) -> RendererNSView {
        RendererNSView(canvas: canvas)
    }

    func updateNSView(_ nsView: RendererNSView, context: Context) {}
}

final class RendererNSView: NSView {
    private let canvas: PhosphorCanvas
    private var renderer: Renderer?

    init(canvas: PhosphorCanvas) {
        self.canvas = canvas
        super.init(frame: .zero)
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
        let r = Renderer(layer: metalLayer, canvas: canvas)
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
