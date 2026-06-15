import Metal
import QuartzCore
import simd

struct PixelVertex {
    var position: SIMD3<Float>
    var _pad0: Float = 0
    var color: SIMD4<Float>
}

struct Uniforms {
    var viewProj: simd_float4x4   // offset 0,  size 64
    var screenSize: SIMD2<Float>  // offset 64, size 8
    var time: Float               // offset 72, size 4
    var _pad: Float = 0           // offset 76, size 4
}

final class Renderer: NSObject {
    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let pixelPipelineState: MTLRenderPipelineState
    private let shadowPipelineState: MTLRenderPipelineState
    private let backgroundPipelineState: MTLRenderPipelineState
    private let sceneDepthState: MTLDepthStencilState
    private let backgroundDepthState: MTLDepthStencilState

    private let layer: CAMetalLayer
    private var displayLink: CAMetalDisplayLink?

    private let canvas: GenevaCanvas
    private var lastRenderedVersion: UInt64 = .max

    private var pixelVertexBuffer: MTLBuffer?
    private var pixelVertexCount: Int = 0
    private var shadowVertexBuffer: MTLBuffer?
    private var shadowVertexCount: Int = 0

    private var depthTexture: MTLTexture?
    private var msaaColorTexture: MTLTexture?
    private var attachmentSize: (Int, Int) = (0, 0)
    private static let depthPixelFormat: MTLPixelFormat = .depth32Float
    private static let sampleCount: Int = 4

    private var startTime: CFTimeInterval = 0

    /// Display-link frame rate. The whole per-frame render/encode/present
    /// pipeline runs every tick regardless of whether geometry changed, and
    /// that pipeline dominates our CPU - so this number, not the geometry
    /// work, is the main CPU lever. The only thing that actually needs
    /// smoothness is the rainbow hue (it drifts ~6 deg/sec); the clock only
    /// needs 1fps. 15fps keeps the gradient fluid at roughly half the cost of
    /// 30. Lower if you want to push CPU down further and can stomach a
    /// slightly steppier hue.
    private static let frameRate: Float = 15

