import Foundation
import UIKit
import Combine

/// The information LCDock needs about an installed app.  It is built
/// from the app bundle's Info.plist rather than from live LC model
/// objects, so it is available before any multitask window exists.
struct InstalledApp: Identifiable, Hashable {
    var id: String { relativeBundlePath }
    var relativeBundlePath: String
    var displayName: String
    var bundleIdentifier: String
    var isShared: Bool
    var dataUUID: String?
    var icon: UIImage?

    static func == (lhs: InstalledApp, rhs: InstalledApp) -> Bool {
        lhs.relativeBundlePath == rhs.relativeBundlePath
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(relativeBundlePath)
    }
}

final class AppCatalog: ObservableObject {
    static let shared = AppCatalog()

    @Published private(set) var apps: [InstalledApp] = []
    @Published private(set) var loaded = false
    /// Human-readable diagnostic for the settings sheet when no bundle
    /// could be found (normally empty).
    @Published private(set) var emptyReason: String?

    private init() {}

    func reload() {
        var found: [String: InstalledApp] = [:]
        var seenDirectories = Set<String>()
        var scannedBundles = 0
        var scannedRoots = 0

        for (root, isShared) in Self.applicationRoots() {
            let key = root.standardizedFileURL.path
            if seenDirectories.contains(key) { continue }
            seenDirectories.insert(key)
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: root.path) else {
                continue
            }
            scannedRoots += 1
            for name in names where name.hasSuffix(".app") {
                scannedBundles += 1
                let url = root.appendingPathComponent(name)
                guard let info = Self.plist(at: url.appendingPathComponent("Info.plist")) else {
                    continue
                }
                let lcInfo = Self.plist(at: url.appendingPathComponent("LCAppInfo.plist")) ?? [:]
                let display = Self.displayName(info: info, fallback: name)
                let bundleID = (info["CFBundleIdentifier"] as? String) ?? ""
                let container = (lcInfo["LCDataUUID"] as? String)
                    ?? (info["LCDataUUID"] as? String)
                let icon = Self.icon(bundleURL: url, info: info)
                // Private apps come first; do not let a same-named
                // shared copy overwrite the private install.
                if found[name] == nil {
                    found[name] = InstalledApp(relativeBundlePath: name,
                                               displayName: display,
                                               bundleIdentifier: bundleID,
                                               isShared: isShared,
                                               dataUUID: container,
                                               icon: icon)
                }
            }
        }

