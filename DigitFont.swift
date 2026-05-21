import simd

/// Hand-authored 5x7 pixel font, just enough glyphs to render clocks and dates.
/// Each glyph is a 7-row array of 5-char strings; `#` marks a set pixel,
/// anything else is unset.
enum DigitFont {
    static let glyphWidth = 5
    static let glyphHeight = 7
    /// Horizontal gap between glyphs.
    static let tracking = 1

    private static let glyphs: [Character: [String]] = [
        "0": [
            ".###.",
            "#...#",
            "#..##",
            "#.#.#",
            "##..#",
            "#...#",
            ".###.",
        ],
        "1": [
            "..#..",
            ".##..",
            "..#..",
            "..#..",
            "..#..",
            "..#..",
            ".###.",
        ],
        "2": [
            ".###.",
            "#...#",
            "....#",
            "...#.",
            "..#..",
            ".#...",
            "#####",
        ],
        "3": [
            "#####",
            "...#.",
            "..#..",
            "...#.",
            "....#",
            "#...#",
            ".###.",
        ],
        "4": [
            "...#.",
            "..##.",
            ".#.#.",
            "#..#.",
            "#####",
            "...#.",
            "...#.",
        ],
        "5": [
            "#####",
            "#....",
            "####.",
            "....#",
            "....#",
            "#...#",
            ".###.",
        ],
        "6": [
            "..##.",
            ".#...",
            "#....",
            "####.",
            "#...#",
            "#...#",
            ".###.",
        ],
        "7": [
            "#####",
            "....#",
            "...#.",
            "..#..",
            ".#...",
            ".#...",
            ".#...",
        ],
        "8": [
            ".###.",
            "#...#",
            "#...#",
            ".###.",
            "#...#",
            "#...#",
            ".###.",
        ],
        "9": [
            ".###.",
            "#...#",
            "#...#",
            ".####",
            "....#",
            "...#.",
            ".##..",
        ],
        ":": [
            ".....",
            ".....",
            "..#..",
            ".....",
            "..#..",
            ".....",
            ".....",
        ],
        "/": [
            "....#",
            "....#",
            "...#.",
            "..#..",
            ".#...",
            "#....",
            "#....",
        ],
        "-": [
            ".....",
            ".....",
            ".....",
            "#####",
            ".....",
            ".....",
            ".....",
        ],
        " ": [
            ".....",
            ".....",
            ".....",
            ".....",
            ".....",
            ".....",
            ".....",
        ],
    ]

    /// Width in pixels of a rendered string (no leading/trailing padding).
    static func measure(_ string: String) -> SIMD2<Int> {
        let n = string.count
        if n == 0 { return SIMD2(0, 0) }
        return SIMD2(n * glyphWidth + (n - 1) * tracking, glyphHeight)
    }

    /// Paint `string` into `bitmap` with its top-left at `origin`. Glyphs that
    /// aren't in the table render as blanks (so the cursor still advances and
    /// layouts stay stable).
    static func draw(
        _ string: String,
        into bitmap: inout Bitmap,
        at origin: SIMD2<Int>,
        color: SIMD4<Float>
    ) {
        var x = origin.x
        let y = origin.y
        let advance = glyphWidth + tracking
        for ch in string {
            if let glyph = glyphs[ch] {
                for (row, line) in glyph.enumerated() {
                    let py = y + row
                    guard py >= 0, py < bitmap.height else { continue }
                    for (col, pix) in line.enumerated() where pix == "#" {
                        let px = x + col
                        if px >= 0, px < bitmap.width {
                            bitmap.set(x: px, y: py, color: color)
                        }
                    }
                }
            }
            x += advance
        }
    }
}
