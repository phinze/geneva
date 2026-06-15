import simd

/// Sparse 2D pixel buffer. Each cell is either nil (unset, won't render) or
/// an RGBA color. The renderer turns set cells into tilted-3D voxels; unset
/// cells let the rainbow backdrop show through.
struct Bitmap: Equatable {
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
}
