# geneva

A macOS wallpaper engine that renders 2D pixel art with the tilted-3D-voxel
aesthetic of Apple's "Macintosh" wallpaper. The public API is "here is a 2D
pixel buffer," and you get a live desktop wallpaper that looks like a System 6
screen extruded into 3D, floating over a slowly shifting rainbow gradient.
Named after the classic Mac bitmap font Apple's own scripts still reference
when they want to draw a clock in System-6 style — perfect spiritual
ancestor for a wallpaper engine extruding the same aesthetic into 3D.

## Two ancestors, two contributions

This project sits on top of two existing things.

**phosphene** (github.com/kageroumado/phosphene) solved the hard system-side
problem: how a third-party process registers as a wallpaper provider on
modern macOS, via the private `WallpaperExtensionKit` framework, using
`dlopen` and Mirror-based reflection to talk to it over XPC. We adopt that
integration pattern wholesale. We do NOT adopt their renderer; phosphene
plays video files via `AVSampleBufferDisplayLayer`, and we render with our
own Metal pipeline.

**Apple's `WallpaperMacintoshExtension.appex`** (at
`/System/Library/ExtensionKit/Extensions/WallpaperMacintoshExtension.appex`)
showed us the visual technique. We poked at the bundle to understand the
approach; we do not redistribute any of its contents.

What we learned by poking:

- The renderer is a `CAMetalLayer` subclass (`PixelsLayer`) driven by a
  `PixelsRenderer` over `CAMetalDisplayLink`. Not video. Procedural every
  frame.
- The compiled metallib exposes exactly five shader entry points:
  `pixelVertex`, `pixelFragment`, `shadowFragment`, `backgroundVertex`,
  `backgroundFragment`. That's the whole rendering surface.
- The camera tilt is fixed at `22.5°` yaw, `45°` pitch (visible in the
  shipping `.program` files). Each 2D pixel becomes a small 3D quad
  rendered at that angle with a separate shadow pass.
- The background is a slowly shifting rainbow gradient, rendered by the
  `backgroundVertex`/`backgroundFragment` shader pair. Not a static color,
  not a noise field. A gentle hue rotation across the full backdrop. This
  is doing a lot of the "alive but calm" feeling the Macintosh wallpaper
  has.
- Apple ships a custom DSL (`.program` files) for choreographing the
  Macintosh-themed scenes. It has primitives like `camera to X, Y`,
  `scroll to X, Y over N seconds`, `mouse click`, `add time at X, Y name
  "Geneva12"`. We do not reimplement this DSL. Our public API is direct
  rendering instead.
- Fonts and cursors in the bundle are the actual classic Mac binary
  resources (NFNT, CURS, acur). These formats are public, but we recreate
  any assets we want from scratch rather than copying Apple's.

## Architecture

Two products built from one source tree:

- `Geneva.app` — host menu bar app. Manages what the wallpaper
  draws, settings, preview.
- `GenevaExtension.appex` — the wallpaper extension. Embedded
  inside the host app at `Contents/PlugIns/`. Registers with the system as
  a wallpaper provider via the phosphene-style `WallpaperExtensionKit`
  integration. Owns the Metal pipeline.

Shared `Renderer/` directory: Swift renderer scaffolding plus `.metal`
shader sources. The shaders are compiled to a `default.metallib` by
`xcrun -sdk macosx metal` + `metallib` during `build.sh`.

No Xcode project. Build is hand-rolled `swiftc` + bundle assembly +
codesign, following the pattern from `mirendev/around`. `Package.swift`
exists only as a SourceKit-LSP hint for editor integration.

## Design constraints

These are the load-bearing aesthetic decisions. Violating them turns this
from "an Apple-quality wallpaper engine" into "a screen recorder."

- **Vector, not raster.** Every frame is composed procedurally at native
  display resolution. No downscaled framebuffers, no upsampled video, no
  pre-rendered sprite sheets that lose definition at zoom. The whole
  point of the tilted-pixel look is that each pixel-as-voxel stays
  crisp-edged at any camera distance. If we ever find ourselves rendering
  to a smaller buffer and scaling up, we've lost the plot.
- **Rainbow backdrop.** The background is always a slowly shifting hue
  gradient, mirroring Apple's wallpaper. It should cycle gently enough
  that you don't notice the motion unless you watch for it, but fast
  enough that the desktop feels alive over a workday.
