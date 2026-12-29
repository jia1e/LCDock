import UIKit

/// A row in the open dock.  A pinned app and its running window are
/// deliberately the same row: the pin owns the ordering slot, while
/// the optional window supplies live state and window actions.
struct DockEntry {
    let id: String
    let pin: PinnedApp?
    let running: RunningWindow?
    let installed: InstalledApp?
    let title: String
    let icon: UIImage?

    var isPinned: Bool { pin != nil }
    var isRunning: Bool { running != nil }
    var isHidden: Bool { running?.isHidden ?? false }
    var isMaximized: Bool { running?.isMaximized ?? false }

    var container: String? {
        if let running { return running.appUUID }
        if let container = pin?.container, !container.isEmpty { return container }
        return installed?.dataUUID
    }

    var relativeBundlePath: String? {
        if let path = pin?.relativeBundlePath, !path.isEmpty { return path }
        if let path = running?.relativeBundlePath, !path.isEmpty { return path }
        return installed?.relativeBundlePath
    }

    var isShared: Bool {
        if let pin { return pin.isShared }
        return installed?.isShared ?? false
    }

    var bundleIdentifier: String? {
        if let value = pin?.bundleIdentifier, !value.isEmpty { return value }
        if let value = running?.bundleIdentifier, !value.isEmpty { return value }
        return installed?.bundleIdentifier
    }
}

enum DockCommand {
    case togglePin
    case window
    case fullscreen
    case hide
    case quit
    case settings
    case dataFolder
}
