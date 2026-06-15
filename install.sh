#!/bin/bash
# Install the freshly-built app into /Applications so macOS will scan it
# for extensions. Wallpaper providers (and other extension points) are
# only discovered for apps living in canonical install locations -
# launching from .build/ won't register the embedded .appex.
#
# Usage: ./build.sh && ./install.sh

set -euo pipefail

APP_NAME="Geneva"
EXT_NAME="GenevaExtension"
SRC=".build/app/$APP_NAME.app"
DST="/Applications/$APP_NAME.app"

if [ ! -d "$SRC" ]; then
    echo "$SRC not found. Run ./build.sh first." >&2
    exit 1
fi

echo "Stopping any running $APP_NAME..."
pkill -f "$APP_NAME.app" || true
sleep 1

echo "Installing to $DST..."
rm -rf "$DST"
cp -R "$SRC" "$DST"

# Register the embedded extension with PluginKit directly. This is what makes
# Geneva show up in System Settings > Wallpaper, and it does it with no window
# (unlike launching the host app). Skipping this entirely - or replacing the
# whole bundle without re-registering - can leave the extension deregistered
# and missing from the picker (`pluginkit -mv | grep geneva` to check).
echo "Registering extension with PluginKit..."
pluginkit -a "$DST/Contents/Extensions/$EXT_NAME.appex" || true

# The extension runs in its own process, spawned by WallpaperAgent independently
# of the host app. If one is already running it's the OLD binary, and the agent
# keeps it alive across the bundle swap - so an install silently leaves stale
# code on the desktop (this bit us repeatedly). Bounce the agent once: on
# relaunch it re-acquires the active wallpaper and spawns a fresh extension that
# loads the new Mach-O off disk.
#
# Caveats learned the hard way: this is best-effort, not guaranteed. The agent's
# re-acquire is nondeterministic, and if the display is asleep (or you bounce it
# repeatedly in quick succession) RunningBoard's crash/relaunch backoff can stop
# it respawning the extension at all. If the desktop doesn't come back within
# ~30s, just re-select Geneva in System Settings > Wallpaper - that always works.
echo "Bouncing WallpaperAgent to load the new binary..."
pkill -f "$EXT_NAME.appex" 2>/dev/null || true
killall WallpaperAgent 2>/dev/null || true

echo
echo "Done. If the desktop doesn't refresh in ~30s, re-select Geneva in"
echo "System Settings > Wallpaper. Watch the extension live with:"
echo "  log stream --predicate 'subsystem == \"ph.inze.geneva\"'"
