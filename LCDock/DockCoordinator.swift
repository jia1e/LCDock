import Foundation
import UIKit
import SwiftUI

/// Owns the hidden edge handle, the open panel, all gestures and all
/// window actions.  Every callback runs on the main thread.
final class DockCoordinator: NSObject {
    static let shared = DockCoordinator()

    private let prefs = DockPreferences.shared
    private let registry = RunningRegistry.shared

    private var started = false
    private var hooksInstalled = false
    private var manager: NSObject?
    private var timer: Timer?

    private lazy var menuBuilder = DockMenuBuilder(
        toggleFullscreen: { [weak self] entry in self?.fullscreen(entry) },
        showWindow: { [weak self] entry in self?.showWindow(entry) },
        hideWindow: { [weak self] entry in self?.hideWindow(entry) },
        togglePin: { [weak self] entry in self?.togglePin(entry) },
        openDataFolder: { [weak self] entry in self?.openDataFolder(entry) },
        quitWindow: { [weak self] entry in self?.quitWindow(entry) },
        copyPID: { [weak self] entry in self?.copyPID(entry) },
        togglePictureInPicture: { [weak self] entry in
            self?.togglePictureInPicture(entry)
        },
        scaleWindow: { [weak self] entry in self?.beginScaleAdjustment(entry) },
        dismiss: { [weak self] in self?.hidePanel(animated: true) })

    private var overlayWindow: UIWindow?
    private var handleController: DockHandleController?
    private var panelController: DockPanelController?
    private var panelHostController: DockPanelHostController?

    private var panelIsOpen = false
    private var hideWork: DispatchWorkItem?
    private var menuHoldCount = 0

    // The scale session starts by closing the drawer and hiding the handle;
    // it ends after the standalone HUD slides out and the handle fades back.
    private var scaleTarget: RunningWindow?
    private var scaleControl: DockScaleControlController?
    private var isScaleControlVisible = false
    private var isScaleDismissing = false

    // The drawer is a continuous, finger-tracked surface.  Its numeric
    // progress/rubber-band state and release transitions live in the pure
    // DockDrawerState value type; this controller owns the views and timers.
    private var drawer = DockDrawerState()

    private var dragGrabOffset: CGPoint?
    private var dragStartSide: DockSide?
    private var dragStartRatio: Double?

    private var panelContentSize = CGSize.zero

    private override init() { super.init() }

    // MARK: - Lifecycle

