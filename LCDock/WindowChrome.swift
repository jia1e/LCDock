import Foundation
import ObjectiveC
import UIKit

/// Runtime hooks on MultitaskDockManager and DecoratedAppSceneViewController.
///
/// `self` in these methods is the host object whose class was swizzled.
final class WindowHook: NSObject {
    private typealias VoidIMP = @convention(c) (AnyObject, Selector) -> Void
    private typealias AddIMP = @convention(c) (AnyObject, Selector,
                                               NSString, NSString, UIView?) -> Void
    private typealias RemoveIMP = @convention(c) (AnyObject, Selector, NSString) -> Void

    @objc func lcdock_addRunningApp(_ appName: String, appUUID: String, view: UIView?) {
        RunningRegistry.shared.register(name: appName, uuid: appUUID, view: view)
        DockCoordinator.shared.noteAddedWindow(view: view)

        let manager = self as NSObject
        let sel = NSSelectorFromString("lcdock_addRunningApp:appUUID:view:")
        if let method = class_getInstanceMethod(type(of: manager), sel) {
            let imp = unsafeBitCast(method_getImplementation(method), to: AddIMP.self)
            imp(manager, sel, appName as NSString, appUUID as NSString, view)
        }

        if let view {
            WindowChrome.enforce(onControllerOf: view)
        }
        DockCoordinator.shared.refresh()
    }

    @objc func lcdock_removeRunningApp(_ appUUID: String) {
        RunningRegistry.shared.unregister(uuid: appUUID)
        let manager = self as NSObject
        let sel = NSSelectorFromString("lcdock_removeRunningApp:")
        if let method = class_getInstanceMethod(type(of: manager), sel) {
            let imp = unsafeBitCast(method_getImplementation(method), to: RemoveIMP.self)
            imp(manager, sel, appUUID as NSString)
        }
        DockCoordinator.shared.refresh()
    }

    @objc func lcdock_updateVerticalConstraints() {
        let controller = self as NSObject
        let sel = NSSelectorFromString("lcdock_updateVerticalConstraints")
        if let method = class_getInstanceMethod(type(of: controller), sel) {
            let imp = unsafeBitCast(method_getImplementation(method), to: VoidIMP.self)
            imp(controller, sel)
        }
        WindowChrome.enforce(controller)
    }
}

enum WindowChrome {
    private static let titleBarTag = 0x4C434449

    /// Replace LiveContainer's visible 44pt navigation bar with LCDock's
    /// compact title bar in the windowed state.  In the maximized state the
    /// bar is hidden and LC's own collapsed layout fills the window; the Dock
    /// icon menu's Fullscreen / Exit Fullscreen action reflects that state.
    static func enforce(_ raw: AnyObject) {
        guard let controller = raw as? NSObject,
              let root = controller.value(forKey: "view") as? UIView,
              let navigationBar = controller.value(forKey: "navigationBar") as? UIView
        else { return }

        // Reconcile the window's border and shadow alongside every chrome
        // update.  A host view may be moved between superviews during restore;
        // attach(to:) resets its records when the host changes.
        if let host = root.superview {
            WindowChromeAppearance.shared.attach(to: host)
        }

        let isMaximized = Runtime.bool(controller, "isMaximized")
        let titleBar = installTitleBar(on: root, controller: controller)

        if isMaximized {
            titleBar.isHidden = true
            titleBar.isUserInteractionEnabled = false
            titleBar.setLightsExpanded(false, animated: false)
            navigationBar.isHidden = true
            navigationBar.alpha = 0
            return
        }

        titleBar.isHidden = false
        titleBar.isUserInteractionEnabled = true
        titleBar.refreshTitle()

        // LC computes the hosted app's frame as root height minus
        // navigationBar.frame.height in didUpdateFromSettings.  Keep the bar
        // in the stack as an invisible 30pt spacer: a hidden arranged subview
        // collapses in the stack, which would make the host size the scene as
        // if there were no bar.  Our title bar is drawn over this spacer.
        if let stack = root as? UIStackView,
           stack.arrangedSubviews.first !== navigationBar {
            stack.removeArrangedSubview(navigationBar)
            stack.insertArrangedSubview(navigationBar, at: 0)
        }
        navigationBar.isHidden = false
        navigationBar.isUserInteractionEnabled = false
        navigationBar.accessibilityElementsHidden = true
        UIView.performWithoutAnimation {
            navigationBar.alpha = 0
        }
        navigationBar.layer.removeAnimation(forKey: "opacity")

        guard let scene = controller.value(forKey: "appSceneVC") as? NSObject,
              let content = scene.value(forKey: "view") as? UIView
        else { return }

        if let old = controller.value(forKey: "activatedVerticalConstraints") as? [NSLayoutConstraint] {
            NSLayoutConstraint.deactivate(old)
        }
        let constraints = [
            content.topAnchor.constraint(equalTo: navigationBar.bottomAnchor),
            content.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            navigationBar.heightAnchor.constraint(equalToConstant: WindowTitleBar.height)
        ]
        NSLayoutConstraint.activate(constraints)
        controller.setValue(constraints, forKey: "activatedVerticalConstraints")
        root.layoutIfNeeded()
    }

