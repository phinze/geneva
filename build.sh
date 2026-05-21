#!/bin/bash
set -euo pipefail

APP_NAME="PhosphorCanvas"
BUILD_DIR=".build/app"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
CONTENTS="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS/MacOS"
RESOURCES="$CONTENTS/Resources"
TARGET="arm64-apple-macosx26.0"

rm -rf "$BUILD_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES"

# Shaders compile at runtime via MTLDevice.makeLibrary(source:), so we just
# ship the .metal file as a Resource. This avoids the Metal Toolchain
# dependency (a separately-downloaded Xcode component).
cp Shaders.metal "$RESOURCES/Shaders.metal"

# Compile Swift sources into the app executable.
echo "Compiling Swift..."
xcrun -sdk macosx swiftc \
    -target "$TARGET" \
    -O \
    -parse-as-library \
    -o "$MACOS_DIR/$APP_NAME" \
    App.swift \
    RendererView.swift \
    Renderer.swift \
    PhosphorCanvas.swift \
    Sprite.swift \
    DigitFont.swift \
    Bitmap.swift

# Bundle metadata.
cp Info.plist "$CONTENTS/Info.plist"
echo -n "APPL????" > "$CONTENTS/PkgInfo"

# Ad-hoc sign so it can launch on the local machine.
echo "Signing..."
codesign --force --sign - "$APP_BUNDLE"

echo "Build complete: $APP_BUNDLE"
echo "Run with: open $APP_BUNDLE"
