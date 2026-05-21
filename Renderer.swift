import Metal
import QuartzCore
import simd

struct PixelVertex {
    var position: SIMD3<Float>
    var _pad0: Float = 0
    var color: SIMD4<Float>
}

struct Uniforms {
    var viewProj: simd_float4x4
    var time: Float
    var _pad: SIMD3<Float> = .zero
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

    private let pixelVertexBuffer: MTLBuffer
    private let pixelVertexCount: Int
    private let shadowVertexBuffer: MTLBuffer
    private let shadowVertexCount: Int

    private var depthTexture: MTLTexture?
    private var depthTextureSize: (Int, Int) = (0, 0)
    private static let depthPixelFormat: MTLPixelFormat = .depth32Float

    private var startTime: CFTimeInterval = 0
    private let bitmapBounds: SIMD2<Float>

    init(layer: CAMetalLayer) {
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
        self.pixelPipelineState = try! device.makeRenderPipelineState(descriptor: pixelDesc)

        let shadowDesc = MTLRenderPipelineDescriptor()
        shadowDesc.vertexFunction = pixelVF
        shadowDesc.fragmentFunction = shadowFF
        shadowDesc.vertexDescriptor = vd
        shadowDesc.colorAttachments[0].pixelFormat = layer.pixelFormat
        shadowDesc.depthAttachmentPixelFormat = Renderer.depthPixelFormat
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

        let bitmap = Bitmap.smiley()
        self.bitmapBounds = SIMD2<Float>(Float(bitmap.width), Float(bitmap.height))

        let pixelVerts = Renderer.buildPixelVertices(from: bitmap)
        self.pixelVertexCount = pixelVerts.count
        self.pixelVertexBuffer = device.makeBuffer(
            bytes: pixelVerts,
            length: MemoryLayout<PixelVertex>.stride * pixelVerts.count,
            options: .storageModeShared
        )!

        let shadowVerts = Renderer.buildShadowVertices(from: bitmap)
        self.shadowVertexCount = shadowVerts.count
        self.shadowVertexBuffer = device.makeBuffer(
            bytes: shadowVerts,
            length: MemoryLayout<PixelVertex>.stride * shadowVerts.count,
            options: .storageModeShared
        )!

        super.init()
    }

    func start() {
        startTime = CACurrentMediaTime()
        let dl = CAMetalDisplayLink(metalLayer: layer)
        dl.delegate = self
        dl.add(to: .main, forMode: .default)
        self.displayLink = dl
    }

    /// Pixel box height in world units. Pixels themselves are 1x1 in XZ.
    private static let pixelHeight: Float = 0.45
    /// Side-face shading multipliers. Top is 1.0.
    private static let frontShade: Float = 0.78
    private static let leftShade: Float = 0.55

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

    /// Each set pixel becomes a 1x1xH box with three visible faces (top, front, left)
    /// for our camera angle (above, looking at +Z direction with slight yaw to -X).
    private static func buildPixelVertices(from bitmap: Bitmap) -> [PixelVertex] {
        var verts: [PixelVertex] = []
        verts.reserveCapacity(bitmap.width * bitmap.height * 18)
        let halfW = Float(bitmap.width) * 0.5
        let halfH = Float(bitmap.height) * 0.5
        let H = pixelHeight

        for y in 0..<bitmap.height {
            for x in 0..<bitmap.width {
                guard let color = bitmap.colorAt(x: x, y: y) else { continue }
                let px = Float(x) - halfW
                let pz = Float(y) - halfH

                // Camera sits at world (+X, +Y, +Z), so the visible faces are
                // +Y (top), +X (right), +Z (front toward camera).

                // Top face (y = H).
                emitQuad(
                    &verts,
                    SIMD3(px,     H, pz),
                    SIMD3(px + 1, H, pz),
                    SIMD3(px + 1, H, pz + 1),
                    SIMD3(px,     H, pz + 1),
                    color: color
                )

                // +Z face (front, facing camera).
                emitQuad(
                    &verts,
                    SIMD3(px,     0, pz + 1),
                    SIMD3(px + 1, 0, pz + 1),
                    SIMD3(px + 1, H, pz + 1),
                    SIMD3(px,     H, pz + 1),
                    color: shade(color, by: frontShade)
                )

                // +X face (right).
                emitQuad(
                    &verts,
                    SIMD3(px + 1, 0, pz),
                    SIMD3(px + 1, 0, pz + 1),
                    SIMD3(px + 1, H, pz + 1),
                    SIMD3(px + 1, H, pz),
                    color: shade(color, by: leftShade)
                )
            }
        }
        return verts
    }

