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
    let darkIcon: UIImage?

    var isRunning: Bool { running != nil }
    var isHidden: Bool { running?.isHidden ?? false }

    func icon(for traits: UITraitCollection) -> UIImage? {
        if traits.userInterfaceStyle == .dark {
            return darkIcon ?? icon
        }
        return icon ?? darkIcon
    }

    var container: String? {
        if let running { return running.appUUID }
        return installed?.currentContainerUUID
    }

    var relativeBundlePath: String? {
        if let path = pin?.relativeBundlePath, !path.isEmpty { return path }
        if let path = running?.relativeBundlePath, !path.isEmpty { return path }
        return installed?.relativeBundlePath
    }

    var isShared: Bool {
        installed?.isShared ?? pin?.isShared ?? false
    }

    var bundleIdentifier: String? {
        if let value = installed?.bundleIdentifier, !value.isEmpty { return value }
        if let value = running?.bundleIdentifier, !value.isEmpty { return value }
        return nil
    }
}
