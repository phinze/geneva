// XPC handler.
//
// WallpaperAgent calls these methods over XPC when the user interacts
// with the wallpaper picker, or when macOS needs us to acquire a render
// surface for a display. The remaining no-op methods (downloads,
// migration, shuffle, debug) stay stubbed for now - they're optional
// surface area for features we don't implement.

import Foundation
import QuartzCore

final class WallpaperXPCHandler: NSObject, WallpaperExtensionXPCProtocol {
    var agentProxy: (any WallpaperExtensionProxyXPCProtocol)?

    // MARK: - Lifecycle

    func acquire(withId id: Any?, request: Any?, reply: @escaping @Sendable (Any?, (any Error)?) -> Void) {
        let wallpaperID = extractUUID(from: id)
        let (destSize, scaleFactor, displayID) = parseRequest(request)
        extensionLog("acquire id=\(wallpaperID ?? "nil") size=\(destSize) @\(scaleFactor)x display=\(displayID.map { String($0) } ?? "nil")")

        // Cross-process render surface. WindowServer will composite whatever
        // we hang off `caContext.layer` into the wallpaper compositor.
        var options: [String: Any] = [:]
        if let displayID { options["displayId"] = displayID }
        let caContext: CAContext = if options.isEmpty {
            CAContext.remoteContext() as! CAContext
        } else {
            CAContext.perform(NSSelectorFromString("remoteContextWithOptions:"), with: options)?.takeUnretainedValue() as! CAContext
        }
        guard caContext.contextId != 0 else {
            extensionLog("  acquire: contextId=0, remoteContext creation failed")
            reply(nil, NSError(domain: "PhosphorCanvas", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "CAContext.remoteContext returned id 0",
            ]))
            return
        }

        // M3b placeholder: hot pink flat fill so the desktop visibly changes
        // and we can tell our pipe is the thing painting. M3c replaces this
        // with the real Metal renderer hosted on a CAMetalLayer.
        let rootLayer = CALayer()
        rootLayer.frame = CGRect(origin: .zero, size: destSize)
        rootLayer.contentsScale = scaleFactor
        rootLayer.backgroundColor = CGColor(red: 1.0, green: 0.25, blue: 0.55, alpha: 1.0)

        caContext.layer = rootLayer
        CATransaction.flush()

        if let wallpaperID {
            WallpaperState.shared.store(
                ActiveWallpaper(caContext: caContext, rootLayer: rootLayer),
                wallpaperID: wallpaperID,
            )
        }