    init(layer: CAMetalLayer, canvas: GenevaCanvas) {
        guard let device = MTLCreateSystemDefaultDevice() else {
            fatalError("No Metal device")
        }
        self.device = device
        guard let queue = device.makeCommandQueue() else {
            fatalError("Couldn't create command queue")
        }
        self.commandQueue = queue

        self.layer = layer
        layer.device = device
        layer.pixelFormat = .bgra8Unorm

        let library: MTLLibrary
        do {
            guard let url = Bundle.main.url(forResource: "Shaders", withExtension: "metal") else {
                fatalError("Shaders.metal not bundled")
            }
            let source = try String(contentsOf: url, encoding: .utf8)
            library = try device.makeLibrary(source: source, options: nil)
        } catch {
            fatalError("Failed to compile shaders: \(error)")
        }

        guard
            let pixelVF = library.makeFunction(name: "pixelVertex"),
            let pixelFF = library.makeFunction(name: "pixelFragment"),
            let shadowFF = library.makeFunction(name: "shadowFragment"),
            let bgVF = library.makeFunction(name: "backgroundVertex"),
            let bgFF = library.makeFunction(name: "backgroundFragment")
        else {
            fatalError("Missing shader function(s) in default.metallib")
        }

        let vd = MTLVertexDescriptor()
        vd.attributes[0].format = .float3
        vd.attributes[0].offset = 0
        vd.attributes[0].bufferIndex = 0
        vd.attributes[1].format = .float4
        vd.attributes[1].offset = MemoryLayout<PixelVertex>.offset(of: \.color)!
        vd.attributes[1].bufferIndex = 0
        vd.layouts[0].stride = MemoryLayout<PixelVertex>.stride

        let pixelDesc = MTLRenderPipelineDescriptor()
        pixelDesc.vertexFunction = pixelVF
        pixelDesc.fragmentFunction = pixelFF
        pixelDesc.vertexDescriptor = vd
        pixelDesc.colorAttachments[0].pixelFormat = layer.pixelFormat
        pixelDesc.depthAttachmentPixelFormat = Renderer.depthPixelFormat
        pixelDesc.rasterSampleCount = Renderer.sampleCount
        self.pixelPipelineState = try! device.makeRenderPipelineState(descriptor: pixelDesc)

        let shadowDesc = MTLRenderPipelineDescriptor()
        shadowDesc.vertexFunction = pixelVF
        shadowDesc.fragmentFunction = shadowFF
        shadowDesc.vertexDescriptor = vd
        shadowDesc.colorAttachments[0].pixelFormat = layer.pixelFormat
        shadowDesc.depthAttachmentPixelFormat = Renderer.depthPixelFormat
        shadowDesc.rasterSampleCount = Renderer.sampleCount
        shadowDesc.colorAttachments[0].isBlendingEnabled = true
        shadowDesc.colorAttachments[0].rgbBlendOperation = .add
        shadowDesc.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
        shadowDesc.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        shadowDesc.colorAttachments[0].alphaBlendOperation = .add
        shadowDesc.colorAttachments[0].sourceAlphaBlendFactor = .sourceAlpha
        shadowDesc.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        self.shadowPipelineState = try! device.makeRenderPipelineState(descriptor: shadowDesc)

        let bgDesc = MTLRenderPipelineDescriptor()
        bgDesc.vertexFunction = bgVF
        bgDesc.fragmentFunction = bgFF
        bgDesc.colorAttachments[0].pixelFormat = layer.pixelFormat
        bgDesc.depthAttachmentPixelFormat = Renderer.depthPixelFormat
        bgDesc.rasterSampleCount = Renderer.sampleCount
        self.backgroundPipelineState = try! device.makeRenderPipelineState(descriptor: bgDesc)

        // Scene depth state: standard less-equal so coplanar faces (top of pixel +
        // top of adjacent shadow, etc.) don't z-fight.
        let sceneDepthDesc = MTLDepthStencilDescriptor()
        sceneDepthDesc.depthCompareFunction = .lessEqual
        sceneDepthDesc.isDepthWriteEnabled = true
        self.sceneDepthState = device.makeDepthStencilState(descriptor: sceneDepthDesc)!

        // Background ignores depth (it'll write z=far in the vertex shader).
        let bgDepthDesc = MTLDepthStencilDescriptor()
        bgDepthDesc.depthCompareFunction = .always
        bgDepthDesc.isDepthWriteEnabled = false
        self.backgroundDepthState = device.makeDepthStencilState(descriptor: bgDepthDesc)!

        self.canvas = canvas

        super.init()
    }

    func start() {
        startTime = CACurrentMediaTime()
        let dl = CAMetalDisplayLink(metalLayer: layer)
        dl.delegate = self
        // Cap at 30fps. The whole per-frame render path (encode the 4x MSAA
        // pass, acquire the drawable, resolve, present across XPC into
        // WindowServer) runs every tick regardless of whether geometry
        // changed, and that pipeline - not the geometry rebuild - is what
        // dominates our CPU. The only thing actually moving frame-to-frame is
        // the rainbow hue, which drifts at 1/60 per second; 30fps is visually
        // indistinguishable from 60/120 there and roughly halves that cost.
        let fps = Renderer.frameRate
        dl.preferredFrameRateRange = CAFrameRateRange(minimum: fps, maximum: fps, preferred: fps)
        // .common (not .default) so the link fires regardless of which
        // mode the runloop happens to be in. Inside the wallpaper
        // extension process, the main runloop is driven by XPC service
        // machinery and doesn't sit in .default; adding to .default leaves
        // the display link silent.
        dl.add(to: .main, forMode: .common)
        self.displayLink = dl
    }

    /// Tear down the render loop. `CAMetalDisplayLink.add(to:forMode:)`
    /// retains the link via the runloop, so dropping `self.displayLink`
    /// alone leaves it running. Required at shutdown to stop firing
    /// callbacks into a soon-to-be-released renderer.
    func stop() {
        displayLink?.invalidate()
        displayLink = nil
    }

