# geneva notes & direction

Running scratchpad for findings and where we're headed. Not a spec.

## 2026-06-15: performance + render-loop direction

### What landed this session

- **Wallpaper extension CPU: ~10% to ~0.1% of a core.**
  - Geometry rebuilds now gated on actual pixel changes (`Bitmap` is
    `Equatable`; `GenevaCanvas.version` advances only when a tick changes
    content), so vertex buffers rebuild ~1x/sec instead of every frame.
  - `CAMetalDisplayLink` capped to 15fps via `preferredFrameRateRange`
    (`Renderer.frameRate`). All visible motion is shader-driven from the
    time uniform, so frames still render every tick.
- **`install.sh`**: registers the appex via `pluginkit -a`, bounces
  WallpaperAgent to re-acquire with the new binary, no demo window.
- **`tools/cpustat.swift`**: prints a process's %CPU via `proc_pid_rusage`
  (no entitlement, no task port), since macOS 26 entitlement-gates
  `ps -o cputime` and `top` needs task ports we can't get under sandbox.

### Key findings

- **Apple's WallpaperMacintoshExtension measures 0.0% CPU** after its intro
  camera animation finishes: it fully *parks* (stops the display link).
  Our continuous hue drift is therefore a deliberate divergence from Apple,
  not an imitation.
- **Occlusion pausing: dropped.** Not worth it for this usage (we don't
  fullscreen; the menubar peek keeps the gradient partly visible almost
  always). And occlusion isn't delivered to the extension anyway: the XPC
  `handleNotification` channel only carries things like
  `com.apple.wallpaper.hostDidWake`, with no occlusion signal and no public
  list of names. True occlusion would need host-app `CGWindowList` polling.
- **Display sleep is easy if we want it.** `NSWorkspace`
  `screensDidSleep`/`screensDidWake` *do* fire inside the extension, so a
  display-sleep pause is small and self-contained (no host-app plumbing).
- **Render driver.** Profiling showed ~72% of per-callback CPU is
  `CAMetalDisplayLink`'s own SkyLight vsync phase-locking
  (`power_state()` / `align_phase_locked()` -> `SLSDisplayStatusQuery` ->
  mach round-trips), not our rendering. Comparable OSS engines (phosphene,
  waraq) don't use a display link at all; they drive render-on-demand off a
  timer. waraq targets 30fps for procedural scenes, so our 15 is conservative.

### Direction: park-and-nudge render loop

- Move from a continuous `CAMetalDisplayLink` to **render-on-demand**: a
  scheduler wakes at the next interesting moment, renders a short eased
  transition, then parks. Gets us to genuine ~0% and drops the SkyLight
  per-callback overhead. The `version`/content-change machinery already fits.
- **Workday gradient.** Full hue cycle over ~a workday (~8h), nudged every
  ~15 min (~11 deg/step), each nudge eased over ~1s so it's smooth if
  witnessed and parked between. A few hundred frames/day, effectively 0%.
  - Note: the current shader cycles the full wheel every ~60s
    (`t * 1.0/60.0`), far faster than the "alive over a workday" intent.
    Slow it way down as part of this.
- Add the **display-sleep pause** as the one always-on safe optimization.

### Subject ideas (the clock demo was arbitrary)

Decouple "life" (the gradient) from "function" (the foreground). With the
gradient as the slow heartbeat, the subject can be static or low-frequency.

- **Leading idea:** a classic-Mac-style **sunrise/sunset pixel arc** that
  reflects the day's progress (sun position along an arc by time of day).
  Slightly live, parks between updates, very on-theme.
- Maybe **WeatherKit**-driven rendering (sky/conditions). Adds a data
  dependency + entitlement.
- Simpler fallbacks: HH:mm clock (Geneva font, wakes 1/min), a static Happy
  Mac, or a classic desktop dither pattern.

### Open decisions

- Subject: ambient art vs functional (clock) vs data-driven (sun arc / weather).
- Workday gradient cycle length and nudge cadence.
- Whether to keep any continuous motion at all, or fully park like Apple.
