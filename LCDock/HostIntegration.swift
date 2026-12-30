import Foundation
import UIKit
import ObjectiveC

/// The single place for the dynamic LiveContainer add-on API.
///
/// These classes/methods are not linked as a framework.  Most come from
/// LCAppManagement.swift or the existing ObjC headers, but are resolved with
/// selectors so a mismatched host build can fail cleanly at startup instead
/// of breaking symbol loading.  Selectors that are merely internal Swift
/// methods are intentionally not called here: they have no Objective-C
/// dispatch entry point.
enum HostIntegration {
    static let appListDidChangeNotification =
        Notification.Name("LCUIAppListDidChangeNotification")

    // MARK: - Support checks

    static var isSupported: Bool {
        guard let helper = NSClassFromString("LCUITweakHelper"),
              class_getClassMethod(helper, NSSelectorFromString("apps")) != nil,
              class_getClassMethod(helper, NSSelectorFromString("hiddenApps")) != nil,
              let appModel = NSClassFromString("LCAppModel"),
              class_getInstanceMethod(appModel, launchSelector) != nil
        else { return false }
        return true
    }

    /// The host's own dock only operates in virtual-window multitask mode.
    /// The same test is used here so LCDock does not hook the native-window
    /// implementation.
    static var isVirtualMultitaskMode: Bool {
        guard let cls = NSClassFromString("LCSharedUtils"),
              let groupID = Runtime.classObject(cls, "appGroupID") as? String,
              !groupID.isEmpty,
              let shared = UserDefaults(suiteName: groupID)
        else { return true }
        return shared.integer(forKey: "LCMultitaskMode") == 0
    }

    // MARK: - Installed apps

    static func apps() -> [NSObject] { appList("apps") }
    static func hiddenApps() -> [NSObject] { appList("hiddenApps") }

    private static func appList(_ selectorName: String) -> [NSObject] {
        let selector = NSSelectorFromString(selectorName)
        guard let cls = NSClassFromString("LCUITweakHelper"),
              let method = class_getClassMethod(cls, selector)
        else { return [] }
        typealias ListIMP = @convention(c) (AnyClass, Selector) -> Unmanaged<AnyObject>?
        let imp = unsafeBitCast(method_getImplementation(method), to: ListIMP.self)
        guard let raw = imp(cls, selector)?.takeUnretainedValue() else { return [] }
        // Swift [LCAppModel] is bridged to NSArray at this ObjC boundary.
        return (raw as? NSArray)?.compactMap { $0 as? NSObject } ?? []
    }

    // MARK: - Icons

    private static let iconSelector =
        NSSelectorFromString("generateIconForBundleURL:style:hasBorder:")

    /// Calls LiveContainer's borderless icon generator:
    /// `+[UIImage generateIconForBundleURL:style:hasBorder:]` (LCUtils.h).
    ///
    /// LCAppInfo.iconIsDarkIcon: asks ImageServices for a bordered, masked
    /// icon, which is wrong for LCDock's borderless dock.  Going one level
    /// lower keeps the host's icon resolution while passing hasBorder:NO.
    /// GeneratedIconStyle: Light = 0, Dark = 1.
    static func icon(bundleURL: URL?, dark: Bool) -> UIImage? {
        guard let bundleURL,
              let method = class_getClassMethod(UIImage.self, iconSelector)
        else { return nil }
        typealias IconIMP = @convention(c) (AnyClass, Selector, NSURL, Int, Bool) -> Unmanaged<AnyObject>?
        let imp = unsafeBitCast(method_getImplementation(method), to: IconIMP.self)
        return imp(UIImage.self, iconSelector, bundleURL as NSURL, dark ? 1 : 0, false)?
            .takeUnretainedValue() as? UIImage
    }

    static let hostIcons: (light: UIImage?, dark: UIImage?) = {
        let bundleURL = Bundle.main.bundleURL
        return (icon(bundleURL: bundleURL, dark: false),
                icon(bundleURL: bundleURL, dark: true))
    }()

    // MARK: - Launch / focus

    private static let launchSelector = NSSelectorFromString(
        "runFromObjectiveCWithMultitask:containerFolderName:bundleIdOverride:urlStr:forceJIT:completionHandler:")

    /// Calls LCAppModel's add-on bridge, which runs the real runApp path
    /// (window reuse, container selection, signing/JIT, focus).
    static func launch(_ model: NSObject, containerFolderName: String? = nil,
                       multitask: Bool? = nil, completion: @escaping (Error?) -> Void) {
        typealias CompletionBlock = @convention(block) (NSError?) -> Void
        typealias LaunchIMP = @convention(c) (AnyObject, Selector, NSNumber?,
                                              NSString?, NSString?, NSString?, NSNumber?,
                                              CompletionBlock) -> Void
        let method = class_getInstanceMethod(type(of: model), launchSelector)!
        let imp = unsafeBitCast(method_getImplementation(method), to: LaunchIMP.self)
        let block: CompletionBlock = { error in
            DispatchQueue.main.async { completion(error) }
        }
        imp(model, launchSelector, multitask.map(NSNumber.init(value:)),
            containerFolderName as NSString?, nil, nil, nil, block)
    }

    // MARK: - Window actions

    private static let minimizeAllSelector =
        NSSelectorFromString("minimizeAllWindowsWithExcept:")

    static func minimizeAllWindows(manager: NSObject, except: NSObject? = nil) {
        let method = class_getInstanceMethod(type(of: manager), minimizeAllSelector)!
        typealias MinimizeAllIMP = @convention(c) (AnyObject, Selector, AnyObject?) -> Void
        let imp = unsafeBitCast(method_getImplementation(method), to: MinimizeAllIMP.self)
        imp(manager, minimizeAllSelector, except)
    }

    // MARK: - Settings page registration

    private static let settingsPageSelector = NSSelectorFromString("registerSettingsPage:")

    static func registerSettingsPage(builder: @escaping () -> UIViewController) {
        guard let cls = NSClassFromString("LCUITweakHelper"),
              let method = class_getClassMethod(cls, settingsPageSelector)
        else { return }
        typealias Builder = @convention(block) () -> UIViewController
        typealias SettingsIMP = @convention(c) (AnyClass, Selector, Builder) -> Void
        let block: Builder = { builder() }
        let imp = unsafeBitCast(method_getImplementation(method), to: SettingsIMP.self)
        imp(cls, settingsPageSelector, block)
    }
}
