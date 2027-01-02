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
    private typealias SendEventIMP = @convention(c) (AnyObject, Selector, UIEvent) -> Void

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
            WindowChrome.installTopDrag(onControllerOf: view)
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

    /// Intercepts every window's touch dispatch.  The window itself is the
    /// only object whose identity can decide whether this is the LCDock host
    /// window; WindowChromeAppearance ignores all other windows and all
    /// non-touch events.  The original `sendEvent:` runs immediately after,
    /// so this does not replace or delay UIKit's event delivery.
    @objc func lcdock_sendEvent(_ event: UIEvent) {
        // This method is installed on UIWindow, so `self` is a window at
        // runtime even though the hook class's static type is WindowHook.
        if let window = (self as AnyObject) as? UIWindow {
            WindowChromeAppearance.shared.handleTouchEvent(event, in: window)
        }
        let receiver = self as NSObject
        let sel = NSSelectorFromString("lcdock_sendEvent:")
        if let method = class_getInstanceMethod(type(of: receiver), sel) {
            let imp = unsafeBitCast(method_getImplementation(method), to: SendEventIMP.self)
            imp(receiver, sel, event)
        }
    }
}

enum WindowChrome {
    private static let topDragTag = 0x4C43444B

    /// Apply the "no window bar" layout after LiveContainer has just
    /// installed its own constraints.  In the windowed state LC always
    /// leaves a 44pt navigation bar; we replace only the vertical
    /// constraints and hide that bar.  In the maximized state LC's own
    /// `isCollapsed` branch already hides it, so we leave its safe-area
    /// calculation untouched.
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

        navigationBar.isHidden = true
        navigationBar.alpha = 0

        let isMaximized = Runtime.bool(controller, "isMaximized")
        if let drag = root.viewWithTag(topDragTag) {
            drag.isHidden = isMaximized
            drag.isUserInteractionEnabled = !isMaximized
        }
        if isMaximized { return }

        guard let scene = controller.value(forKey: "appSceneVC") as? NSObject,
              let content = scene.value(forKey: "view") as? UIView
        else { return }

        if let old = controller.value(forKey: "activatedVerticalConstraints") as? [NSLayoutConstraint] {
            NSLayoutConstraint.deactivate(old)
        }
        let constraints = [
            content.topAnchor.constraint(equalTo: root.topAnchor),
            content.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ]
        NSLayoutConstraint.activate(constraints)
        controller.setValue(constraints, forKey: "activatedVerticalConstraints")
        root.layoutIfNeeded()
    }

    static func enforce(onControllerOf view: UIView?) {
        guard let view, let controller = controller(of: view) else { return }
        enforce(controller)
        installTopDrag(controller: controller)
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

    /// The title bar used to be the window's drag surface.  When it is
    /// hidden, an invisible strip at the top keeps moving the window
    /// possible.  It is not a bar: no chrome, no text, no blocking when
    /// the window is maximized.
    static func installTopDrag(onControllerOf view: UIView?) {
        guard let view, let controller = controller(of: view) else { return }
        installTopDrag(controller: controller)
    }

    private static func installTopDrag(controller: NSObject) {
        guard let root = controller.value(forKey: "view") as? UIView else { return }
        if root.viewWithTag(topDragTag) != nil { return }

        let drag = UIView(frame: .zero)
        drag.tag = topDragTag
        drag.backgroundColor = .clear
        drag.translatesAutoresizingMaskIntoConstraints = false
        let pan = UIPanGestureRecognizer(target: controller,
                                         action: NSSelectorFromString("moveWindow:"))
        pan.minimumNumberOfTouches = 1
        pan.maximumNumberOfTouches = 1
        drag.addGestureRecognizer(pan)
        root.addSubview(drag)
        NSLayoutConstraint.activate([
            drag.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            drag.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            drag.topAnchor.constraint(equalTo: root.topAnchor),
            drag.heightAnchor.constraint(equalToConstant: 20)
        ])
        let isMax = Runtime.bool(controller, "isMaximized")
        drag.isHidden = isMax
        drag.isUserInteractionEnabled = !isMax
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
    /// afterwards so our barless constraints and drag strip match.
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
