import Foundation
import UIKit
import ObjectiveC
import Combine

extension Notification.Name {
    /// Posted after LCDock has rebuilt its view of LiveContainer's app list.
    static let lcdockAppCatalogDidChange = Notification.Name("LCDock.appCatalogDidChange")
}

/// A lightweight view of one LiveContainer app.
///
/// `model` is the real `LCAppModel` object returned by LCUITweakHelper.  The
/// scalar fields exist only to avoid repeated ObjC lookups while building a
/// dock panel; they are rebuilt from the host models whenever the app list
/// changes instead of being persisted as pin snapshots.
struct InstalledApp: Identifiable {
    let model: NSObject
    let relativeBundlePath: String
    let displayName: String
    let bundleIdentifier: String
    let isShared: Bool
    /// The container LC currently has selected for this app.
    let dataUUID: String?
    /// Every container that belongs to this app.  A running window's appUUID is
    /// one of these folder names, not necessarily the default container.
    let containerUUIDs: [String]
    let lightIcon: UIImage?
    let darkIcon: UIImage?

    var id: String { PinnedApp(relativeBundlePath: relativeBundlePath, isShared: isShared).id }

    /// Host's currently selected container, read live when an action needs it.
    /// `dataUUID` is only the value captured when the catalogue was last built.
    var currentContainerUUID: String? {
        if let selected = model.value(forKey: "uiSelectedContainer") as? NSObject,
           selected.responds(to: NSSelectorFromString("folderName")),
           let folder = selected.value(forKey: "folderName") as? String,
           !folder.isEmpty {
            return folder
        }
        return dataUUID
    }

    func icon(for traits: UITraitCollection) -> UIImage? {
        if traits.userInterfaceStyle == .dark {
            return darkIcon ?? lightIcon
        }
        return lightIcon ?? darkIcon
    }
}

/// Installed-app catalogue backed by LiveContainer's Add-on helper.
///
/// LiveContainer main exposes `LCUITweakHelper.apps()` and `hiddenApps()` as
/// `@objc` methods (see its LCAppManagement.swift).  They are not declared in
/// LCUITweakHelper.h, so they are resolved dynamically just like the other
/// host hooks in LCDock.  No application directory is scanned here.
final class AppCatalog: ObservableObject {
    static let shared = AppCatalog()

    /// Apps shown in the system Add-on app picker (hidden apps stay excluded).
    @Published private(set) var apps: [InstalledApp] = []
    /// Hidden apps are still useful for resolving an existing pin or a running
    /// window without copying LCAppModel.
    @Published private(set) var hiddenApps: [InstalledApp] = []

    private(set) var allApps: [InstalledApp] = []
    private var byID: [String: InstalledApp] = [:]
    private var byContainer: [String: InstalledApp] = [:]
    private var byBundleID: [String: InstalledApp] = [:]

    private init() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(hostAppListDidChange),
            name: HostIntegration.appListDidChangeNotification,
            object: nil)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func hostAppListDidChange() {
        reload()
    }

    func reload() {
        // HostIntegration.isSupported is checked once in DockCoordinator.start.
        // A missing selector never reaches a live coordinator, so these calls
        // are expected to return real arrays here.
        let visibleModels = HostIntegration.apps()
        let hiddenModels = HostIntegration.hiddenApps()

        var seenVisible = Set<String>()
        let visible = visibleModels.compactMap {
            Self.makeApp(model: $0)
        }.filter { seenVisible.insert($0.id).inserted }

        var seenHidden = seenVisible
        let hidden = hiddenModels.compactMap {
            Self.makeApp(model: $0)
        }.filter { seenHidden.insert($0.id).inserted }

        apps = visible.sorted {
            let order = $0.displayName.localizedCaseInsensitiveCompare($1.displayName)
            if order == .orderedSame { return $0.id < $1.id }
            return order == .orderedAscending
        }
        hiddenApps = hidden.sorted {
            let order = $0.displayName.localizedCaseInsensitiveCompare($1.displayName)
            if order == .orderedSame { return $0.id < $1.id }
            return order == .orderedAscending
        }
        rebuildIndexes()
        NotificationCenter.default.post(name: .lcdockAppCatalogDidChange, object: nil)
    }

    private func rebuildIndexes() {
        allApps = apps + hiddenApps
        byID = [:]; byContainer = [:]; byBundleID = [:]
        for app in allApps {
            byID[app.id] = app
            if byBundleID[app.bundleIdentifier] == nil { byBundleID[app.bundleIdentifier] = app }
            for container in app.containerUUIDs where byContainer[container] == nil {
                byContainer[container] = app
            }
            if let uuid = app.dataUUID, byContainer[uuid] == nil { byContainer[uuid] = app }
        }
    }

    func app(matching pin: PinnedApp) -> InstalledApp? {
        byID[pin.id]
    }

    /// Primary identity is the running window's container UUID.  A window's
    /// bundle ID is only a fallback when the host model's container list is
    /// incomplete; display names are never used because they can be duplicated.
    func app(forContainer container: String, bundleIdentifier: String?) -> InstalledApp? {
        if let app = byContainer[container] { return app }
        return bundleIdentifier.flatMap { byBundleID[$0] }
    }

    // MARK: - LiveContainer model access

    private static func makeApp(model: NSObject) -> InstalledApp? {
        guard let info = model.value(forKey: "appInfo") as? NSObject else { return nil }
        let path = string(info, "relativeBundlePath") ?? ""
        guard !path.isEmpty else { return nil }

        let fallbackName = (path as NSString).deletingPathExtension
        let name = (string(info, "displayName") ?? fallbackName)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let bundleID = string(info, "bundleIdentifier") ?? ""
        let isShared = bool(model, "uiIsShared") || bool(info, "isShared")

        var containers: [String] = []
        var seen = Set<String>()
        if let rawContainers = model.value(forKey: "uiContainers") as? NSArray {
            for case let container as NSObject in rawContainers {
                if let folder = string(container, "folderName"),
                   !folder.isEmpty, seen.insert(folder).inserted {
                    containers.append(folder)
                }
            }
        }
        if let uuid = string(info, "dataUUID"), !uuid.isEmpty,
           seen.insert(uuid).inserted {
            containers.append(uuid)
        }
        let selected = (model.value(forKey: "uiSelectedContainer") as? NSObject)
            .flatMap { string($0, "folderName") }
        let dataUUID = selected ?? string(info, "dataUUID")

        let bundleURL = string(info, "bundlePath").map(URL.init(fileURLWithPath:))
        let light = HostIntegration.icon(bundleURL: bundleURL, dark: false)
        let dark = HostIntegration.icon(bundleURL: bundleURL, dark: true)

        return InstalledApp(model: model,
                            relativeBundlePath: path,
                            displayName: name.isEmpty ? fallbackName : name,
                            bundleIdentifier: bundleID,
                            isShared: isShared,
                            dataUUID: dataUUID,
                            containerUUIDs: containers,
                            lightIcon: light,
                            darkIcon: dark)
    }

    private static func string(_ object: NSObject?, _ key: String) -> String? {
        guard let object, object.responds(to: NSSelectorFromString(key)) else { return nil }
        return object.value(forKey: key) as? String
    }

    private static func bool(_ object: NSObject, _ key: String) -> Bool {
        guard object.responds(to: NSSelectorFromString(key)) else { return false }
        return (object.value(forKey: key) as? NSNumber)?.boolValue ?? false
    }
}
