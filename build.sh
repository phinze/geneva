#!/bin/bash
set -euo pipefail

APP_NAME="Geneva"
EXT_NAME="GenevaExtension"
BUILD_DIR=".build/app"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
CONTENTS="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS/MacOS"
RESOURCES="$CONTENTS/Resources"
PLUGINS_DIR="$CONTENTS/Extensions"
EXT_BUNDLE="$PLUGINS_DIR/$EXT_NAME.appex"
EXT_CONTENTS="$EXT_BUNDLE/Contents"
EXT_MACOS="$EXT_CONTENTS/MacOS"
TARGET="arm64-apple-macosx26.0"

rm -rf "$BUILD_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES" "$EXT_MACOS"

# Shaders compile at runtime via MTLDevice.makeLibrary(source:), so we just
# ship the .metal file as a Resource. This avoids the Metal Toolchain
# dependency (a separately-downloaded Xcode component).
cp Shaders.metal "$RESOURCES/Shaders.metal"

# --- Host app ---------------------------------------------------------------

echo "Compiling host app..."
# Bare `swiftc` (not `xcrun -sdk macosx swiftc`) — the nix dev shell prepends
# an xcbuild `xcrun` shim that doesn't know about system SDKs and refuses to
# resolve `-sdk macosx`. `/usr/bin/swiftc` is an Xcode CLT stub that routes
# through `xcode-select` and Just Works. Same pattern as mirendev/around.
swiftc \
    -target "$TARGET" \
    -O \
    -parse-as-library \
    -o "$MACOS_DIR/$APP_NAME" \
    App.swift \
    RendererView.swift \
    Renderer.swift \
    GenevaCanvas.swift \
    Sprite.swift \
    DigitFont.swift \
    Bitmap.swift

cp Info.plist "$CONTENTS/Info.plist"
echo -n "APPL????" > "$CONTENTS/PkgInfo"

# --- Wallpaper extension ---------------------------------------------------

echo "Compiling extension..."
# Entry point must be `_NSExtensionMain` (Foundation), not Swift's default
# `_main`. That's the runtime hook that reads the binary's AppExtension
# metadata sections, finds the @main type, and starts the XPC accept loop.
# Without it, our `init()` runs but extensionkit's type lookup fails and
# the process voluntarily exits before `accept(connection:)` is ever called.
# Xcode's app-extension product type sets `LD_ENTRY_POINT = _NSExtensionMain`
# automatically; with bare swiftc we pass it through to the linker by hand.
swiftc \
    -target "$TARGET" \
    -O \
    -parse-as-library \
    -application-extension \
    -import-objc-header Extension/Bridging.h \
    -Xlinker -e -Xlinker _NSExtensionMain \
    -o "$EXT_MACOS/$EXT_NAME" \
    Extension/Extension.swift \
    Extension/ExtensionConfig.swift \
    Extension/ExtensionLog.swift \
    Extension/XPCHandler.swift \
    Extension/SettingsProvider.swift \
    Extension/CodableShims.swift \
    Extension/RuntimeHelpers.swift \
    Extension/WallpaperState.swift \
    Renderer.swift \
    GenevaCanvas.swift \
    Sprite.swift \
    DigitFont.swift \
    Bitmap.swift

cp Extension/Info.plist "$EXT_CONTENTS/Info.plist"
echo -n "XPC!????" > "$EXT_CONTENTS/PkgInfo"

# Shaders need to be in the extension's bundle too — Renderer loads them
# via Bundle.main, which inside the extension process is the .appex.
mkdir -p "$EXT_CONTENTS/Resources"
cp Shaders.metal "$EXT_CONTENTS/Resources/Shaders.metal"

# Picker thumbnail. Pre-rendered cap of the windowed-host-app renderer
# (1024×674, clock visible, title-bar cropped) committed at
# Extension/thumbnail.png. To refresh: rebuild + install, screencap the
# host window, crop title bar, drop in place.
cp Extension/thumbnail.png "$EXT_CONTENTS/Resources/thumbnail.png"

# --- Sign -------------------------------------------------------------------

# Sign the extension first, then the app deep so the host's signature
# covers the embedded plug-in.
echo "Signing extension..."
codesign --force --sign - \
    --entitlements Extension/Entitlements.plist \
    "$EXT_BUNDLE"

# Shallow sign the app so we don't recurse into the extension and
# overwrite its entitlements. The extension is already signed; the
# app's seal will cover it via the Resources hash.
echo "Signing app..."
codesign --force --sign - "$APP_BUNDLE"

echo "Build complete: $APP_BUNDLE"
echo "Extension:     $EXT_BUNDLE"
echo "Run with: open $APP_BUNDLE"
