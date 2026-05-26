// Runtime-built XPC reply types.
//
// WallpaperExtensionKit is dlopen-loaded; we don't have headers for its
// XPC types. For settings we go through an NSKeyedArchiver class-remap
// (see CodableShims), but the simpler payloads in the render path -
// WallpaperRemoteContextXPC, WallpaperSnapshotXPC - just wrap a single
// fixed-layout value. We allocate the real Obj-C class via
// `class_createInstance` and write the value straight into the ivar slot.
//
// The standard NSXPCConnection encoding takes it from there.

import Foundation

/// Build a `WallpaperRemoteContextXPC` carrying the given `CAContext.contextId`.
///
/// The real class has a `box` ivar holding a `WallpaperExtensionRemoteContext`
/// struct whose only field is the UInt32 context id. We look up the ivar
/// offset by name and fall back to 8 (past the isa pointer on 64-bit) if
/// the runtime introspection comes up empty.
func createRemoteContextXPC(contextId: UInt32) -> AnyObject? {
    guard let realClass = objc_getClass("WallpaperRemoteContextXPC") as? AnyClass,
          let raw = class_createInstance(realClass, 0)
    else {
        extensionLog("  [Remote] could not create WallpaperRemoteContextXPC")
        return nil
    }

    let obj = raw as AnyObject
    let ptr = Unmanaged.passUnretained(obj).toOpaque()
    let offset: Int = if let ivar = class_getInstanceVariable(realClass, "box") {
        ivar_getOffset(ivar)
    } else {
        8
    }
    ptr.advanced(by: offset).storeBytes(of: contextId, as: UInt32.self)
    return obj
}