        apps = found.values.sorted {
            let order = $0.displayName.localizedCaseInsensitiveCompare($1.displayName)
            if order == .orderedSame { return $0.id < $1.id }
            return order == .orderedAscending
        }
        loaded = true
        if apps.isEmpty {
            emptyReason = "Scanned \(scannedBundles) bundles in \(scannedRoots) application folders"
            NSLog("[LCDock] app catalog empty (%@)", emptyReason ?? "")
        } else {
            emptyReason = nil
            NSLog("[LCDock] app catalog: %d apps from %d bundles", apps.count, scannedBundles)
        }
    }

    func app(dataUUID: String) -> InstalledApp? {
        apps.first { $0.dataUUID == dataUUID }
    }

    func app(relativeBundlePath: String) -> InstalledApp? {
        apps.first { $0.relativeBundlePath == relativeBundlePath }
    }

    func app(bundleIdentifier: String) -> InstalledApp? {
        apps.first { $0.bundleIdentifier == bundleIdentifier }
    }

    func app(displayName: String, dataUUID: String?) -> InstalledApp? {
        if let dataUUID, let exact = app(dataUUID: dataUUID) { return exact }
        return apps.first { $0.displayName == displayName }
    }

    /// The LiveContainer host icon, used by the first fixed dock item.
    private static let cachedHostIcon: UIImage? = {
        let info = Bundle.main.infoDictionary ?? [:]
        return icon(bundleURL: Bundle.main.bundleURL, info: info)
    }()

    static func hostIcon() -> UIImage? { cachedHostIcon }

    // MARK: - App folders

    private static func applicationRoots() -> [(URL, Bool)] {
        var roots: [(URL, Bool)] = []
        var seen = Set<String>()

        func add(_ url: URL, shared: Bool) {
            let path = url.standardizedFileURL.path
            guard seen.insert(path).inserted else { return }
            roots.append((url, shared))
        }

        if let docs = FileManager.default.urls(for: .documentDirectory,
                                               in: .userDomainMask).last {
            add(docs.appendingPathComponent("Applications"), shared: false)
        }
        add(URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Documents/Applications"), shared: false)

        if let group = appGroupURL() {
            // LCPath.lcGroupBundlePath — the app-group copy used by
            // "shared" apps. It intentionally has the same last path
            // component as the private Applications directory.
            add(group.appendingPathComponent("LiveContainer/Applications"), shared: true)
        }
        return roots
    }

    static func appGroupURL() -> URL? {
        if let cls = NSClassFromString("LCSharedUtils") {
            let sel = NSSelectorFromString("appGroupPath")
            if let method = class_getClassMethod(cls, sel) {
                typealias IMP = @convention(c) (AnyClass, Selector) -> Unmanaged<AnyObject>?
                let imp = unsafeBitCast(method_getImplementation(method), to: IMP.self)
                if let object = imp(cls, sel)?.takeUnretainedValue() {
                    if let url = object as? URL { return url }
                    if let url = object as? NSURL { return url as URL }
                    if let path = object as? String, !path.isEmpty {
                        return URL(fileURLWithPath: path, isDirectory: true)
                    }
                }
            }
        }
        // Same fallbacks as LCPath.lcGroupDocPath in main.
        return FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: "group.com.SideStore.SideStore")
            ?? FileManager.default.containerURL(
                forSecurityApplicationGroupIdentifier: "group.com.rileytestut.AltStore")
    }

    // MARK: - Bundle metadata

    private static func plist(at url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url),
              let object = try? PropertyListSerialization.propertyList(
                from: data, options: [], format: nil)
        else { return nil }
        return object as? [String: Any]
    }

    private static func displayName(info: [String: Any], fallback: String) -> String {
        for key in ["CFBundleDisplayName", "CFBundleName"] {
            if let value = info[key] as? String, !value.isEmpty { return value }
        }
        return (fallback as NSString).deletingPathExtension
    }

    /// Read the cached LC icon if present, then look at the bundle's
    /// standard Info.plist icon names.  No private Swift API is used for
    /// the installed-app list to work.
    private static func icon(bundleURL: URL, info: [String: Any]) -> UIImage? {
        for name in ["LCAppIconLight.png", "LCAppIconDark.png"] {
            let path = bundleURL.appendingPathComponent(name).path
            if let image = UIImage(contentsOfFile: path) { return image }
        }

        // Only the icon names declared by Info.plist are real app-icon
        // candidates.  Do not scan every PNG containing "icon" here:
        // LiveContainer's bundle has an unrelated DefaultIcon.png (a
        // blueprint placeholder) that would otherwise steal the result.
        var names: [String] = []
        if let file = info["CFBundleIconFile"] as? String { names.append(file) }
        if let name = info["CFBundleIconName"] as? String { names.append(name) }
        for key in ["CFBundleIcons", "CFBundleIcons~ipad"] {
            if let icons = info[key] as? [String: Any] {
                if let name = icons["CFBundleIconName"] as? String { names.append(name) }
                if let primary = icons["CFBundlePrimaryIcon"] as? [String: Any],
                   let files = primary["CFBundleIconFiles"] as? [String] {
                    names.append(contentsOf: files)
                }
            }
        }
        if let files = info["CFBundleIconFiles"] as? [String] {
            names.append(contentsOf: files)
        }
        var seen = Set<String>()
        names = names.filter { seen.insert($0).inserted }

        // On older iOS versions UIImage(named: "AppIcon") resolves the
        // actual asset-catalog app icon (often the 1024px master).  Try
        // that first, then the classic loose PNG files.
        if let bundle = Bundle(url: bundleURL) {
            var best: (Int, UIImage)?
            for name in names {
                guard let image = UIImage(named: name, in: bundle, compatibleWith: nil)
                else { continue }
                let pixels = pixelArea(of: image)
                if best == nil || pixels > best!.0 { best = (pixels, image) }
            }
            if let best { return best.1 }
        }

        let fm = FileManager.default
        var explicit = Set<URL>()
        for base in names {
            let variants = [base, base + ".png", base + "@2x.png", base + "@3x.png",
                            base + "~ipad.png", base + "@2x~ipad.png", base + "@3x~ipad.png"]
            for variant in variants {
                let url = bundleURL.appendingPathComponent(variant)
                if fm.fileExists(atPath: url.path) { explicit.insert(url) }
            }
        }
        if let image = bestImage(in: explicit) { return image }

        // Legacy fallback for unusual bundles without usable Info.plist
        // names.  Explicitly avoid the generic placeholder icon.
        var loose = Set<URL>()
        if let files = try? fm.contentsOfDirectory(atPath: bundleURL.path) {
            for name in files {
                let lower = name.lowercased()
                guard lower.contains("icon"), lower.hasSuffix(".png"),
                      !lower.contains("default") else { continue }
                loose.insert(bundleURL.appendingPathComponent(name))
            }
        }
        return bestImage(in: loose)
    }

    private static func pixelArea(of image: UIImage) -> Int {
        image.cgImage.map { max($0.width * $0.height, 1) }
            ?? Int(image.size.width * image.size.height)
    }

    private static func bestImage(in candidates: Set<URL>) -> UIImage? {
        var best: (Int, UIImage)?
        for url in candidates {
            guard let data = try? Data(contentsOf: url),
                  let image = UIImage(data: data) else { continue }
            let pixels = pixelArea(of: image)
            if best == nil || pixels > best!.0 { best = (pixels, image) }
        }
        return best?.1
    }
}
