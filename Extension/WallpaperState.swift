// In-process state for active wallpaper surfaces.
//
// Each `acquire()` from WallpaperAgent gives us a unique wallpaper UUID
// and asks us to produce a CAContext to composite into. We hold the
// CAContext + root CALayer here so they stay alive across the reply, and
// `invalidate()` looks the entry up by UUID to release it.
//
// Single shared instance: the extension process runs one provider, but
// the system can acquire several surfaces simultaneously (multi-monitor,
// preview + live, etc.), so the keyed map matters.

import Foundation
import QuartzCore

struct ActiveWallpaper {
    let caContext: CAContext
    let rootLayer: CALayer
    /// Held so the render loop keeps firing across the acquire→invalidate
    /// lifetime. Nil for surfaces that don't need a live renderer (e.g.
    /// snapshot-only previews, future-us).
    let renderer: Renderer?
    let canvas: PhosphorCanvas?
}

final class WallpaperState: @unchecked Sendable {
    static let shared = WallpaperState()

    private let lock = NSLock()
    private var byID: [String: ActiveWallpaper] = [:]

    func store(_ active: ActiveWallpaper, wallpaperID: String) {
        lock.lock()
        defer { lock.unlock() }
        byID[wallpaperID] = active
    }

    func get(wallpaperID: String) -> ActiveWallpaper? {
        lock.lock()
        defer { lock.unlock() }
        return byID[wallpaperID]
    }

    @discardableResult
    func remove(wallpaperID: String) -> ActiveWallpaper? {
        lock.lock()
        defer { lock.unlock() }
        return byID.removeValue(forKey: wallpaperID)
    }

    var activeCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return byID.count
    }
}
