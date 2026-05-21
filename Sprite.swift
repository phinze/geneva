import Foundation
import simd

/// A built-in pixel art primitive that can paint itself into a `Bitmap`.
/// Sprites are pure-data values; the actual painting is dispatched here so
/// `PhosphorCanvas` stays small.
enum Sprite {
    /// Classic-Mac-style outlined smiley, 64x64. Origin is the top-left of
    /// the 64x64 region.
    case smiley
    /// Live clock that formats `now` using the given format and paints it in
    /// the built-in 5x7 digit font. Use `Sprite.clock(format:).measure(now:)`
    /// to compute the rendered width for centering.
    case clock(format: ClockFormat)
    /// Arbitrary text in the 5x7 digit font. Glyphs outside the font's
    /// table render as blanks.
    case text(String)
}

enum ClockFormat {
    case hhmm
    case hhmmss

    private static let hhmmFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()
    private static let hhmmssFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    func render(_ date: Date) -> String {
        switch self {
        case .hhmm: return ClockFormat.hhmmFormatter.string(from: date)
        case .hhmmss: return ClockFormat.hhmmssFormatter.string(from: date)
        }
    }
}

extension Sprite {
    /// (width, height) of the sprite in bitmap pixels. `now` is only consulted
    /// for sprites whose dimensions depend on time, which currently means
    /// nothing — clocks render at a fixed glyph width — but the parameter is
    /// here so callers don't need to special-case.
    func measure(now: Date = Date()) -> SIMD2<Int> {
        switch self {
        case .smiley:
            return SIMD2(64, 64)
        case .clock(let format):
            return DigitFont.measure(format.render(now))
        case .text(let str):
            return DigitFont.measure(str)
        }
    }

    func paint(into bitmap: inout Bitmap, at origin: SIMD2<Int>, now: Date) {
        switch self {
        case .smiley:
            Sprite.paintSmiley(into: &bitmap, at: origin)
        case .clock(let format):
            DigitFont.draw(
                format.render(now),
                into: &bitmap,
                at: origin,
                color: SIMD4(1, 1, 1, 1)
            )
        case .text(let str):
            DigitFont.draw(str, into: &bitmap, at: origin, color: SIMD4(1, 1, 1, 1))
        }
    }

    /// 64x64 outlined Happy Mac. The face is a dithered ring (1px solid core
    /// flanked by 1px checker AA bands), with filled-dot eyes and a parabolic
    /// smile curve. Dither bands provide the 1-bit antialiasing that softens
    /// the perimeter at any zoom.
    private static func paintSmiley(into bitmap: inout Bitmap, at origin: SIMD2<Int>) {
        let size = 64
        let cx: Float = 31.5
        let cy: Float = 31.5
        let r: Float = 28.5
        let set = SIMD4<Float>(1, 1, 1, 1)

        func checker(_ x: Int, _ y: Int) -> Bool { (x + y) % 2 == 0 }

        func isOutline(_ x: Int, _ y: Int) -> Bool {
            let dx = Float(x) - cx
            let dy = Float(y) - cy
            let dist = (dx * dx + dy * dy).squareRoot()
            if dist < r - 1.5 || dist > r + 1.5 { return false }
            if dist >= r - 0.5 && dist <= r + 0.5 { return true }
            return checker(x, y)
        }

        func isEye(_ x: Int, _ y: Int) -> Bool {
            let centers: [(Float, Float)] = [(22, 24), (41, 24)]
            for (ex, ey) in centers {
                let dx = Float(x) - ex
                let dy = Float(y) - ey
                let d = (dx * dx + dy * dy).squareRoot()
                if d < 1.8 { return true }
                if d < 2.6 && checker(x, y) { return true }
            }
            return false
        }

        func isMouth(_ x: Int, _ y: Int) -> Bool {
            let xc: Float = 31.5
            let halfW: Float = 12
            let yCorner: Float = 38
            let yBottom: Float = 44

            let dx = Float(x) - xc
            if abs(dx) > halfW { return false }
            let rel = dx / halfW
            let yCurve = yCorner + (yBottom - yCorner) * (1 - rel * rel)
            let d = abs(Float(y) - yCurve)
            if d < 0.6 { return true }
            if d < 1.5 && checker(x, y) { return true }
            return false
        }

        for y in 0..<size {
            for x in 0..<size {
                if isOutline(x, y) || isEye(x, y) || isMouth(x, y) {
                    let px = origin.x + x
                    let py = origin.y + y
                    if px >= 0, px < bitmap.width, py >= 0, py < bitmap.height {
                        bitmap.set(x: px, y: py, color: set)
                    }
                }
            }
        }
    }
}
