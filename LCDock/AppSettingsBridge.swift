import Foundation
import UIKit

/// Optional integration with a minimal LiveContainer host helper.
///
/// The main branch's `LCAppSettingsView` is an internal SwiftUI view and
/// its `openSettings` helper is a private Swift method, so an external
/// add-on cannot call them (Swift internal symbols are not exported by
/// the framework). A tiny host hook is therefore the minimum change
/// needed for the exact app-settings page; see patches/livecontainer-app-settings.patch.
/// Without that hook, the Dock still offers the item but explains the
/// limitation rather than opening the unrelated general Settings tab.
enum AppSettingsBridge {
    private static let selectorName = "lcdockOpenAppSettingsForRelativeBundlePath:"

    static func open(entry: DockEntry) -> Bool {
        guard let path = entry.relativeBundlePath, !path.isEmpty,
              let helper = NSClassFromString("LCUITweakHelper") else { return false }
        let sel = NSSelectorFromString(selectorName)
        guard let method = class_getClassMethod(helper, sel) else { return false }
        typealias IMP = @convention(c) (AnyClass, Selector, NSString) -> Bool
        let imp = unsafeBitCast(method_getImplementation(method), to: IMP.self)
        return imp(helper, sel, path as NSString)
    }
}