    func start() {
        guard !started else { return }
        guard Self.isHostProcess else {
            NSLog("[LCDock] guest process; plugin disabled")
            return
        }
        guard Runtime.classNamed(["MultitaskDockManager",
                                  "LiveContainerSwiftUI.MultitaskDockManager"]) != nil,
              NSClassFromString("DecoratedAppSceneViewController") != nil,
              NSClassFromString("LCUITweakHelper") != nil
        else {
            NSLog("[LCDock] incompatible LiveContainer build (classes missing)")
            return
        }
        guard HostIntegration.isVirtualMultitaskMode else {
            NSLog("[LCDock] native window multitask mode; plugin disabled")
            return
        }
        guard HostIntegration.isSupported else {
            NSLog("[LCDock] incompatible LiveContainer build (app-list API missing)")
            return
        }
        started = true
        HostIntegration.registerSettingsPage {
            let host = UIHostingController(rootView: DockSettingsView())
            host.title = "LCDock"
            return host
        }

        let t = Timer(timeInterval: 0.4, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        tick()
        NotificationCenter.default.addObserver(
            self, selector: #selector(didBecomeActive),
            name: UIApplication.didBecomeActiveNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(appWillResignActive),
            name: UIApplication.willResignActiveNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(appCatalogDidChange),
            name: .lcdockAppCatalogDidChange, object: nil)
        NSLog("[LCDock] started")
    }

    @objc private func didBecomeActive() {
        tick()
    }

    @objc private func appWillResignActive() {
        if scaleTarget != nil {
            if isScaleControlVisible {
                finishScaleAdjustment(animated: false)
            } else {
                // The drawer is still closing toward the scale HUD.  Let its
                // completion take the normal close path instead.
                scaleTarget = nil
                isScaleControlVisible = false
                restoreHandleAfterScale(animated: false)
            }
        }
        if panelIsOpen { hidePanel(animated: false) }
    }

    @objc private func appCatalogDidChange() {
        registry.refreshMetadata()
        refresh()
    }

    private static var isHostProcess: Bool {
        let env = ProcessInfo.processInfo.environment
        guard env["LP_HOME_PATH"] == nil else { return false }
        let bundleID = Bundle.main.bundleIdentifier?.lowercased() ?? ""
        guard bundleID.contains("livecontainer") else { return false }
        if let home = env["HOME"], let lcHome = env["LC_HOME_PATH"] {
            return home == lcHome
        }
        return true
    }

    private func tick() {
        guard started else { return }
        guard let scene = activeScene() else { return }

        if manager == nil {
            guard isUIReady(scene: scene) else { return }
            guard bootstrap() else { return }
        }
        guard let manager else { return }

        WindowChrome.collapseNativeDock(manager)
        if overlayWindow == nil { setupOverlays(in: scene) }
        registry.pruneDeadViews()

        // Geometry is driven directly by the active gesture / animation.
        // A timer tick must not snap the handle or panel mid-flight.
        if drawer.isAnimating || drawer.isPanning { return }

        if let window = overlayWindow, window.frame != scene.coordinateSpace.bounds {
            window.frame = scene.coordinateSpace.bounds
        }

        if scaleTarget != nil {
            if isScaleControlVisible {
                positionScaleControl(in: scene)
            }
            return
        }

        if panelIsOpen {
            if !prefs.enabled || makeEntries().entries.isEmpty {
                hidePanel(animated: false)
            } else {
                positionPanelWindow(in: scene)
                updateHandleFrame(in: scene)
            }
        } else {
            updateHandleVisibility(using: makeEntries().entries, scene: scene)
        }
    }

    private func isUIReady(scene: UIWindowScene) -> Bool {
        guard let firstWindow = scene.windows.first else { return false }
        return firstWindow.rootViewController?.view.subviews.first != nil
    }

    private func bootstrap() -> Bool {
        guard let dockClass = Runtime.classNamed(["MultitaskDockManager",
                                                 "LiveContainerSwiftUI.MultitaskDockManager"]),
              let decoratedClass = NSClassFromString("DecoratedAppSceneViewController")
        else { return false }

        let requiredManagerInstance = ["addRunningApp:appUUID:view:",
                                       "removeRunningApp:", "isCollapsed",
                                       "notifyDockCollapseChanged",
                                       "minimizeAllWindowsWithExcept:"]
        let requiredDecorated = ["updateVerticalConstraints", "isMaximized",
                                 "navigationBar", "appSceneVC", "maximizeWindow",
                                 "minimizeWindow", "closeWindow"]
        var missing: [String] = []
        if class_getClassMethod(dockClass, NSSelectorFromString("shared")) == nil {
            missing.append("shared")
        }
        missing += requiredManagerInstance.filter {
            class_getInstanceMethod(dockClass, NSSelectorFromString($0)) == nil
        }
        missing += requiredDecorated.filter {
            class_getInstanceMethod(decoratedClass, NSSelectorFromString($0)) == nil
        }
        guard missing.isEmpty else {
            NSLog("[LCDock] incompatible; missing %@", missing.joined(separator: ", "))
            return false
        }

        if !hooksInstalled {
            let installed = [
                Runtime.swizzle(dockClass,
                                original: "addRunningApp:appUUID:view:",
                                hook: "lcdock_addRunningApp:appUUID:view:",
                                from: WindowHook.self),
                Runtime.swizzle(dockClass,
                                original: "removeRunningApp:",
                                hook: "lcdock_removeRunningApp:",
                                from: WindowHook.self),
                Runtime.swizzle(decoratedClass,
                                original: "updateVerticalConstraints",
                                hook: "lcdock_updateVerticalConstraints",
                                from: WindowHook.self)
            ]
            guard installed.allSatisfy({ $0 }) else {
                NSLog("[LCDock] could not install runtime hooks")
                return false
            }
            hooksInstalled = true
        }

        guard let object = Runtime.classObject(dockClass, "shared") as? NSObject else {
            return false
        }
        manager = object

        AppCatalog.shared.reload()
        registry.refreshMetadata()
        adoptExistingWindows()
        return true
    }

    /// If the add-on was loaded after a multitask window existed (for
    /// example after a hot reload), pick it up from the host view.
    private func adoptExistingWindows() {
        guard let manager,
              let host = manager.value(forKey: "windowHostingView") as? UIView,
              let scene = activeScene()
        else { return }
        for subview in host.subviews {
            guard subview.responds(to: NSSelectorFromString("_viewDelegate")),
                  let controller = subview.perform(NSSelectorFromString("_viewDelegate"))?
                .takeUnretainedValue() as? NSObject,
                  let uuid = controller.value(forKey: "dataUUID") as? String
            else { continue }
            let sceneObject = controller.value(forKey: "appSceneVC") as? NSObject
            let name = (sceneObject?.value(forKey: "bundleId") as? String) ?? uuid
            if registry.entry(appUUID: uuid) == nil {
                registry.register(name: name, uuid: uuid, view: subview)
            }
            WindowChrome.enforce(controller)
        }
        _ = scene
    }

    // MARK: - Scene geometry

    private func activeScene() -> UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first(where: { $0.activationState == .foregroundActive })
            ?? scenes.first
    }

    private func hostWindow(in scene: UIWindowScene) -> UIWindow? {
        // Use a normal-level host window rather than whatever system
        // window happens to be key (e.g. while a context menu is open).
        if let key = scene.keyWindow, key !== overlayWindow,
           key.windowLevel == .normal {
            return key
        }
        return scene.windows.first(where: {
            $0 !== overlayWindow && $0.windowLevel == .normal
        }) ?? scene.windows.first(where: { $0 !== overlayWindow })
            ?? scene.windows.first
    }

