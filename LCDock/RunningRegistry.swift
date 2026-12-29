import Foundation
import UIKit

final class RunningWindow: NSObject {
    let appUUID: String
    var name: String
    weak var view: UIView?
    var relativeBundlePath: String?
    var bundleIdentifier: String?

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

    var isMaximized: Bool {
        guard let controller else { return false }
        return Runtime.bool(controller, "isMaximized", default: false)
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
        }
        _ = view
    }
}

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

    func entry(relativeBundlePath: String) -> RunningWindow? {
        windows.first { $0.relativeBundlePath == relativeBundlePath }
    }

    func entry(controller: NSObject) -> RunningWindow? {
        windows.first { $0.controller === controller }
    }
}