        guard let replyObj = createRemoteContextXPC(contextId: caContext.contextId) else {
            reply(nil, NSError(domain: "PhosphorCanvas", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "Failed to build WallpaperRemoteContextXPC",
            ]))
            return
        }

        extensionLog("  acquire OK contextId=\(caContext.contextId) active=\(WallpaperState.shared.activeCount)")
        reply(replyObj, nil)
    }

    func update(withId id: Any?, request: Any?, reply: @escaping @Sendable ((any Error)?) -> Void) {
        extensionLog("update id=\(String(describing: id))")
        reply(nil)
    }

    func invalidate(withId id: Any?, reply: @escaping @Sendable ((any Error)?) -> Void) {
        let wallpaperID = extractUUID(from: id)
        let removed = wallpaperID.flatMap { WallpaperState.shared.remove(wallpaperID: $0) }
        extensionLog("invalidate id=\(wallpaperID ?? "nil") cleaned=\(removed != nil) active=\(WallpaperState.shared.activeCount)")
        reply(nil)
    }

    func snapshot(withId id: Any?, reply: @escaping @Sendable (Any?, (any Error)?) -> Void) {
        extensionLog("snapshot id=\(String(describing: id))")
        reply(nil, nil)
    }

    // MARK: - Settings

    func provideSettingsViewModels(withContentTypes types: Any?, reply: @escaping @Sendable (Any?, (any Error)?) -> Void) {
        extensionLog("provideSettingsViewModels")
        let result = buildSettingsViewModelsXPC()
        if result == nil {
            extensionLog("  built nil view models")
        }
        reply(result, nil)
    }

    // MARK: - Choices

    func addChoiceRequest(withChoiceRequest request: Any?, onBehalfOfProcess process: Any?, reply: @escaping @Sendable (Any?, (any Error)?) -> Void) {
        extensionLog("addChoiceRequest")
        reply(nil, nil)
    }

    func removeChoiceRequest(withChoiceRequest request: Any?, reply: @escaping @Sendable ((any Error)?) -> Void) {
        extensionLog("removeChoiceRequest")
        reply(nil)
    }

    func selectedChoicesDidChange(for id: Any?, reply: @escaping @Sendable ((any Error)?) -> Void) {
        extensionLog("selectedChoicesDidChange")
        reply(nil)
    }

    func invokeContextMenuAction(withMenuItemID menuItemID: Any?, groupItemID: Any?, reply: @escaping @Sendable ((any Error)?) -> Void) {
        extensionLog("invokeContextMenuAction")
        reply(nil)
    }

    // MARK: - Downloads

    func isChoiceDownloaded(with id: Any?, reply: @escaping @Sendable (Bool, (any Error)?) -> Void) {
        reply(true, nil)
    }

    func download(withChoiceID id: Any?, reply: ((any Error)?) -> Void) -> Any? {
        reply(nil)
        return nil
    }

    func pauseDownload(for id: Any?, reply: @escaping @Sendable ((any Error)?) -> Void) {
        reply(nil)
    }

    func cancelDownload(for id: Any?, reply: @escaping @Sendable ((any Error)?) -> Void) {
        reply(nil)
    }

    func resumeDownload(for id: Any?, reply: @escaping @Sendable ((any Error)?) -> Void) {
        reply(nil)
    }

    func removeDownload(for id: Any?, reply: @escaping @Sendable ((any Error)?) -> Void) {
        reply(nil)
    }

    // MARK: - Migration

    func migrateSelectedChoice(for id: Any?, reply: @escaping @Sendable (Any?, (any Error)?) -> Void) {
        reply(nil, nil)
    }

    func migrate(from: Any?, to: Any?, reply: @escaping @Sendable ((any Error)?) -> Void) {
        reply(nil)
    }

    // MARK: - Shuffle

    func skipShuffledContent(withId id: Any?, reply: @escaping @Sendable ((any Error)?) -> Void) {
        reply(nil)
    }

    func canSkipShuffledContent(withId id: Any?, reply: @escaping @Sendable (Bool, (any Error)?) -> Void) {
        reply(false, nil)
    }

    // MARK: - Debug & Notifications

    func handleDebugRequest(for request: Any?, reply: @escaping @Sendable (Any?, (any Error)?) -> Void) {
        reply(nil, nil)
    }

    func handleNotification(withNamed name: Any?, reply: @escaping @Sendable ((any Error)?) -> Void) {
        extensionLog("handleNotification \(name ?? "nil")")
        reply(nil)
    }

    // MARK: - Request parsing
    //
    // WallpaperIDXPC and WallpaperCreationRequestXPC are dlopen-loaded, so
    // we don't have static types for them. Mirror-introspect the runtime
    // shape: ID is a struct wrapping a UUID; CreationRequest has a
    // `destination` struct with `size`, `scaleFactor`, `directDisplayID`.

    private func extractUUID(from id: Any?) -> String? {
        guard let idObj = id as? NSObject else { return nil }
        let desc = String(describing: Mirror(reflecting: idObj).children.first?.value ?? "")
        let pattern = "[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}"
        guard let range = desc.range(of: pattern, options: .regularExpression) else { return nil }
        return String(desc[range])
    }

    private func parseRequest(_ request: Any?) -> (CGSize, CGFloat, UInt32?) {
        var size = CGSize(width: 2560, height: 1440)
        var scale: CGFloat = 2.0
        var displayID: UInt32?
        guard let reqObj = request as? NSObject else { return (size, scale, displayID) }
        for child in Mirror(reflecting: reqObj).children {
            for prop in Mirror(reflecting: child.value).children where prop.label == "destination" {
                for destProp in Mirror(reflecting: prop.value).children {
                    switch destProp.label {
                    case "size": if let v = destProp.value as? CGSize { size = v }
                    case "scaleFactor": if let v = destProp.value as? CGFloat { scale = v }
                    case "directDisplayID": if let v = destProp.value as? UInt32 { displayID = v }
                    default: break
                    }
                }
            }
        }
        return (size, scale, displayID)
    }
}
