#!/bin/bash
# Install the freshly-built app into /Applications so macOS will scan it
# for extensions. Wallpaper providers (and other extension points) are
# only discovered for apps living in canonical install locations -
# launching from .build/ won't register the embedded .appex.
#
# Usage: ./build.sh && ./install.sh

set -euo pipefail

APP_NAME="PhosphorCanvas"
SRC=".build/app/$APP_NAME.app"
DST="/Applications/$APP_NAME.app"

if [ ! -d "$SRC" ]; then
    echo "$SRC not found. Run ./build.sh first." >&2
    exit 1
fi

echo "Stopping any running $APP_NAME..."
pkill -f "$APP_NAME" || true
sleep 1

echo "Installing to $DST..."
rm -rf "$DST"
cp -R "$SRC" "$DST"

echo "Launching..."
open "$DST"

EXT_LOG="$HOME/Library/Containers/dev.phinze.phosphor-canvas.Extension/Data/Documents/phosphor-canvas-extension.log"
echo "Done. Extension log:  $EXT_LOG"
echo "                      tail -F $EXT_LOG"