    private func geometry(in scene: UIWindowScene) -> DockGeometry {
        DockGeometry(bounds: scene.coordinateSpace.bounds,
                     safe: hostWindow(in: scene)?.safeAreaInsets ?? .zero)
    }

    private func handleFrame(side: DockSide, ratio: Double, scene: UIWindowScene,
                             progress: CGFloat = 0, elastic: CGFloat = 0) -> CGRect {
        geometry(in: scene).handleFrame(side: side, ratio: ratio,
                                        progress: progress, elastic: elastic,
                                        panelWidth: panelContentSize.width)
    }

    // MARK: - Overlay windows

    private func setupOverlays(in scene: UIWindowScene) {
        guard overlayWindow == nil else { return }

        let handle = DockHandleController()
        let panel = DockPanelController()
        let host = DockPanelHostController(panelController: panel)
        let scale = DockScaleControlController()
        host.loadViewIfNeeded()

        let root = DockOverlayRootController(handleController: handle,
                                             panelHostController: host,
                                             scaleController: scale)
        let window = DockOverlayWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        window.windowLevel = UIWindow.Level(rawValue: 1990)
        window.backgroundColor = .clear
        window.isOpaque = false
        window.isHidden = true
        window.rootViewController = root

        overlayWindow = window
        handleController = handle
        panelController = panel
        panelHostController = host
        scaleControl = scale

        scale.onValueChanged = { [weak self] value in
            guard let self, let controller = self.scaleTarget?.controller else { return }
            HostIntegration.setScale(value, for: controller)
        }
        scale.onDismissRequested = { [weak self] in
            self?.finishScaleAdjustment(animated: true)
        }

        handle.side = prefs.side
        handle.onOpen = { [weak self] in self?.toggleDockFromHandle() }
        handle.onDragBegan = { [weak self] point in self?.handleDragBegan(at: point) }
        handle.onDragMoved = { [weak self] point in self?.handleDragMoved(at: point) }
        handle.onDragEnded = { [weak self] point in self?.handleDragEnded(at: point) }
        handle.onDragCancelled = { [weak self] in self?.handleDragCancelled() }
        handle.onDrawerPanBegan = { [weak self] inward in
            self?.handleDrawerPanBegan(initialInward: inward)
        }
        handle.onDrawerPanChanged = { [weak self] total in
            self?.handleDrawerPanChanged(totalInward: total)
        }
        handle.onDrawerPanEnded = { [weak self] velocity in
            self?.handleDrawerPanEnded(inwardVelocity: velocity)
        }
        handle.onDrawerPanCancelled = { [weak self] in
            self?.handleDrawerPanCancelled()
        }

        host.onOutsideTap = { [weak self] in self?.hidePanel(animated: true) }
        panel.onActivate = { [weak self] entry in self?.activate(entry) }
        panel.onHome = { [weak self] in self?.hideAllWindowsAndReturnHome() }
        panel.menuBuilder = { [weak self] entry in
            self?.menuBuilder.menu(for: entry) ?? UIMenu(children: [])
        }
        panel.onInteraction = { [weak self] in self?.noteInteraction() }
        panel.onMenuOpen = { [weak self] in self?.menuDidOpen() }
        panel.onMenuClose = { [weak self] in self?.menuDidClose() }
        host.view.isHidden = true
    }

    // MARK: - Entries

    private func matchingRunning(for pin: PinnedApp) -> RunningWindow? {
        let installed = AppCatalog.shared.app(matching: pin)
        if let running = registry.windows.first(where: {
            $0.relativeBundlePath == pin.relativeBundlePath && $0.isShared == installed?.isShared
        }) {
            return running
        }
        if let running = registry.windows.first(where: {
            $0.relativeBundlePath == pin.relativeBundlePath
        }) {
            return running
        }
        if let installed {
            if let running = registry.windows.first(where: {
                installed.containerUUIDs.contains($0.appUUID)
            }) {
                return running
            }
            if !installed.bundleIdentifier.isEmpty,
               let running = registry.windows.first(where: {
                   $0.bundleIdentifier == installed.bundleIdentifier
               }) {
                return running
            }
        }
        return nil
    }

    private func installedApp(for running: RunningWindow) -> InstalledApp? {
        AppCatalog.shared.app(forContainer: running.appUUID,
                              bundleIdentifier: running.bundleIdentifier)
    }