    /// Shadow plane (a single flat quad per pixel) on the ground at y = 0, offset
    /// from the pixel base to simulate a directional light from upper-left.
    private static func buildShadowVertices(from bitmap: Bitmap) -> [PixelVertex] {
        var verts: [PixelVertex] = []
        let halfW = Float(bitmap.width) * 0.5
        let halfH = Float(bitmap.height) * 0.5
        let offset = SIMD3<Float>(0.55, 0, 0.55)
        let shadowColor = SIMD4<Float>(0.0, 0.0, 0.0, 0.22)
        for y in 0..<bitmap.height {
            for x in 0..<bitmap.width {
                guard bitmap.colorAt(x: x, y: y) != nil else { continue }
                let px = Float(x) - halfW
                let pz = Float(y) - halfH
                emitQuad(
                    &verts,
                    SIMD3(px,     0, pz) + offset,
                    SIMD3(px,     0, pz + 1) + offset,
                    SIMD3(px + 1, 0, pz + 1) + offset,
                    SIMD3(px + 1, 0, pz) + offset,
                    color: shadowColor
                )
            }
        }
        return verts
    }

    private func ensureDepthTexture(width: Int, height: Int) -> MTLTexture {
        if let t = depthTexture, depthTextureSize == (width, height) {
            return t
        }
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: Renderer.depthPixelFormat,
            width: width,
            height: height,
            mipmapped: false
        )
        desc.storageMode = .private
        desc.usage = .renderTarget
        let t = device.makeTexture(descriptor: desc)!
        depthTexture = t
        depthTextureSize = (width, height)
        return t
    }

    private func viewProjMatrix(aspect: Float) -> simd_float4x4 {
        // Camera placed via spherical coords around the bitmap origin.
        // Yaw 22.5° matches Apple's .program files; pitch (elevation above the
        // bitmap plane) chosen to clearly show the voxel side faces.
        let yaw: Float = 22.5 * .pi / 180
        let pitch: Float = 35.0 * .pi / 180

        let distance: Float = 60
        let cy = cos(yaw), sy = sin(yaw)
        let cp = cos(pitch), sp = sin(pitch)
        let eye = SIMD3<Float>(
            distance * cp * sy,
            distance * sp,
            distance * cp * cy
        )
        let view = simd_float4x4(lookAtEye: eye, target: .zero, up: SIMD3<Float>(0, 1, 0))

        // Fit the bitmap roughly. Tilted projection foreshortens, so a 16-wide
        // bitmap projects to ~14 wide horizontally and ~13 tall vertically.
        let extent: Float = max(bitmapBounds.x, bitmapBounds.y) * 0.55
        let halfH = extent
        let halfW = extent * aspect
        let ortho = simd_float4x4(
            orthoLeft: -halfW, right: halfW,
            bottom: -halfH, top: halfH,
            near: 0.1, far: 1000
        )
        return ortho * view
    }
}

extension Renderer: CAMetalDisplayLinkDelegate {
    func metalDisplayLink(_ link: CAMetalDisplayLink, needsUpdate update: CAMetalDisplayLink.Update) {
        let drawable = update.drawable
        let depth = ensureDepthTexture(width: drawable.texture.width, height: drawable.texture.height)

        let descriptor = MTLRenderPassDescriptor()
        descriptor.colorAttachments[0].texture = drawable.texture
        descriptor.colorAttachments[0].loadAction = .clear
        descriptor.colorAttachments[0].storeAction = .store
        descriptor.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        descriptor.depthAttachment.texture = depth
        descriptor.depthAttachment.loadAction = .clear
        descriptor.depthAttachment.storeAction = .dontCare
        descriptor.depthAttachment.clearDepth = 1.0

        guard let commandBuffer = commandQueue.makeCommandBuffer(),
              let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor)
        else { return }

        let now = Float(CACurrentMediaTime() - startTime)
        let aspect = Float(drawable.texture.width) / Float(drawable.texture.height)
        var uniforms = Uniforms(viewProj: viewProjMatrix(aspect: aspect), time: now)

        // Background (full-screen triangle, no vertex buffer).
        encoder.setRenderPipelineState(backgroundPipelineState)
        encoder.setDepthStencilState(backgroundDepthState)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)

        // Scene draws (shadow + pixels) all use the standard depth state.
        encoder.setDepthStencilState(sceneDepthState)

        // Shadow first so it sits beneath the pixels.
        encoder.setRenderPipelineState(shadowPipelineState)
        encoder.setVertexBuffer(shadowVertexBuffer, offset: 0, index: 0)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: shadowVertexCount)

        // Pixels.
        encoder.setRenderPipelineState(pixelPipelineState)
        encoder.setVertexBuffer(pixelVertexBuffer, offset: 0, index: 0)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: pixelVertexCount)

        encoder.endEncoding()
        commandBuffer.present(drawable)
        commandBuffer.commit()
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