    /// Pixel box height. Zero - pixels are flat tiles. The depth in Apple's
    /// wallpaper comes from gaps + soft shadow, not from extrusion.
    private static let pixelHeight: Float = 0.0
    /// Per-pixel cell inset on each side. Very tight grout - about 2 screen
    /// pixels of gap at typical zoom.
    private static let pixelInset: Float = 0.02
    /// Side-face shading multipliers. Unused at H=0 but kept in case we want
    /// subtle extrusion back later.
    private static let frontShade: Float = 0.86
    private static let leftShade: Float = 0.72

    /// Emit a quad as two triangles. Vertices given in CCW order from outside.
    private static func emitQuad(
        _ verts: inout [PixelVertex],
        _ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, _ d: SIMD3<Float>,
        color: SIMD4<Float>
    ) {
        verts.append(PixelVertex(position: a, color: color))
        verts.append(PixelVertex(position: b, color: color))
        verts.append(PixelVertex(position: c, color: color))
        verts.append(PixelVertex(position: a, color: color))
        verts.append(PixelVertex(position: c, color: color))
        verts.append(PixelVertex(position: d, color: color))
    }

    private static func shade(_ c: SIMD4<Float>, by m: Float) -> SIMD4<Float> {
        SIMD4<Float>(c.x * m, c.y * m, c.z * m, c.w)
    }

    /// Each set pixel becomes a low box with three visible faces (top + +Z + +X).
    /// Vertex color stores a per-face shade multiplier (1.0 / front / left).
    /// The actual displayed color is computed in the fragment shader by darkening
    /// the current background tint, so the rendering stays monochrome with the bg.
    static func buildPixelVertices(from bitmap: Bitmap) -> [PixelVertex] {
        var verts: [PixelVertex] = []
        verts.reserveCapacity(bitmap.width * bitmap.height * 18)
        let halfW = Float(bitmap.width) * 0.5
        let halfH = Float(bitmap.height) * 0.5
        let H = pixelHeight
        let inset = pixelInset

        let topShade = SIMD4<Float>(1.0, 1.0, 1.0, 1.0)
        let frontShadeColor = SIMD4<Float>(frontShade, frontShade, frontShade, 1.0)
        let rightShadeColor = SIMD4<Float>(leftShade, leftShade, leftShade, 1.0)

        for y in 0..<bitmap.height {
            for x in 0..<bitmap.width {
                guard bitmap.colorAt(x: x, y: y) != nil else { continue }
                // The camera sits in +X/+Z and the lookAt's "right" axis ends
                // up pointing toward -X world, so world +X projects to the
                // screen LEFT. We want bitmap x=0 on the screen LEFT, so flip
                // here: high bitmap x -> low world X.
                let px = halfW - Float(x) - 1
                let pz = Float(y) - halfH
                let x0 = px + inset, x1 = px + 1 - inset
                let z0 = pz + inset, z1 = pz + 1 - inset

                // Top face (y = H).
                emitQuad(
                    &verts,
                    SIMD3(x0, H, z0),
                    SIMD3(x1, H, z0),
                    SIMD3(x1, H, z1),
                    SIMD3(x0, H, z1),
                    color: topShade
                )

                // +Z face (front, facing camera).
                emitQuad(
                    &verts,
                    SIMD3(x0, 0, z1),
                    SIMD3(x1, 0, z1),
                    SIMD3(x1, H, z1),
                    SIMD3(x0, H, z1),
                    color: frontShadeColor
                )

                // +X face (right).
                emitQuad(
                    &verts,
                    SIMD3(x1, 0, z0),
                    SIMD3(x1, 0, z1),
                    SIMD3(x1, H, z1),
                    SIMD3(x1, H, z0),
                    color: rightShadeColor
                )
            }
        }
        return verts
    }

