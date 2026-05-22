// Extension entry point.
//
// macOS discovers wallpaper extensions by walking `Contents/Extensions/`
// of installed apps that have been launched at least once. Our host app's
// only job in that respect is to exist and be launched; the extension
// itself is what registers as a wallpaper provider.
//
// Pattern lifted from phosphene: @main on a class conforming to
// `AppExtension`, init() dlopens the private WallpaperExtensionKit
// framework so the Obj-C runtime knows about the XPC type classes, and
// `configuration` returns an `AppExtensionConfiguration` that handles
// incoming XPC connections from WallpaperAgent.

import AppKit
import ExtensionFoundation
import Foundation

@main
final class PhosphorCanvasExtension: NSObject, AppExtension {
    override required init() {
        super.init()

        let frameworkPath = "/System/Library/PrivateFrameworks/WallpaperExtensionKit.framework/WallpaperExtensionKit"
        if let handle = dlopen(frameworkPath, RTLD_LAZY) {
            // Intentionally leak the handle so the framework stays
            // resident for the life of the process.
            _ = handle
            extensionLog("INIT pid=\(ProcessInfo.processInfo.processIdentifier) framework loaded")
        } else {
            let err = String(cString: dlerror())
            extensionLog("INIT pid=\(ProcessInfo.processInfo.processIdentifier) dlopen failed: \(err)")
        }
    }

    var configuration: some AppExtensionConfiguration {
        WallpaperExtensionConfig()
    }
}
