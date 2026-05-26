# geneva

A macOS wallpaper engine that renders 2D pixel art as tilted-3D voxels, in the
visual style of Apple's "Macintosh" wallpaper. Named after the classic Mac
bitmap font whose ghost haunts the whole aesthetic.

You write to a 2D pixel buffer. Geneva extrudes each pixel into a small 3D
quad, tilts the camera, drops a shadow, and renders the whole thing over a
slowly shifting rainbow backdrop. Every frame is composed fresh at
native resolution, so the pixels stay vector-crisp instead of turning into
rasterized video mush. The aesthetic is classic Mac System 6 viewed from a
slight angle, with the warmth of CRT phosphor.

![Geneva running the built-in clock demo](Extension/thumbnail.png)

## Status

Early. See `CLAUDE.md` for the project's architecture notes and the
reverse-engineering we did of Apple's `WallpaperMacintoshExtension` to figure
out what shape this should take.

## Building

Requires macOS 26+ on Apple Silicon with Xcode Command Line Tools
(Swift 6+, macOS 26 SDK).

```bash
direnv allow  # loads the nix devShell if you have nix
./build.sh    # compiles, assembles the bundle, signs
```

The nix flake provides side tooling (swiftlint, swift-format). Swift itself
comes from the system Xcode CLT. The flake's `shellHook` deliberately unsets
`SDKROOT` and `DEVELOPER_DIR` to keep nix out of the toolchain path.

## Acknowledgments

- [phosphene](https://github.com/kageroumado/phosphene) for working out how a
  third-party process registers as a wallpaper provider via the private
  `WallpaperExtensionKit` framework.
- Apple's `WallpaperMacintoshExtension`, whose Metal pipeline structure
  (pixel vertex/fragment, shadow, background) and `.program` DSL gave us the
  blueprint for the visual style.