    /// Soft drop shadow under the bitmap. Three layers per set pixel at
    /// progressively larger offsets and lower alphas - cheap approximation of
    /// a Gaussian blur, gives a soft halo without a real post-process pass.
    static func buildShadowVertices(from bitmap: Bitmap) -> [PixelVertex] {
        struct Layer {
            let offset: SIMD3<Float>
            let expand: Float
            let alpha: Float
        }
        let layers: [Layer] = [
            Layer(offset: SIMD3(0.03, -0.002, 0.03), expand: 0.00, alpha: 0.055),
            Layer(offset: SIMD3(0.09, -0.004, 0.09), expand: 0.08, alpha: 0.038),
            Layer(offset: SIMD3(0.18, -0.006, 0.18), expand: 0.20, alpha: 0.024),
            Layer(offset: SIMD3(0.32, -0.008, 0.32), expand: 0.36, alpha: 0.014),
            Layer(offset: SIMD3(0.52, -0.010, 0.52), expand: 0.58, alpha: 0.008),
        ]

        var verts: [PixelVertex] = []
        verts.reserveCapacity(bitmap.width * bitmap.height * layers.count * 6)
        let halfW = Float(bitmap.width) * 0.5
        let halfH = Float(bitmap.height) * 0.5

        for y in 0..<bitmap.height {
            for x in 0..<bitmap.width {
                guard bitmap.colorAt(x: x, y: y) != nil else { continue }
                // Matches the X flip in buildPixelVertices so shadows track
                // their pixels.
                let px = halfW - Float(x) - 1
                let pz = Float(y) - halfH
                for layer in layers {
                    let x0 = px - layer.expand
                    let x1 = px + 1 + layer.expand
                    let z0 = pz - layer.expand
                    let z1 = pz + 1 + layer.expand
                    let color = SIMD4<Float>(0, 0, 0, layer.alpha)
                    emitQuad(
                        &verts,
                        SIMD3(x0, 0, z0) + layer.offset,
                        SIMD3(x0, 0, z1) + layer.offset,
                        SIMD3(x1, 0, z1) + layer.offset,
                        SIMD3(x1, 0, z0) + layer.offset,
                        color: color
                    )
                }
            }
        }
        return verts
    }

    /// Returns (msaaColor, depth). Both are multisampled and recreated whenever
    /// the drawable size changes.
    private func ensureAttachmentTextures(width: Int, height: Int, colorFormat: MTLPixelFormat) -> (MTLTexture, MTLTexture) {
        if let c = msaaColorTexture, let d = depthTexture, attachmentSize == (width, height) {
            return (c, d)
        }
        let colorDesc = MTLTextureDescriptor()
        colorDesc.textureType = .type2DMultisample
        colorDesc.pixelFormat = colorFormat
        colorDesc.width = width
        colorDesc.height = height
        colorDesc.sampleCount = Renderer.sampleCount
        colorDesc.storageMode = .private
        colorDesc.usage = .renderTarget
        let color = device.makeTexture(descriptor: colorDesc)!

        let depthDesc = MTLTextureDescriptor()
        depthDesc.textureType = .type2DMultisample
        depthDesc.pixelFormat = Renderer.depthPixelFormat
        depthDesc.width = width
        depthDesc.height = height
        depthDesc.sampleCount = Renderer.sampleCount
        depthDesc.storageMode = .private
        depthDesc.usage = .renderTarget
        let depth = device.makeTexture(descriptor: depthDesc)!

        msaaColorTexture = color
        depthTexture = depth
        attachmentSize = (width, height)
        return (color, depth)
    }

