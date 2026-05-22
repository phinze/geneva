// Build the WallpaperSettingsViewModelsXPC payload that the picker reads.
//
// The flow: build a Codable graph (SettingsViewModels) that mirrors the
// real type's encoding, archive it via NSKeyedArchiver with a wrapper
// class, then swap the wrapper class name to "WallpaperSettingsViewModelsXPC"
// at unarchive time so the system gets back an instance of the real type.
//
// M3a placeholder: one group, one item, a static gradient thumbnail
// shipped in the appex's Resources directory. M3b will replace this with
// real renderable choices.

import AppKit
import Foundation

func buildSettingsViewModelsXPC() -> AnyObject? {
    let bundleID = Bundle.main.bundleIdentifier ?? "dev.phinze.phosphor-canvas.Extension"
    let thumbnailURL = Bundle.main.url(forResource: "thumbnail", withExtension: "png")
        ?? URL(fileURLWithPath: "/")

    let choiceID = ChoiceID(
        id: "phosphor-canvas-placeholder",
        descriptor: ChoiceIDDescriptor(
            provider: ChoiceProviderID(rawValue: bundleID),
            identifier: "placeholder",
            files: [],
            configuration: Data("placeholder".utf8)
        )
    )

    let choice = ChoiceDescriptor(
        id: choiceID,
        provider: ChoiceProviderID(rawValue: bundleID),
        identifier: "placeholder",
        name: "Phosphor Canvas",
        localizedDescription: "Tilted-3D pixel art wallpaper (M3a placeholder)",
        thumbnail: .image(url: thumbnailURL),
        isDownloaded: true,
        options: []
    )

    let item = SettingsItem(
        id: choiceID,
        localizedName: "Phosphor Canvas",
        thumbnail: .image(url: thumbnailURL),
        choice: choice,
        contentBadge: .dynamic,
        showInTopLevel: true,
        sortOrder: 0,
        disposability: .none
    )

    let group = SettingsGroup(
        id: GroupID(id: "phosphor-canvas"),
        items: [item],
        localizedName: "Phosphor Canvas",
        disposability: .none,
        sortOrder: -100,
        sortID: GroupSortID(id: "com.apple.wallpaper.aerials"),
        allChoiceID: nil,
        shouldHideItemLabels: false,
        contextMenu: nil,
        thumbnail: nil
    )

    let viewModels = SettingsViewModels(
        desktop: SettingsViewModel(
            groups: [group],
            refreshPolicy: .default,
            isModificationDisabled: false
        ),
        screenSaver: nil
    )

    return remapToRealXPC(viewModels)
}

/// Archive `viewModels` wrapped in our shim class, then unarchive with the
/// class name remapped to the real `WallpaperSettingsViewModelsXPC`. The
/// real type's `init(coder:)` decodes the same Codable structure we just
/// encoded, so the result is a fully-formed instance of the real class.
private func remapToRealXPC(_ viewModels: SettingsViewModels) -> AnyObject? {
    let shim = ShimViewModelsXPC(value: viewModels)

    let data: Data
    do {
        data = try NSKeyedArchiver.archivedData(withRootObject: shim, requiringSecureCoding: false)
    } catch {
        extensionLog("  [Remap] archive failed: \(error)")
        return nil
    }

    guard let realClass = objc_getClass("WallpaperSettingsViewModelsXPC") as? AnyClass else {
        extensionLog("  [Remap] WallpaperSettingsViewModelsXPC class not found")
        return nil
    }

    guard let unarchiver = try? NSKeyedUnarchiver(forReadingFrom: data) else {
        extensionLog("  [Remap] failed to create unarchiver")
        return nil
    }
    unarchiver.requiresSecureCoding = false
    unarchiver.decodingFailurePolicy = .setErrorAndReturn
    unarchiver.setClass(realClass, forClassName: "ShimViewModelsXPC")

    let result = unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey)
    if let err = unarchiver.error {
        extensionLog("  [Remap] unarchive error: \(err)")
    }
    unarchiver.finishDecoding()

    return result as AnyObject?
}
