import Foundation
import simd

/// Tilted-3D camera parameters, in the spirit of Apple's `.program` DSL's
/// `camera to <yaw>, <pitch>`. Yaw/pitch are in degrees so they line up with
/// the values you'd see in Apple's scripts; extent is the orthographic
/// half-extent in canvas-pixel units (smaller = closer crop).
struct Camera {
    /// Rotation around the world Y axis, in degrees. Higher values push the
    /// camera further around the right side of the bitmap. Apple's shipping
    /// Macintosh wallpaper uses something in the low-to-mid teens.
    var yaw: Float
    /// Rotation up from the horizon, in degrees. 0 is side-on, 90 is
    /// directly overhead. Apple's wallpaper sits in the 25-30 range.
    var pitch: Float
    /// Half-extent of the orthographic camera in canvas-pixel units. The
    /// view spans `±extent` along the shorter screen axis; the longer axis
    /// gets the aspect-corrected version. Smaller = closer crop. Bitmaps
    /// larger than the view will run off the edges (often the desired vibe).
    var extent: Float

    init(yaw: Float = 16, pitch: Float = 28, extent: Float) {
        self.yaw = yaw
        self.pitch = pitch
        self.extent = extent
    }
}

/// The public face of the renderer. Hold one of these, draw sprites into it,
/// and hand it to a renderer that knows how to read its bitmap and version
/// stamp. The renderer calls `tick(now:)` once per frame so consumers can
/// repaint live content (clocks, gauges, anything animated) from the
/// `onTick` closure.
///
/// The version stamp lets the renderer skip vertex-buffer rebuilds when the
/// bitmap hasn't changed since last frame. It advances only when a `tick`
/// actually changes pixels: the clock demo clears and repaints every frame,
/// but the drawn `hh:mm:ss` is identical ~59 out of 60 frames, so the version
/// holds steady and the renderer reuses last frame's geometry. The visible
/// motion (the rainbow hue shift, and the clock tint that samples it) is
/// shader-driven from the `time` uniform, so frames still render every tick;
/// we just don't rebuild vertex buffers for them.
final class GenevaCanvas {
    private(set) var bitmap: Bitmap
    private(set) var version: UInt64 = 0

    /// Invoked by the renderer at the start of each frame, before it reads
    /// the bitmap. Mutate the canvas here. Typical pattern: clear, then draw
    /// sprites for the current `now`.
    var onTick: ((GenevaCanvas, Date) -> Void)?

    /// Tilted-3D camera. Defaults to the M1 super-zoom crop with Apple-ish
    /// yaw/pitch. Mutate freely to reframe.
    var camera: Camera

    init(width: Int, height: Int) {
        self.bitmap = Bitmap(width: width, height: height)
        self.camera = Camera(extent: Float(max(width, height)) * 0.22)
    }

    var width: Int { bitmap.width }
    var height: Int { bitmap.height }

    func clear() {
        bitmap = Bitmap(width: bitmap.width, height: bitmap.height)
    }

    func draw(_ sprite: Sprite, at origin: SIMD2<Int>, now: Date = Date()) {
        sprite.paint(into: &bitmap, at: origin, now: now)
    }

    /// Convenience: center a sprite horizontally and vertically in the canvas
    /// and paint it. The center is computed from `sprite.measure(now:)` so
    /// time-varying sprites lay out correctly.
    func drawCentered(_ sprite: Sprite, now: Date = Date()) {
        let size = sprite.measure(now: now)
        let origin = SIMD2<Int>(
            (width - size.x) / 2,
            (height - size.y) / 2
        )
        draw(sprite, at: origin, now: now)
    }

    /// Called by the renderer once per frame to give consumers a chance to
    /// repaint. Safe to call when no `onTick` is registered (no-op).
    ///
    /// We snapshot the bitmap, let `onTick` mutate it (clear + redraw), then
    /// bump `version` only if the pixels actually changed. That keeps the
    /// renderer from rebuilding identical geometry 60-120 times a second when
    /// the clock face is the same as last frame. The comparison walks the
    /// pixel array once per frame, which is trivially cheap next to rebuilding
    /// thousands of vertices and reallocating two Metal buffers.
    func tick(now: Date) {
        guard onTick != nil else { return }
        let previous = bitmap
        onTick?(self, now)
        if bitmap != previous {
            version &+= 1
        }
    }
}