    private func viewProjMatrix(aspect: Float) -> simd_float4x4 {
        // Camera placed via spherical coords around the bitmap origin.
        // Distance is somewhat arbitrary under an orthographic projection -
        // it only matters that the bitmap lands between the near/far planes.
        let cam = canvas.camera
        let yaw = cam.yaw * .pi / 180
        let pitch = cam.pitch * .pi / 180

        let distance: Float = 60
        let cy = cos(yaw), sy = sin(yaw)
        let cp = cos(pitch), sp = sin(pitch)
        let eye = SIMD3<Float>(
            distance * cp * sy,
            distance * sp,
            distance * cp * cy
        )
        let view = simd_float4x4(lookAtEye: eye, target: .zero, up: SIMD3<Float>(0, 1, 0))

        let halfH = cam.extent
        let halfW = cam.extent * aspect
        let ortho = simd_float4x4(
            orthoLeft: -halfW, right: halfW,
            bottom: -halfH, top: halfH,
            near: 0.1, far: 1000
        )
        return ortho * view
    }
}

extension Renderer {
    /// Let the canvas mutate itself for this frame, then refresh our vertex
    /// buffers if the bitmap actually changed since last time. For
    /// frequently-mutating canvases (the clock demo bumps the version on
    /// every clear + draw) this rebuilds every frame; for static canvases
    /// it runs exactly once.
    private func syncCanvasGeometry(now: Date) {
        canvas.tick(now: now)
        if canvas.version == lastRenderedVersion { return }
        lastRenderedVersion = canvas.version

        let pixelVerts = Renderer.buildPixelVertices(from: canvas.bitmap)
        pixelVertexCount = pixelVerts.count
        pixelVertexBuffer = pixelVertexCount > 0
            ? device.makeBuffer(
                bytes: pixelVerts,
                length: MemoryLayout<PixelVertex>.stride * pixelVertexCount,
                options: .storageModeShared
            )
            : nil

        let shadowVerts = Renderer.buildShadowVertices(from: canvas.bitmap)
        shadowVertexCount = shadowVerts.count
        shadowVertexBuffer = shadowVertexCount > 0
            ? device.makeBuffer(
                bytes: shadowVerts,
                length: MemoryLayout<PixelVertex>.stride * shadowVertexCount,
                options: .storageModeShared
            )
            : nil
    }
}

extension Renderer: CAMetalDisplayLinkDelegate {
    func metalDisplayLink(_ link: CAMetalDisplayLink, needsUpdate update: CAMetalDisplayLink.Update) {
        let drawable = update.drawable
        guard let commandBuffer = encodeFrame(into: drawable.texture, now: Date()) else { return }
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }

    /// Render one frame into a fresh IOSurface-backed Metal texture and
    /// return the surface. Blocks until the GPU completes so the caller
    /// can hand the surface to WindowServer (via `WallpaperSnapshotXPC`)
    /// immediately.
    func renderSnapshot(width: Int, height: Int) -> IOSurface? {
        let props: [String: Any] = [
            kIOSurfaceWidth as String: width,
            kIOSurfaceHeight as String: height,
            kIOSurfacePixelFormat as String: kCVPixelFormatType_32BGRA,
            kIOSurfaceBytesPerElement as String: 4,
            kIOSurfaceBytesPerRow as String: width * 4,
        ]
        guard let surface = IOSurfaceCreate(props as CFDictionary) else { return nil }

        let texDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: width,
            height: height,
            mipmapped: false,
        )
        texDesc.usage = [.renderTarget, .shaderRead]
        guard let texture = device.makeTexture(descriptor: texDesc, iosurface: surface, plane: 0) else {
            return nil
        }