- **No video codecs in the hot path.** We have an `AVFoundation`-shaped
  hammer (phosphene's), and we are not using it. If a feature seems to
  want video, we're solving the wrong problem.

## Toolchain

Nix flake provides side tooling only. Swift comes from system Xcode CLT.
The `shellHook` unsets `SDKROOT` and `DEVELOPER_DIR` so nix never
interferes with the toolchain that resolves `swiftc`, `metal`, `metallib`,
`codesign`. Same pattern as `mirendev/around`.

Confirmed working: Swift 6.3.1, Target `arm64-apple-macosx26.0`, SDK
26.4.1, from `/Library/Developer/CommandLineTools`.

Two build constraints found the hard way during M3a. The dev shell's
xcbuild stub shadows `xcrun` and refuses to resolve `-sdk macosx`, so
`build.sh` calls bare `swiftc`/`swift` (which route through
`xcode-select` via `/usr/bin/`). And the extension binary's entry point
must be `_NSExtensionMain` from Foundation, not Swift's default `_main`
— that's the symbol that bootstraps the AppExtension runtime, finds
the `@main` type via `__swift_as_entry` metadata, and starts the XPC
accept loop. Xcode's app-extension product type sets
`LD_ENTRY_POINT = _NSExtensionMain` automatically; with hand-rolled
`swiftc` we pass `-Xlinker -e -Xlinker _NSExtensionMain`. Without it,
`init()` runs but the runtime aborts before `accept(connection:)` is
ever reached.

## Milestones

1. **M1 — Standalone renderer.** SwiftUI window hosting a `CAMetalLayer`
   running the five-shader pipeline against a hard-coded 2D bitmap. The
   visual proves out before we touch wallpaper integration.
2. **M2 — `GenevaCanvas` API.** A clean Swift type that takes 2D pixel
   writes and renders them tilted-3D. Includes a built-in live clock/date
   sprite, the obvious Macintosh-flavored demo.
3. **M3 — Wallpaper extension.** Adopt phosphene's integration pattern.
   Build the `.appex`, embed it, register as a wallpaper provider, ship
   the canvas to the desktop instead of a window. Split into:
   - **M3a — Scaffold.** Extension target, codesign, dlopen, Info.plist,
     XPC handler stubs, settings provider that returns a placeholder
     entry to the picker. Picker shows us; selecting us doesn't paint
     anything yet. Done.
   - **M3b — Cross-process render pipe.** Real `acquire()` that creates
     a `CAContext.remoteContext()`, hangs a `CALayer` off it, wraps the
     `contextId` in a `WallpaperRemoteContextXPC` (same NSKeyedArchiver
     class-remap as settings), and replies. Plus `invalidate()` for
     cleanup and `snapshot()` for the picker preview. Painting a flat
     color counts. This is the hard one.
   - **M3c — Real renderer in the extension.** Lift the M1/M2 Metal
     pipeline out of `RendererView.swift` and instantiate it
     server-side, `CAMetalLayer` as a child of `caContext.layer`. The
     `GenevaCanvas` API and clock sprite come along unchanged. Done
     when the clock ticks live on the desktop.
   - **M3d — Real `snapshot()`.** Live IOSurface-backed render so the
     picker preview tile shows current content (instead of the static
     rainbow placeholder) and the agent stops spamming
     WallpaperExtensionError 2. The Renderer's per-frame render pass
     extracted into a shared helper so display-link and one-shot
     snapshot share the code path. Screen saver dropped from M3d scope:
     the Custom screen-saver picker only enumerates legacy `.saver`
     bundles, not ExtensionFoundation wallpaper extensions; Automatic
     mode reuses our desktop extension which is functionally
     equivalent.

## What we won't do

- Reimplement Apple's `.program` DSL. It's cute but the renderer is the
  fun part, and a direct rendering API is more flexible.
- Redistribute Apple's bundle contents (shaders, fonts, cursor data,
  PNGs). Everything in this repo is original or recreated from public
  spec.
- Use private API surface beyond what phosphene already established.
  `WallpaperExtensionKit` is the line; nothing else under
  `/System/Library/PrivateFrameworks/` gets called.

## Debugging

(TBD — likely the same unified logging pattern as `around` once we have
something running, with a subsystem like `ph.inze.geneva`.)
