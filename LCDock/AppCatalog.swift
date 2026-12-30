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
    private var byPath: [String: InstalledApp] = [:]
    private var byContainer: [String: InstalledApp] = [:]
    private var byBundleID: [String: InstalledApp] = [:]
    private var byDisplayName: [String: InstalledApp] = [:]

    private static let hostListChangedName =
        Notification.Name("LCUIAppListDidChangeNotification")

    private init() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(hostAppListDidChange),
            name: Self.hostListChangedName,
            object: nil)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    /// True when the host build has the add-on app-list bridge this file uses.
    static var isHostAPIReady: Bool {
        guard let cls = NSClassFromString("LCUITweakHelper") else { return false }
        return class_getClassMethod(cls, NSSelectorFromString("apps")) != nil
            && class_getClassMethod(cls, NSSelectorFromString("hiddenApps")) != nil
            && HostAppLauncher.isAvailable
    }

    @objc private func hostAppListDidChange() {
        reload()
    }

    func reload() {
        let visibleModels = Self.hostAppList("apps")
        let hiddenModels = Self.hostAppList("hiddenApps")
        if visibleModels == nil || hiddenModels == nil {
            NSLog("[LCDock] host app-list API unavailable")
            apps = []
            hiddenApps = []
            rebuildIndexes()
            NotificationCenter.default.post(name: .lcdockAppCatalogDidChange, object: nil)
            return
        }

        var seenVisible = Set<String>()
        let visible = (visibleModels ?? []).compactMap {
            Self.makeApp(model: $0)
        }.filter { seenVisible.insert($0.id).inserted }

        var seenHidden = seenVisible
        let hidden = (hiddenModels ?? []).compactMap {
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
        byID = [:]; byPath = [:]; byContainer = [:]; byBundleID = [:]; byDisplayName = [:]
        for app in allApps {
            byID[app.id] = app
            if byPath[app.relativeBundlePath] == nil { byPath[app.relativeBundlePath] = app }
            if byBundleID[app.bundleIdentifier] == nil { byBundleID[app.bundleIdentifier] = app }
            if byDisplayName[app.displayName] == nil { byDisplayName[app.displayName] = app }
            for container in app.containerUUIDs where byContainer[container] == nil {
                byContainer[container] = app
            }
            if let uuid = app.dataUUID, byContainer[uuid] == nil { byContainer[uuid] = app }
        }
    }

    func app(matching pin: PinnedApp) -> InstalledApp? {
        byID[pin.id] ?? byPath[pin.relativeBundlePath]
    }

    func app(dataUUID: String) -> InstalledApp? {
        byContainer[dataUUID]
    }

    func app(bundleIdentifier: String) -> InstalledApp? {
        byBundleID[bundleIdentifier]
    }

    func app(displayName: String, dataUUID: String?) -> InstalledApp? {
        if let dataUUID, let exact = app(dataUUID: dataUUID) { return exact }
        return byDisplayName[displayName]
    }

    // MARK: - LiveContainer model access

    private static func hostAppList(_ selectorName: String) -> [NSObject]? {
        let selector = NSSelectorFromString(selectorName)
        guard let cls = NSClassFromString("LCUITweakHelper"),
              let method = class_getClassMethod(cls, selector)
        else { return nil }
        typealias ListIMP = @convention(c) (AnyClass, Selector) -> Unmanaged<AnyObject>?
        let imp = unsafeBitCast(method_getImplementation(method), to: ListIMP.self)
        guard let raw = imp(cls, selector)?.takeUnretainedValue() else { return nil }
        // Swift [LCAppModel] is bridged to NSArray at this ObjC boundary.
        let array = raw as? NSArray
        return array?.compactMap { $0 as? NSObject }
    }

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
        let light = HostIconProvider.image(bundleURL: bundleURL, dark: false)
        let dark = HostIconProvider.image(bundleURL: bundleURL, dark: true)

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

    static let hostIcons: (light: UIImage?, dark: UIImage?) = {
        let bundleURL = Bundle.main.bundleURL
        return (HostIconProvider.image(bundleURL: bundleURL, dark: false),
                HostIconProvider.image(bundleURL: bundleURL, dark: true))
    }()
}

/// Calls LiveContainer's own borderless icon generator:
/// `+[UIImage generateIconForBundleURL:style:hasBorder:]` (LCUtils.h).
///
/// `LCAppInfo.iconIsDarkIcon:` always asks ImageServices for a bordered,
/// masked icon, which is wrong for LCDock's borderless dock.  Going one level
/// lower keeps the host's icon resolution behavior while passing
/// `hasBorder:NO`.  GeneratedIconStyle: Light = 0, Dark = 1.
enum HostIconProvider {
    private static let selector = NSSelectorFromString("generateIconForBundleURL:style:hasBorder:")

    static func image(bundleURL: URL?, dark: Bool) -> UIImage? {
        guard let bundleURL,
              let method = class_getClassMethod(UIImage.self, selector)
        else { return nil }
        typealias IconIMP = @convention(c) (AnyClass, Selector, NSURL, Int, Bool) -> Unmanaged<AnyObject>?
        let imp = unsafeBitCast(method_getImplementation(method), to: IconIMP.self)
        return imp(UIImage.self, selector, bundleURL as NSURL, dark ? 1 : 0, false)?
            .takeUnretainedValue() as? UIImage
    }
}

/// Calls LiveContainer's add-on bridge on LCAppModel:
/// `runFromObjectiveCWithMultitask:containerFolderName:bundleIdOverride:urlStr:forceJIT:completionHandler:`
///
/// This goes through LCAppModel's real `runApp` path, keeping its existing
/// window reuse, container selection, signing and JIT behavior.  It is only
/// available on hosts that expose the add-on extension (LCAppManagement.swift).
enum HostAppLauncher {
    private static let selector = NSSelectorFromString(
        "runFromObjectiveCWithMultitask:containerFolderName:bundleIdOverride:urlStr:forceJIT:completionHandler:")

    static var isAvailable: Bool {
        guard let cls = NSClassFromString("LCAppModel") else { return false }
        return class_getInstanceMethod(cls, selector) != nil
    }

    static func launch(_ model: NSObject, containerFolderName: String? = nil,
                       multitask: Bool? = nil, completion: @escaping (Error?) -> Void) {
        guard model.responds(to: selector) else {
            completion(NSError(domain: "LCDock", code: 1,
                               userInfo: [NSLocalizedDescriptionKey:
                                  L10n.text("当前 LiveContainer 版本不支持此启动方式。",
                                            "This LiveContainer build cannot launch apps this way.")]))
            return
        }
        typealias CompletionBlock = @convention(block) (NSError?) -> Void
        typealias LaunchIMP = @convention(c) (AnyObject, Selector, NSNumber?,
                                              NSString?, NSString?, NSString?, NSNumber?,
                                              CompletionBlock) -> Void
        let imp = unsafeBitCast(method_getImplementation(class_getInstanceMethod(type(of: model), selector)!),
                                to: LaunchIMP.self)
        let block: CompletionBlock = { error in
            DispatchQueue.main.async { completion(error) }
        }
        imp(model, selector, multitask.map(NSNumber.init(value:)),
            containerFolderName as NSString?, nil, nil, nil, block)
    }
}
