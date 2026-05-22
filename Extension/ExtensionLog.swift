import Foundation
import os

/// The extension process is invoked by `WallpaperAgent` out-of-band, so
/// stdout/stderr land nowhere useful. We use os_log so writes land in
/// the unified log immediately (no buffering, no risk of losing entries
/// when the process is interrupted). Tail with:
///
///     log stream --predicate 'subsystem == "dev.phinze.phosphor-canvas"'
private let logger = Logger(subsystem: "dev.phinze.phosphor-canvas", category: "extension")

func extensionLog(_ message: String) {
    logger.log("\(message, privacy: .public)")
}
