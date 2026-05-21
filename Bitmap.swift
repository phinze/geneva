import simd

struct Bitmap {
    let width: Int
    let height: Int
    private var pixels: [SIMD4<Float>?]

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
        self.pixels = Array(repeating: nil, count: width * height)
    }

    mutating func set(x: Int, y: Int, color: SIMD4<Float>) {
        pixels[y * width + x] = color
    }

    func colorAt(x: Int, y: Int) -> SIMD4<Float>? {
        return pixels[y * width + x]
    }

    /// Classic-Mac-style outline smiley at 64x64. The face is just the rim
    /// (a dithered ring), with filled-dot eyes and a parabolic smile curve.
    /// Dither bands on the inner and outer edges of the rim provide the 1-bit
    /// antialiasing that gives the perimeter a soft apparent edge.
    static func smiley() -> Bitmap {
        let size = 64
        var b = Bitmap(width: size, height: size)
        let cx: Float = 31.5
        let cy: Float = 31.5
        let r: Float = 28.5
        let set = SIMD4<Float>(1, 1, 1, 1)

        // 1px checker dither for soft edges. The shape is rendered as
        // empty / 50% / solid (three discrete levels).
        func checker(_ x: Int, _ y: Int) -> Bool { (x + y) % 2 == 0 }

        // Dithered outline ring: solid 1px core, 1px dithered AA band on each side.
        func isOutline(_ x: Int, _ y: Int) -> Bool {
            let dx = Float(x) - cx
            let dy = Float(y) - cy
            let dist = (dx * dx + dy * dy).squareRoot()
            if dist < r - 1.5 || dist > r + 1.5 { return false }
            if dist >= r - 0.5 && dist <= r + 0.5 { return true }
            return checker(x, y)
        }

        // Eyes: small filled discs with 1px dithered edge.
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

        // Mouth: parabolic smile curve, 1px solid + 1px dithered edges.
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
                    b.set(x: x, y: y, color: set)
                }
            }
        }
        return b
    }

    /// Diagnostic: solid 16x16 with rainbow row coloring so we can see exactly
    /// which rows of the bitmap make it to screen.
    static func diagnosticGrid() -> Bitmap {
        let size = 16
        var b = Bitmap(width: size, height: size)
        for y in 0..<size {
            // Hue per row, cycling through the full wheel
            let h = Float(y) / Float(size)
            let r = abs(h * 6 - 3) - 1
            let g = 2 - abs(h * 6 - 2)
            let bb = 2 - abs(h * 6 - 4)
            let color = SIMD4<Float>(
                max(0, min(1, r)),
                max(0, min(1, g)),
                max(0, min(1, bb)),
                1.0
            )
            for x in 0..<size {
                // Checkerboard alternation between bright row color and a dark variant,
                // so individual columns are visible too.
                let dim: Float = ((x + y) % 2 == 0) ? 1.0 : 0.5
                b.set(x: x, y: y, color: SIMD4<Float>(color.x * dim, color.y * dim, color.z * dim, 1.0))
            }
        }
        return b
    }
}