    static func enforce(onControllerOf view: UIView?) {
        guard let view, let controller = controller(of: view) else { return }
        enforce(controller)
    }

    /// LiveContainer does not expose its decorated controller type in a header,
    /// but its window views keep it as `_viewDelegate`.  This is the single
    /// lookup used by the chrome hooks and the appearance synchronizer.
    static func controller(of view: UIView) -> NSObject? {
        let selector = NSSelectorFromString("_viewDelegate")
        guard view.responds(to: selector),
              let value = view.perform(selector)?.takeUnretainedValue() as? NSObject
        else { return nil }
        return value
    }

    private static func installTitleBar(on root: UIView, controller: NSObject) -> WindowTitleBar {
        if let existing = root.subviews.compactMap({ $0 as? WindowTitleBar }).first {
            return existing
        }

        let bar = WindowTitleBar(controller: controller)
        bar.tag = titleBarTag
        bar.translatesAutoresizingMaskIntoConstraints = false
        bar.onRaiseWindow = { [weak controller] in
            guard let controller else { return false }
            return DockCoordinator.shared.focusWindow(forController: controller)
        }
        bar.onRaiseWindowWithoutBounce = { [weak controller] in
            guard let controller else { return false }
            return DockCoordinator.shared.raiseWindowWithoutBounce(forController: controller)
        }
        bar.onCloseWindow = { [weak controller] in
            guard let controller else { return }
            perform(controller, "closeWindow")
        }
        bar.onMinimizeWindow = { [weak controller] in
            guard let controller else { return }
            perform(controller, "minimizeWindow")
        }
        bar.onMaximizeWindow = { [weak controller] in
            guard let controller else { return }
            perform(controller, "maximizeWindow")
            // The host only sets isMaximized = false in the exit transition's
            // completion block and does not re-run its layout there.
            schedulePostTransitionRefresh(controller)
        }
        root.addSubview(bar)
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            bar.topAnchor.constraint(equalTo: root.topAnchor),
            bar.heightAnchor.constraint(equalToConstant: WindowTitleBar.height)
        ])
        return bar
    }

    private static func perform(_ controller: NSObject, _ selectorName: String) {
        let selector = NSSelectorFromString(selectorName)
        guard controller.responds(to: selector) else { return }
        _ = controller.perform(selector)
    }

    /// Hide the stock adaptive dock while still letting its manager
    /// own the running-app list, window frames and minimize animation.
    static func collapseNativeDock(_ manager: NSObject) {
        if !Runtime.bool(manager, "isCollapsed", default: true) {
            manager.setValue(true, forKey: "isCollapsed")
            if manager.responds(to: NSSelectorFromString("notifyDockCollapseChanged")) {
                _ = manager.perform(NSSelectorFromString("notifyDockCollapseChanged"))
            }
        }
        if let view = hostingView(of: manager), !view.isHidden {
            view.isHidden = true
        }
    }

    static func hostingView(of manager: NSObject) -> UIView? {
        for child in Mirror(reflecting: manager).children
        where child.label == "hostingController" {
            if let controller = child.value as? UIViewController {
                return controller.view
            }
        }
        return nil
    }

    /// `maximizeWindow` flips `isMaximized` only in its completion block
    /// when leaving fullscreen, and does not call
    /// `updateVerticalConstraints` there.  Re-run LC's layout shortly
    /// afterwards so the title bar and its 30pt navigation-bar spacer match.
    static func schedulePostTransitionRefresh(_ controller: NSObject) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.36) { [weak controller] in
            guard let controller,
                  controller.responds(to: NSSelectorFromString("updateVerticalConstraints"))
            else { return }
            _ = controller.perform(NSSelectorFromString("updateVerticalConstraints"))
            enforce(controller)
        }
    }
}