        guard let commandBuffer = encodeFrame(into: texture, now: Date()) else { return nil }
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        return surface
    }

    /// Encode one frame's draw calls with `target` as the resolve texture.
    /// Caller decides whether to present (display link) or just commit and
    /// wait (snapshot). Returns nil if the command buffer / encoder can't
    /// be created.
    private func encodeFrame(into target: MTLTexture, now: Date) -> MTLCommandBuffer? {
        syncCanvasGeometry(now: now)

        let (msaaColor, depth) = ensureAttachmentTextures(
            width: target.width,
            height: target.height,
            colorFormat: target.pixelFormat,
        )

        let descriptor = MTLRenderPassDescriptor()
        descriptor.colorAttachments[0].texture = msaaColor
        descriptor.colorAttachments[0].resolveTexture = target
        descriptor.colorAttachments[0].loadAction = .clear
        descriptor.colorAttachments[0].storeAction = .multisampleResolve
        descriptor.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        descriptor.depthAttachment.texture = depth
        descriptor.depthAttachment.loadAction = .clear
        descriptor.depthAttachment.storeAction = .dontCare
        descriptor.depthAttachment.clearDepth = 1.0

        guard let commandBuffer = commandQueue.makeCommandBuffer(),
              let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor)
        else { return nil }

        let nowSec = Float(CACurrentMediaTime() - startTime)
        let texW = Float(target.width)
        let texH = Float(target.height)
        var uniforms = Uniforms(
            viewProj: viewProjMatrix(aspect: texW / texH),
            screenSize: SIMD2<Float>(texW, texH),
            time: nowSec,
        )

        // Background (full-screen triangle, no vertex buffer).
        encoder.setRenderPipelineState(backgroundPipelineState)
        encoder.setDepthStencilState(backgroundDepthState)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)

        // Scene draws (shadow + pixels) all use the standard depth state.
        encoder.setDepthStencilState(sceneDepthState)

        if let shadowBuf = shadowVertexBuffer, shadowVertexCount > 0 {
            // Shadow first so it sits beneath the pixels.
            encoder.setRenderPipelineState(shadowPipelineState)
            encoder.setVertexBuffer(shadowBuf, offset: 0, index: 0)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: shadowVertexCount)
        }

        if let pixelBuf = pixelVertexBuffer, pixelVertexCount > 0 {
            // Pixels. Fragment shader needs the uniforms too so it can sample
            // the bg color at its screen position for the monochrome-tint look.
            encoder.setRenderPipelineState(pixelPipelineState)
            encoder.setVertexBuffer(pixelBuf, offset: 0, index: 0)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: pixelVertexCount)
        }

        encoder.endEncoding()
        return commandBuffer
    }
}

// MARK: - Matrix helpers

extension simd_float4x4 {
    init(rotateX angle: Float) {
        let c = cos(angle), s = sin(angle)
        self.init(columns: (
            SIMD4(1, 0, 0, 0),
            SIMD4(0, c, s, 0),
            SIMD4(0, -s, c, 0),
            SIMD4(0, 0, 0, 1)
        ))
    }

    init(rotateY angle: Float) {
        let c = cos(angle), s = sin(angle)
        self.init(columns: (
            SIMD4(c, 0, -s, 0),
            SIMD4(0, 1, 0, 0),
            SIMD4(s, 0, c, 0),
            SIMD4(0, 0, 0, 1)
        ))
    }

    /// Left-handed look-at suitable for Metal's [0, 1] clip-space depth range:
    /// the camera looks along +z_view, so a world point in front of `eye`
    /// (in the direction of `target - eye`) has positive view-space Z.
    init(lookAtEye eye: SIMD3<Float>, target: SIMD3<Float>, up: SIMD3<Float>) {
        let f = simd_normalize(target - eye)
        let s = simd_normalize(simd_cross(up, f))
        let u = simd_cross(f, s)
        self.init(columns: (
            SIMD4(s.x, u.x, f.x, 0),
            SIMD4(s.y, u.y, f.y, 0),
            SIMD4(s.z, u.z, f.z, 0),
            SIMD4(-simd_dot(s, eye), -simd_dot(u, eye), -simd_dot(f, eye), 1)
        ))
    }

    /// Orthographic projection in Metal's clip-space convention (Z range [0, 1]).
    /// Maps `near` -> 0, `far` -> 1.
    init(orthoLeft l: Float, right r: Float, bottom b: Float, top t: Float, near n: Float, far f: Float) {
        let rl = r - l, tb = t - b, fn = f - n
        self.init(columns: (
            SIMD4(2 / rl, 0, 0, 0),
            SIMD4(0, 2 / tb, 0, 0),
            SIMD4(0, 0, 1 / fn, 0),
            SIMD4(-(r + l) / rl, -(t + b) / tb, -n / fn, 1)
        ))
    }
}