    private func makeEntries() -> (entries: [DockEntry], pinnedCount: Int) {
        var used = Set<String>()
        var entries: [DockEntry] = []

        for pin in prefs.pinned {
            let running = matchingRunning(for: pin)
            if let running { used.insert(running.appUUID) }
            let installed = AppCatalog.shared.app(matching: pin)
                ?? running.flatMap { installedApp(for: $0) }
            entries.append(DockEntry(id: "pin:" + pin.id,
                                     pin: pin,
                                     running: running,
                                     installed: installed,
                                     title: installed?.displayName ?? running?.name ?? pin.fallbackTitle,
                                     icon: installed?.lightIcon,
                                     darkIcon: installed?.darkIcon))
        }

        let pinnedCount = entries.count
        for running in registry.windows where !used.contains(running.appUUID) {
            let installed = installedApp(for: running)
            entries.append(DockEntry(id: "run:" + running.appUUID,
                                     pin: nil,
                                     running: running,
                                     installed: installed,
                                     title: installed?.displayName ?? running.name,
                                     icon: installed?.lightIcon,
                                     darkIcon: installed?.darkIcon))
        }
        return (entries, pinnedCount)
    }

    private func updateHandleVisibility(using entries: [DockEntry], scene: UIWindowScene) {
        guard scaleTarget == nil else { return }
        guard let overlayWindow, let controller = handleController else { return }
        guard dragGrabOffset == nil else { return }
        let shouldShow = prefs.enabled && !entries.isEmpty
        if shouldShow {
            if controller.side != prefs.side { controller.side = prefs.side }
            let frame = handleFrame(side: prefs.side,
                                   ratio: prefs.handleYRatio,
                                   scene: scene,
                                   progress: drawer.progress,
                                   elastic: drawer.elastic)
            if controller.view.frame != frame { controller.view.frame = frame }
            if overlayWindow.isHidden {
                controller.prepareForDisplay()
                overlayWindow.alpha = 1
                overlayWindow.isHidden = false
            }
        } else if !overlayWindow.isHidden {
            overlayWindow.isHidden = true
        }
    }

    /// Move the handle while it is visible as part of the open drawer.
    /// Its x is a function of drawer progress; its y is the saved ratio.
    private func updateHandleFrame(in scene: UIWindowScene) {
        guard let overlayWindow, let controller = handleController else { return }
        if controller.side != prefs.side { controller.side = prefs.side }
        let frame = handleFrame(side: prefs.side,
                              ratio: prefs.handleYRatio,
                              scene: scene,
                              progress: drawer.progress,
                              elastic: drawer.elastic)
        if controller.view.frame != frame { controller.view.frame = frame }
        if overlayWindow.isHidden {
            controller.prepareForDisplay()
            overlayWindow.alpha = 1
            overlayWindow.isHidden = false
        }
    }

    // MARK: - Handle gestures

    private func handleDragBegan(at point: CGPoint) {
        guard scaleTarget == nil else { return }
        guard !panelIsOpen, !drawer.isPanning, !drawer.isAnimating, drawer.progress == 0
        else { return }
        guard let controller = handleController, activeScene() != nil else { return }
        // `point` is in overlay-window coordinates.  Store the finger's
        // offset *inside the handle* so subtracting it on every move keeps
        // the original position instead of treating the offset as an origin.
        dragGrabOffset = CGPoint(x: point.x - controller.view.frame.minX,
                                 y: point.y - controller.view.frame.minY)
        dragStartSide = prefs.side
        dragStartRatio = prefs.handleYRatio
        UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
        controller.view.layer.removeAllAnimations()
    }

    private func handleDragMoved(at point: CGPoint) {
        guard let controller = handleController, let grab = dragGrabOffset,
              let scene = activeScene() else { return }
        // `point` is now expressed in the overlay window's coordinates.
        let origin = CGPoint(x: point.x - grab.x, y: point.y - grab.y)
        controller.view.frame.origin = geometry(in: scene).clampedHandleOrigin(origin)
    }

    private func handleDragEnded(at point: CGPoint) {
        guard dragGrabOffset != nil else { return }
        guard let controller = handleController, let scene = activeScene() else {
            dragGrabOffset = nil
            return
        }
        let g = geometry(in: scene)
        let newSide: DockSide = controller.view.frame.midX < g.bounds.midX ? .left : .right
        let newRatio = g.handleRatio(forCenterY: controller.view.frame.midY)
        prefs.side = newSide
        prefs.handleYRatio = newRatio
        handleController?.side = newSide
        dragGrabOffset = nil
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        animateHandle(to: handleFrame(side: newSide, ratio: newRatio, scene: scene))
        if dragStartSide != newSide {
            UISelectionFeedbackGenerator().selectionChanged()
        }
    }

    private func handleDragCancelled() {
        guard dragGrabOffset != nil else { return }
        guard let scene = activeScene() else {
            dragGrabOffset = nil
            return
        }
        dragGrabOffset = nil
        if let side = dragStartSide, let ratio = dragStartRatio {
            prefs.side = side
            prefs.handleYRatio = ratio
            handleController?.side = side
            animateHandle(to: handleFrame(side: side, ratio: ratio, scene: scene))
        }
    }

    private func animateHandle(to frame: CGRect) {
        guard let controller = handleController else { return }
        UIView.animate(withDuration: 0.25, delay: 0, usingSpringWithDamping: 0.82,
                       initialSpringVelocity: 0.4, options: [.allowUserInteraction]) {
            controller.view.frame = frame
        }
    }

    // MARK: - Open / close panel

