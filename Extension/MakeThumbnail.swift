// One-shot tool: write a placeholder thumbnail PNG to the path given as
// argv[1]. Run from build.sh, the output lands in the .appex's
// Contents/Resources/ where the wallpaper picker can read it.
//
// The thumbnail isn't an actual rendered preview yet (that's M3b's job);
// it's a static gradient with text so the entry is visually identifiable
// in System Settings. Cribbed feel from the M1/M2 backdrop palette.

import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let width = 1024
let height = 576

guard CommandLine.arguments.count >= 2 else {
    print("usage: MakeThumbnail.swift <output.png>")
    exit(2)
}
let outURL = URL(fileURLWithPath: CommandLine.arguments[1])

let cs = CGColorSpaceCreateDeviceRGB()
guard let ctx = CGContext(
    data: nil,
    width: width, height: height,
    bitsPerComponent: 8,
    bytesPerRow: 0,
    space: cs,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else {
    print("CGContext init failed")
    exit(1)
}

// Pastel rainbow-ish gradient, matching the renderer backdrop vibe.
let grad = CGGradient(
    colorSpace: cs,
    colorComponents: [
        1.00, 0.92, 0.96, 1.0,
        0.96, 0.86, 1.00, 1.0,
        0.86, 0.92, 1.00, 1.0,
        0.86, 1.00, 0.96, 1.0,
        1.00, 0.96, 0.86, 1.0,
    ],
    locations: [0, 0.25, 0.5, 0.75, 1.0],
    count: 5
)!
ctx.drawLinearGradient(
    grad,
    start: .zero,
    end: CGPoint(x: 0, y: height),
    options: []
)

// Title text centered.
let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
NSGraphicsContext.current = nsCtx
let style = NSMutableParagraphStyle()
style.alignment = .center
let attr: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 80, weight: .heavy),
    .foregroundColor: NSColor.black.withAlphaComponent(0.55),
    .paragraphStyle: style,
]
let title = NSAttributedString(string: "phosphor-canvas", attributes: attr)
let titleSize = title.size()
title.draw(in: NSRect(
    x: 0,
    y: (CGFloat(height) - titleSize.height) / 2,
    width: CGFloat(width),
    height: titleSize.height
))

guard let image = ctx.makeImage() else {
    print("makeImage failed")
    exit(1)
}
guard let dest = CGImageDestinationCreateWithURL(
    outURL as CFURL,
    UTType.png.identifier as CFString,
    1, nil
) else {
    print("CGImageDestinationCreateWithURL failed")
    exit(1)
}
CGImageDestinationAddImage(dest, image, nil)
guard CGImageDestinationFinalize(dest) else {
    print("CGImageDestinationFinalize failed")
    exit(1)
}
