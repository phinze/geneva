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

    /// A simple smiley for M1 visual validation. Original art, not Apple's Happy Mac.
    static func smiley() -> Bitmap {
        let size = 16
        var b = Bitmap(width: size, height: size)
        let cx: Float = 7.5
        let cy: Float = 7.5
        let r: Float = 7.0
        let face = SIMD4<Float>(1.0, 0.86, 0.30, 1.0)
        let dark = SIMD4<Float>(0.08, 0.08, 0.10, 1.0)

        for y in 0..<size {
            for x in 0..<size {
                let dx = Float(x) - cx
                let dy = Float(y) - cy
                let dist = (dx * dx + dy * dy).squareRoot()
                guard dist <= r else { continue }

                let leftEye = (x == 5 && y == 5)
                let rightEye = (x == 10 && y == 5)
                let mouthBottom = (y == 10) && (x >= 6 && x <= 9)
                let mouthCorner = (y == 9) && (x == 5 || x == 10)

                if leftEye || rightEye || mouthBottom || mouthCorner {
                    b.set(x: x, y: y, color: dark)
                } else {
                    b.set(x: x, y: y, color: face)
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