    private func noteInteraction() {
        guard panelIsOpen, !drawer.isAnimating, !drawer.isPanning else { return }
        scheduleAutoHide()
    }

    private func menuDidOpen() {
        menuHoldCount += 1
        hideWork?.cancel()
        hideWork = nil
    }

    private func menuDidClose() {
        menuHoldCount = max(0, menuHoldCount - 1)
        // Losing menu focus is a dismissal, not an ordinary icon tap.
        // Close the whole dock right away instead of leaving it up for
        // another auto-hide interval.
        if panelIsOpen && menuHoldCount == 0 { hidePanel(animated: true) }
    }

    private func scheduleAutoHide() {
        hideWork?.cancel()
        hideWork = nil
        guard panelIsOpen, !drawer.isAnimating, !drawer.isPanning, menuHoldCount == 0 else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.panelIsOpen, !self.drawer.isAnimating,
                  !self.drawer.isPanning, self.menuHoldCount == 0 else { return }
            self.hidePanel(animated: true)
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + prefs.clampedAutoHideDelay,
                                      execute: work)
    }

    /// A tap on the handle toggles the drawer.  Dragging is handled
    /// separately by the continuous pan callbacks.
    private func toggleDockFromHandle() {
        guard started, scaleTarget == nil else { return }
        if panelIsOpen {
            guard !drawer.isAnimating, !drawer.isPanning else { return }
            hidePanel(animated: true)
        } else {
            openDock()
        }
    }

    private func openDock() {
        guard started, scaleTarget == nil, !panelIsOpen, !drawer.isPanning, !drawer.isAnimating,
              drawer.progress == 0, activeScene() != nil else { return }
        guard preparePanelForPresentation() else { return }
        animateDrawer(to: 1)
    }

    /// Build the panel content and make the drawer window visible at its
    /// current progress (zero when called from the collapsed state).
    /// Shared by tap-to-open and the finger-tracked drag begin.
    @discardableResult
    private func preparePanelForPresentation() -> Bool {
        guard let scene = activeScene(),
              let panelHostController, let panelController, overlayWindow != nil else { return false }
        if panelIsOpen { return true }
        let state = makeEntries()
        guard !state.entries.isEmpty else { return false }
        let hasSeparator = state.pinnedCount > 0 && state.pinnedCount < state.entries.count
        hideWork?.cancel()
        hideWork = nil
        menuHoldCount = 0
        panelIsOpen = true
        panelContentSize = DockPanelController.preferredSize(
            entryCount: state.entries.count,
            hasSeparator: hasSeparator,
            iconSize: prefs.clampedIconSize)
        panelController.setEntries(state.entries,
                                   pinnedCount: state.pinnedCount,
                                   iconSize: prefs.clampedIconSize)
        panelController.view.alpha = 1
        panelController.view.transform = .identity
        panelHostController.view.isHidden = false
        drawer.resetPosition()
        positionPanelWindow(in: scene)
        updateHandleFrame(in: scene)
        return true
    }

    private func positionPanelWindow(in scene: UIWindowScene) {
        guard let panelHostController else { return }
        let frame = geometry(in: scene).panelFrame(
            side: prefs.side,
            progress: drawer.progress,
            elastic: drawer.elastic,
            width: panelContentSize.width,
            contentHeight: panelContentSize.height,
            maxHeightRatio: prefs.clampedMaxHeightRatio,
            handleCenterY: handleController?.view.frame.midY)
        panelHostController.setPanelFrame(frame)
    }

    // MARK: - Finger-tracked drawer

    /// Called when a pan that started in the handle area begins.  The
    /// initial translation happened before UIPan entered .began.
    private func handleDrawerPanBegan(initialInward: CGFloat) {
        guard !drawer.isAnimating else { return }
        if !panelIsOpen {
            // Start following the finger immediately.  If the initial
            // translation is outward it simply remains at progress 0;
            // moving inward in the same gesture then opens it.
            guard preparePanelForPresentation() else { return }
        }
        hideWork?.cancel()
        hideWork = nil
        drawer.beginPan()
        updateDrawerPan(totalInward: initialInward)
    }

    private func handleDrawerPanChanged(totalInward: CGFloat) {
        guard drawer.isPanning else { return }
        updateDrawerPan(totalInward: totalInward)
    }

    private func updateDrawerPan(totalInward: CGFloat) {
        let travel = max(1, panelContentSize.width + DockHandleMetrics.edgeGap)
        drawer.updatePan(totalInward: totalInward, travel: travel)
        if let scene = activeScene() {
            positionPanelWindow(in: scene)
            updateHandleFrame(in: scene)
        }
    }

    private func handleDrawerPanEnded(inwardVelocity: CGFloat) {
        guard drawer.isPanning else { return }
        let target = drawer.targetAfterRelease(inwardVelocity: inwardVelocity)
        drawer.endPan()
        animateDrawer(to: target, spring: true)
    }

    private func handleDrawerPanCancelled() {
        guard drawer.isPanning else { return }
        let target: CGFloat = drawer.progress >= 0.5 ? 1 : 0
        drawer.endPan()
        animateDrawer(to: target, spring: true)
    }

    private func animateDrawer(to target: CGFloat, spring: Bool = false) {
        guard let scene = activeScene() else { return }
        drawer.beginAnimation(to: target)
        let geometry = {
            self.positionPanelWindow(in: scene)
            self.updateHandleFrame(in: scene)
        }
        let completion: (Bool) -> Void = { [weak self] _ in
            guard let self else { return }
            self.drawer.finishAnimation(at: target)
            if target <= 0.0001 {
                self.panelIsOpen = false
                self.panelHostController?.view.isHidden = true
                if let scale = self.scaleTarget {
                    self.presentScaleControl(for: scale)
                } else {
                    self.refreshHandleAfterClose()
                }
            } else {
                self.scheduleAutoHide()
            }
        }
        if spring {
            UIView.animate(withDuration: 0.38, delay: 0, usingSpringWithDamping: 0.78,
                           initialSpringVelocity: 0.6,
                           options: [.allowUserInteraction, .beginFromCurrentState],
                           animations: geometry, completion: completion)
        } else if target > 0 {
            UIView.animate(withDuration: 0.24, delay: 0,
                           options: [.curveEaseOut, .allowUserInteraction],
                           animations: geometry, completion: completion)
        } else {
            UIView.animate(withDuration: 0.2, delay: 0,
                           options: [.curveEaseIn, .allowUserInteraction],
                           animations: geometry, completion: completion)
        }
    }

    private func hidePanel(animated: Bool) {
        guard panelIsOpen, !drawer.isAnimating, !drawer.isPanning else { return }
        menuHoldCount = 0
        hideWork?.cancel()
        hideWork = nil
        if animated {
            animateDrawer(to: 0)
        } else {
            drawer.resetPosition()
            panelIsOpen = false
            if let scene = activeScene() {
                positionPanelWindow(in: scene)
                updateHandleFrame(in: scene)
            }
            panelHostController?.view.isHidden = true
            refreshHandleAfterClose()
        }
    }

    private func refreshHandleAfterClose() {
        guard !panelIsOpen, let scene = activeScene() else { return }
        updateHandleVisibility(using: makeEntries().entries, scene: scene)
    }

    /// The first fixed dock icon: minimize every multitask window and
    /// leave the LiveContainer host UI in front.
    private func hideAllWindowsAndReturnHome() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        hidePanel(animated: true)

        // minimizeAllWindowsWithExcept: is a required bootstrap selector, so
        // the host's own minimize-all animation is always available here.
        if let manager {
            HostIntegration.minimizeAllWindows(manager: manager)
        }
        registry.notifyChanged()
    }

    // MARK: - Window title-menu actions

    private func copyPID(_ entry: DockEntry) {
        guard let appScene = entry.running?.appScene,
              let pid = HostIntegration.processID(of: appScene) else { return }
        UIPasteboard.general.string = String(pid)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private func togglePictureInPicture(_ entry: DockEntry) {
        guard let appScene = entry.running?.appScene,
              HostIntegration.isAppRunning(appScene) else { return }
        HostIntegration.togglePictureInPicture(appScene)
    }

    private func beginScaleAdjustment(_ entry: DockEntry) {
        guard scaleTarget == nil,
              let running = entry.running,
              let appScene = running.appScene,
              HostIntegration.isAppRunning(appScene),
              let handle = handleController,
              !drawer.isPanning
        else { return }
        // The menu can dismiss before or after its action handler.  If
        // menuDidClose already started the close, take over that animation;
        // if the panel is still opening, leave it alone.
        if drawer.isAnimating && drawer.progress > 0.0001 { return }

        scaleTarget = running
        isScaleControlVisible = false
        isScaleDismissing = false

        // From this point the handle is a hidden, inert surface until the
        // HUD has finished sliding out.
        handle.prepareForDisplay()
        handle.view.isUserInteractionEnabled = false
        handle.view.accessibilityElementsHidden = true
        UIView.animate(withDuration: 0.18, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            handle.view.alpha = 0
        }

        if panelIsOpen {
            if !drawer.isAnimating {
                hidePanel(animated: true)
            }
        } else {
            presentScaleControl(for: running)
        }
    }

    private func presentScaleControl(for target: RunningWindow) {
        guard let scaleControl,
              let scene = activeScene(),
              let controller = target.controller,
              let appScene = target.appScene,
              HostIntegration.isAppRunning(appScene),
              registry.windows.contains(where: { $0 === target })
        else {
            scaleTarget = nil
            isScaleControlVisible = false
            restoreHandleAfterScale(animated: false)
            return
        }
        let frame = scaleControlFrame(in: scene)
        isScaleControlVisible = true
        scaleControl.present(value: HostIntegration.scaleRatio(for: controller),
                             frame: frame, side: prefs.side)
    }

    private func scaleControlFrame(in scene: UIWindowScene) -> CGRect {
        let g = geometry(in: scene)
        let metrics = DockScaleControlMetrics(screenSize: g.bounds.size)
        let size = metrics.restingSize
        let growth = (metrics.activeSize.height - size.height) / 2
        let verticalMargin: CGFloat = 18 + growth
        let x: CGFloat = prefs.side == .left
            ? g.bounds.minX + g.safe.left + DockHandleMetrics.edgeGap
            : g.bounds.maxX - g.safe.right - DockHandleMetrics.edgeGap - size.width
        let anchorY = handleFrame(side: prefs.side,
                                  ratio: prefs.handleYRatio,
                                  scene: scene).midY
        let minY = g.bounds.minY + g.safe.top + verticalMargin
        let maxY = max(minY, g.bounds.maxY - g.safe.bottom - size.height - verticalMargin)
        let y = min(max(anchorY - size.height / 2, minY), maxY)
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }

    private func positionScaleControl(in scene: UIWindowScene) {
        scaleControl?.updateLayout(frame: scaleControlFrame(in: scene), side: prefs.side)
    }

    private func finishScaleAdjustment(animated: Bool) {
        guard isScaleControlVisible, let scaleControl, !isScaleDismissing else { return }
        isScaleDismissing = true
        scaleControl.dismiss(animated: animated) { [weak self] in
            guard let self else { return }
            self.isScaleControlVisible = false
            self.isScaleDismissing = false
            self.scaleTarget = nil
            self.restoreHandleAfterScale(animated: animated)
        }
    }

    private func restoreHandleAfterScale(animated: Bool) {
        guard let handle = handleController else { return }
        handle.prepareForDisplay()
        handle.view.isUserInteractionEnabled = true
        handle.view.accessibilityElementsHidden = false
        if let scene = activeScene() {
            updateHandleVisibility(using: makeEntries().entries, scene: scene)
        }
        if animated {
            UIView.animate(withDuration: 0.28, delay: 0,
                           options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]) {
                handle.view.alpha = 1
            }
        } else {
            handle.view.alpha = 1
        }
    }

    // MARK: - Refresh after host changes

    func noteAddedWindow(view: UIView?) {
        DispatchQueue.main.async { self.refresh() }
    }

    func refresh() {
        guard started else { return }
        if let target = scaleTarget {
            if registry.windows.contains(where: { $0 === target }) { return }
            if isScaleControlVisible {
                finishScaleAdjustment(animated: false)
            } else {
                // The drawer is mid-close; its completion handles the
                // missing target as an ordinary close.
                scaleTarget = nil
                isScaleControlVisible = false
                restoreHandleAfterScale(animated: false)
            }
            return
        }
        // Never re-layout the drawer while a finger or our own transition
        // currently owns its geometry.
        if drawer.isAnimating || drawer.isPanning { return }
        let state = makeEntries()
        if panelIsOpen, let panelController {
            let hasSeparator = state.pinnedCount > 0 && state.pinnedCount < state.entries.count
            panelContentSize = DockPanelController.preferredSize(
                entryCount: state.entries.count,
                hasSeparator: hasSeparator,
                iconSize: prefs.clampedIconSize)
            panelController.setEntries(state.entries,
                                       pinnedCount: state.pinnedCount,
                                       iconSize: prefs.clampedIconSize)
            if let scene = activeScene() {
                positionPanelWindow(in: scene)
                updateHandleFrame(in: scene)
            }
        } else if let scene = activeScene() {
            updateHandleVisibility(using: state.entries, scene: scene)
        }
    }

    // MARK: - Actions

    private func activate(_ entry: DockEntry) {
        noteInteraction()
        if let running = entry.running {
            focus(running)
            hidePanel(animated: true)
            return
        }
        if let pin = entry.pin {
            launchPinned(pin, entry: entry)
            hidePanel(animated: true)
        }
    }

    /// Focus a window from its own title bar using the same host launch /
    /// focus path as tapping its Dock icon.  Returns whether the window was
    /// not already the frontmost visible window so the caller can decide if
    /// a focus haptic is meaningful.
    @discardableResult
    func focusWindow(forController controller: NSObject) -> Bool {
        guard let running = registry.windows.first(where: { $0.controller === controller }),
              let view = running.view
        else { return false }
        let wasFrontmost = view.superview?.subviews.last(where: {
            !$0.isHidden && $0.alpha >= 0.05
        }) === view
        noteInteraction()
        focus(running)
        return !wasFrontmost
    }

    /// Raise a visible window for traffic-light interactions without going
    /// through the host's `bringMultitaskViewToFront`, which plays its
    /// bring-to-front scale bounce for every visible window.  Returning true
    /// means the window was actually moved in front.
    @discardableResult
    func raiseWindowWithoutBounce(forController controller: NSObject) -> Bool {
        guard let running = registry.windows.first(where: { $0.controller === controller }),
              let view = running.view
        else { return false }
        let wasFrontmost = view.superview?.subviews.last(where: {
            !$0.isHidden && $0.alpha >= 0.05
        }) === view
        noteInteraction()
        guard !wasFrontmost else { return false }
        view.superview?.bringSubviewToFront(view)
        if let owner = running.controller {
            WindowChrome.enforce(owner)
        }
        return true
    }

    private func focus(_ running: RunningWindow) {
        // bringMultitaskViewToFront(uuid:from:) is Swift-only (no @objc), and
        // release builds don't export a callable symbol for it, so it cannot
        // be reached with NSSelectorFromString/perform.  However, LCAppModel's
        // add-on bridge runFromObjectiveC → runApp calls that private helper
        // itself when a window for the container already exists.  Route focus
        // through the host instead of duplicating its PiP/animation behavior.
        if let app = installedApp(for: running) {
            HostIntegration.launch(app.model,
                                   containerFolderName: running.appUUID,
                                   multitask: true) { [weak self, weak running] error in
                if error != nil, let running { self?.focusLocally(running) }
            }
            return
        }
        focusLocally(running)
    }

    /// Last-resort focus when no host app model is available.  The normal path
    /// above lets LiveContainer bring the window forward and handle PiP etc.
    private func focusLocally(_ running: RunningWindow) {
        guard let view = running.view,
              let controller = running.controller else { return }
        view.layer.removeAllAnimations()
        view.isHidden = false
        view.alpha = 1
        view.transform = .identity
        view.superview?.bringSubviewToFront(view)
        if let superview = view.superview {
            superview.layoutIfNeeded()
        }
        WindowChrome.enforce(controller)
        registry.notifyChanged()
    }

    private func launchPinned(_ pin: PinnedApp, entry: DockEntry) {
        guard let app = entry.installed else {
            showAlert(title: L10n.string(.alertAppNotFoundTitle),
                      message: L10n.string(.alertAppNotFoundMessage))
            return
        }
        HostIntegration.launch(app.model, containerFolderName: entry.container) { [weak self] error in
            guard let error else { return }
            self?.showAlert(title: L10n.string(.alertCannotOpenTitle),
                            message: error.localizedDescription)
        }
    }

    private func togglePin(_ entry: DockEntry) {
        if let pin = entry.pin {
            prefs.removePin(pin)
        } else {
            guard let path = entry.relativeBundlePath, !path.isEmpty else { return }
            prefs.addPin(PinnedApp(relativeBundlePath: path,
                                   isShared: entry.installed?.isShared ?? entry.isShared))
        }
        refresh()
    }

    /// Unhide and bring the window to the front without changing its
    /// maximized state.  Used by the "Show Window" menu action.
    private func showWindow(_ entry: DockEntry) {
        guard let running = entry.running else { return }
        focus(running)
    }

    /// Toggle LC's maximized-window state.  Make sure a hidden window is
    /// visible before LC starts its frame transition.
    private func fullscreen(_ entry: DockEntry) {
        guard let running = entry.running, let controller = running.controller else { return }
        if let view = running.view, view.isHidden || view.alpha < 0.05 {
            view.isHidden = false
            view.alpha = 1
            view.transform = .identity
            view.superview?.bringSubviewToFront(view)
        }
        perform(controller, "maximizeWindow")
        schedulePostTransitionRefresh(controller)
        focus(running)
    }

    private func hideWindow(_ entry: DockEntry) {
        guard let running = entry.running, let controller = running.controller else { return }
        guard !running.isHidden else { return }
        perform(controller, "minimizeWindow")
    }

    private func quitWindow(_ entry: DockEntry) {
        guard let running = entry.running, let controller = running.controller else { return }
        perform(controller, "closeWindow")
    }

    private func openDataFolder(_ entry: DockEntry) {
        guard let container = entry.container, !container.isEmpty else {
            showAlert(title: L10n.string(.alertNoDataFolderTitle),
                      message: L10n.string(.alertNoDataFolderMessage))
            return
        }
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).last
        guard let path = docs?.appendingPathComponent("Data/Application").appendingPathComponent(container).path,
              let url = URL(string: "shareddocuments://" + path) else { return }
        UIApplication.shared.open(url)
    }

    private func perform(_ object: NSObject, _ selectorName: String) {
        let sel = NSSelectorFromString(selectorName)
        guard object.responds(to: sel) else { return }
        _ = object.perform(sel)
    }

    /// Leaving fullscreen flips `isMaximized` only in `maximizeWindow`'s
    /// completion block.  Re-run LC's layout shortly afterwards so the
    /// top-drag strip and our no-bar constraints match the new state.
    private func schedulePostTransitionRefresh(_ controller: NSObject) {
        WindowChrome.schedulePostTransitionRefresh(controller)
    }

    // MARK: - Small helpers

    private func showAlert(title: String, message: String) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first,
              let host = scene.windows.first(where: { $0 !== overlayWindow }),
              let root = host.rootViewController else { return }
        var top = root
        while let presented = top.presentedViewController { top = presented }
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: L10n.string(.commonOK), style: .default))
        DispatchQueue.main.async { top.present(alert, animated: true) }
    }
}
