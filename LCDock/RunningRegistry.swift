import Foundation
import UIKit

final class RunningWindow: NSObject {
    let appUUID: String
    var name: String
    weak var view: UIView?
    var relativeBundlePath: String?
    var bundleIdentifier: String?
    /// Shared and private installs may share a relativeBundlePath; keep the
    /// host model's flag so a pin can select the right running window.
    var isShared: Bool?

    init(appUUID: String, name: String, view: UIView?) {
        self.appUUID = appUUID
        self.name = name
        self.view = view
        super.init()
    }

    var controller: NSObject? {
        guard let view, view.responds(to: NSSelectorFromString("_viewDelegate")) else {
            return nil
        }
        return view.perform(NSSelectorFromString("_viewDelegate"))?
            .takeUnretainedValue() as? NSObject
    }

    var isHidden: Bool {
        guard let view else { return true }
        return view.isHidden || view.alpha < 0.05
    }

    func enrichMetadata() {
        guard let view else { return }
        let appScene = (controller?.value(forKey: "appSceneVC") as? NSObject)
        if let bundleID = appScene?.value(forKey: "bundleId") as? String,
           !bundleID.isEmpty {
            bundleIdentifier = bundleID
        }
        if let installed = AppCatalog.shared.app(dataUUID: appUUID)
            ?? bundleIdentifier.flatMap({ AppCatalog.shared.app(bundleIdentifier: $0) })
            ?? AppCatalog.shared.app(displayName: name, dataUUID: nil) {
            relativeBundlePath = installed.relativeBundlePath
            bundleIdentifier = installed.bundleIdentifier
            isShared = installed.isShared
        }
        _ = view
    }
}

/// Running-window state captured from the ObjC-visible
/// addRunningApp/removeRunningApp callbacks.
///
/// LiveContainer's MultitaskDockManager already has an `apps` array, but it is
/// a Swift-only @Published property without an Objective-C getter.  Release
/// builds do not expose callable Swift symbols for it, and Swift's method
/// dispatch is not accessible through NSSelectorFromString/perform.  Keeping
/// this small registry is therefore intentional until the host itself offers
/// an ObjC-visible accessor (which LCDock must not require).
final class RunningRegistry: ObservableObject {
    static let shared = RunningRegistry()

    @Published private(set) var windows: [RunningWindow] = []

    private init() {}

    func register(name: String, uuid: String, view: UIView?) {
        if let existing = windows.first(where: { $0.appUUID == uuid }) {
            existing.name = name
            if let view { existing.view = view }
            existing.enrichMetadata()
            notifyChanged()
            return
        }
        let entry = RunningWindow(appUUID: uuid, name: name, view: view)
        entry.enrichMetadata()
        windows.append(entry)
        notifyChanged()
    }

    func unregister(uuid: String) {
        guard let index = windows.firstIndex(where: { $0.appUUID == uuid }) else { return }
        windows.remove(at: index)
        notifyChanged()
    }

    func refreshMetadata() {
        for entry in windows { entry.enrichMetadata() }
        notifyChanged()
    }

    func pruneDeadViews() {
        let before = windows.count
        windows.removeAll { $0.view == nil }
        if windows.count != before { notifyChanged() }
    }

    func notifyChanged() {
        objectWillChange.send()
    }

    func entry(appUUID: String) -> RunningWindow? {
        windows.first { $0.appUUID == appUUID }
    }
}
