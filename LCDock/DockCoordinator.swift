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

    private var handleWindow: UIWindow?
    private var handleController: DockHandleController?
    private var panelController: DockPanelController?
    private var panelHostController: DockPanelHostController?

    private var panelIsOpen = false
    private var hideWork: DispatchWorkItem?
    private var menuHoldCount = 0

    // The drawer is a continuous, finger-tracked surface. progress 0 is
    // fully collapsed at the edge; 1 is fully open. elastic is the extra
    // inward overshoot (after progress reaches 1) after rubber-banding.
    private var drawerProgress: CGFloat = 0
    private var drawerElastic: CGFloat = 0
    private var drawerPanActive = false
    private var drawerPanStartProgress: CGFloat = 0
    private var isDrawerAnimating = false

    private var dragGrabOffset: CGPoint?
    private var dragStartSide: DockSide?
    private var dragStartRatio: Double?

    private var panelContentSize = CGSize.zero
    private var panelSeparator = false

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
        guard Self.isVirtualMultitaskMode else {
            NSLog("[LCDock] native window multitask mode; plugin disabled")
            return
        }
        guard AppCatalog.isHostAPIReady else {
            NSLog("[LCDock] incompatible LiveContainer build (app-list API missing)")
            return
        }
        started = true
        registerSettingsPage()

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
        if panelIsOpen { hidePanel(animated: false) }
    }

    @objc private func appCatalogDidChange() {
        registry.refreshMetadata()
        refresh()
    }

    /// LiveContainer's native window mode (LCMultitaskMode == 1) does not
    /// create DecoratedAppSceneViewController windows, which is all LCDock
    /// can manage.  The host's own dock has the same virtual-window guard.
    private static var isVirtualMultitaskMode: Bool {
        guard let cls = NSClassFromString("LCSharedUtils"),
              let groupID = Runtime.classObject(cls, "appGroupID") as? String,
              !groupID.isEmpty,
              let shared = UserDefaults(suiteName: groupID)
        else { return true }
        return shared.integer(forKey: "LCMultitaskMode") == 0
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

    private func registerSettingsPage() {
        guard let cls = NSClassFromString("LCUITweakHelper") else { return }
        let sel = NSSelectorFromString("registerSettingsPage:")
        guard let method = class_getClassMethod(cls, sel) else { return }
        typealias Builder = @convention(block) () -> UIViewController
        typealias IMP = @convention(c) (AnyClass, Selector, Builder) -> Void
        let builder: Builder = {
            let host = UIHostingController(rootView: DockSettingsView())
            host.title = "LCDock"
            return host
        }
        let imp = unsafeBitCast(method_getImplementation(method), to: IMP.self)
        imp(cls, sel, builder)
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
        if handleWindow == nil { setupOverlays(in: scene) }
        registry.pruneDeadViews()

        // Geometry is driven directly by the active gesture / animation.
        // A timer tick must not snap the handle or panel mid-flight.
        if isDrawerAnimating || drawerPanActive { return }

        if let window = handleWindow, window.frame != scene.coordinateSpace.bounds {
            window.frame = scene.coordinateSpace.bounds
        }

        if panelIsOpen {
            if !prefs.enabled || makeEntries().entries.isEmpty {
                hidePanel(animated: false)
            } else {
                positionPanelWindow(in: scene)
                updateHandleWindowFrame(in: scene)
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
                                       "notifyDockCollapseChanged"]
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
            WindowChrome.installTopDrag(onControllerOf: subview)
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
        if let key = scene.keyWindow, key !== handleWindow,
           key.windowLevel == .normal {
            return key
        }
        return scene.windows.first(where: {
            $0 !== handleWindow && $0.windowLevel == .normal
        }) ?? scene.windows.first(where: { $0 !== handleWindow })
            ?? scene.windows.first
    }

    private func geometry(in scene: UIWindowScene) -> (bounds: CGRect, safe: UIEdgeInsets) {
        let bounds = scene.coordinateSpace.bounds
        let safe = hostWindow(in: scene)?.safeAreaInsets ?? .zero
        return (bounds, safe)
    }

    private func handleWindowFrame(side: DockSide, ratio: Double,
                                   scene: UIWindowScene,
                                   progress: CGFloat = 0,
                                   elastic: CGFloat = 0) -> CGRect {
        let g = geometry(in: scene)
        let size = DockHandleMetrics.windowSize
        let verticalInset = DockHandleMetrics.verticalInset
        let minCenterY = g.safe.top + verticalInset + size.height / 2
        let maxCenterY = max(minCenterY, g.bounds.height - g.safe.bottom - verticalInset - size.height / 2)
        let centerY = minCenterY + CGFloat(min(1, max(0, ratio))) * (maxCenterY - minCenterY)
        // Safe-area insets follow the interface orientation (Dynamic
        // Island side), and the handle keeps its own small gap from that
        // edge instead of sitting flush against it.
        // The window includes the edge gap inside its touch area (the
        // visible capsule is drawn edgeGap points inside it).
        let leftBase = g.bounds.minX + g.safe.left
        let rightBase = g.bounds.maxX - g.safe.right - size.width
        let baseX = side == .left ? leftBase : rightBase
        let travel = max(0, progress) * (panelContentSize.width + DockHandleMetrics.edgeGap)
            + max(0, elastic)
        let x = side == .left ? baseX + travel : baseX - travel
        return CGRect(x: x, y: centerY - size.height / 2,
                      width: size.width, height: size.height)
    }

    private func ratio(forCenterY centerY: CGFloat, scene: UIWindowScene) -> Double {
        let g = geometry(in: scene)
        let size = DockHandleMetrics.windowSize
        let verticalInset = DockHandleMetrics.verticalInset
        let minCenterY = g.safe.top + verticalInset + size.height / 2
        let maxCenterY = max(minCenterY, g.bounds.height - g.safe.bottom - verticalInset - size.height / 2)
        guard maxCenterY > minCenterY else { return 0.5 }
        return Double(min(1, max(0, (centerY - minCenterY) / (maxCenterY - minCenterY))))
    }

    private func clampedHandleOrigin(_ origin: CGPoint, scene: UIWindowScene) -> CGPoint {
        let g = geometry(in: scene)
        let size = DockHandleMetrics.windowSize
        let inset = DockHandleMetrics.verticalInset
        let minCenterY = g.safe.top + inset + size.height / 2
        let maxCenterY = max(minCenterY, g.bounds.height - g.safe.bottom - inset - size.height / 2)
        let centerY = min(max(minCenterY, origin.y + size.height / 2), maxCenterY)
        let leftInset = g.bounds.minX + g.safe.left
        let rightInset = g.bounds.maxX - g.safe.right
        let x = min(max(origin.x, leftInset), max(leftInset, rightInset - size.width))
        return CGPoint(x: x, y: centerY - size.height / 2)
    }

    // MARK: - Overlay windows

    private func setupOverlays(in scene: UIWindowScene) {
        guard handleWindow == nil else { return }

        let handle = DockHandleController()
        let panel = DockPanelController()
        let host = DockPanelHostController(panelController: panel)
        host.loadViewIfNeeded()

        let root = DockOverlayRootController(handleController: handle,
                                             panelHostController: host)
        let window = DockOverlayWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        window.windowLevel = UIWindow.Level(rawValue: 1990)
        window.backgroundColor = .clear
        window.isOpaque = false
        window.isHidden = true
        window.rootViewController = root

        handleWindow = window
        handleController = handle
        panelController = panel
        panelHostController = host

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
            self?.menu(for: entry) ?? UIMenu(children: [])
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
        AppCatalog.shared.app(dataUUID: running.appUUID)
            ?? running.bundleIdentifier.flatMap { AppCatalog.shared.app(bundleIdentifier: $0) }
            ?? AppCatalog.shared.app(displayName: running.name, dataUUID: nil)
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
        guard let handleWindow, let controller = handleController else { return }
        guard dragGrabOffset == nil else { return }
        let shouldShow = prefs.enabled && !entries.isEmpty
        if shouldShow {
            if controller.side != prefs.side { controller.side = prefs.side }
            let frame = handleWindowFrame(side: prefs.side,
                                           ratio: prefs.handleYRatio,
                                           scene: scene,
                                           progress: drawerProgress,
                                           elastic: drawerElastic)
            if controller.view.frame != frame { controller.view.frame = frame }
            if handleWindow.isHidden {
                controller.prepareForDisplay()
                handleWindow.alpha = 1
                handleWindow.isHidden = false
            }
        } else if !handleWindow.isHidden {
            handleWindow.isHidden = true
        }
    }

    /// Move the handle while it is visible as part of the open drawer.
    /// Its x is a function of drawer progress; its y is the saved ratio.
    private func updateHandleWindowFrame(in scene: UIWindowScene) {
        guard let handleWindow, let controller = handleController else { return }
        if controller.side != prefs.side { controller.side = prefs.side }
        let frame = handleWindowFrame(side: prefs.side,
                                      ratio: prefs.handleYRatio,
                                      scene: scene,
                                      progress: drawerProgress,
                                      elastic: drawerElastic)
        if controller.view.frame != frame { controller.view.frame = frame }
        if handleWindow.isHidden {
            controller.prepareForDisplay()
            handleWindow.alpha = 1
            handleWindow.isHidden = false
        }
    }

    // MARK: - Handle gestures

    private func handleDragBegan(at point: CGPoint) {
        guard !panelIsOpen, !drawerPanActive, !isDrawerAnimating, drawerProgress == 0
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
        controller.view.frame.origin = clampedHandleOrigin(origin, scene: scene)
    }

    private func handleDragEnded(at point: CGPoint) {
        guard dragGrabOffset != nil else { return }
        guard let controller = handleController, let scene = activeScene() else {
            dragGrabOffset = nil
            return
        }
        let g = geometry(in: scene)
        let newSide: DockSide = controller.view.frame.midX < g.bounds.midX ? .left : .right
        let newRatio = ratio(forCenterY: controller.view.frame.midY, scene: scene)
        prefs.side = newSide
        prefs.handleYRatio = newRatio
        handleController?.side = newSide
        dragGrabOffset = nil
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        animateHandle(to: handleWindowFrame(side: newSide, ratio: newRatio, scene: scene))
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
            animateHandle(to: handleWindowFrame(side: side, ratio: ratio, scene: scene))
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
        guard panelIsOpen, !isDrawerAnimating, !drawerPanActive else { return }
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
        guard panelIsOpen, !isDrawerAnimating, !drawerPanActive, menuHoldCount == 0 else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.panelIsOpen, !self.isDrawerAnimating,
                  !self.drawerPanActive, self.menuHoldCount == 0 else { return }
            self.hidePanel(animated: true)
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + prefs.clampedAutoHideDelay,
                                      execute: work)
    }

    /// A tap on the handle toggles the drawer.  Dragging is handled
    /// separately by the continuous pan callbacks.
    private func toggleDockFromHandle() {
        guard started else { return }
        if panelIsOpen {
            guard !isDrawerAnimating, !drawerPanActive else { return }
            hidePanel(animated: true)
        } else {
            openDock()
        }
    }

    private func openDock() {
        guard started, !panelIsOpen, !drawerPanActive, !isDrawerAnimating,
              drawerProgress == 0, activeScene() != nil else { return }
        guard preparePanelForPresentation() else { return }
        animateDrawer(to: 1)
    }

    /// Build the panel content and make the drawer window visible at its
    /// current progress (zero when called from the collapsed state).
    /// Shared by tap-to-open and the finger-tracked drag begin.
    @discardableResult
    private func preparePanelForPresentation() -> Bool {
        guard let scene = activeScene(),
              let panelHostController, let panelController, handleWindow != nil else { return false }
        if panelIsOpen { return true }
        let state = makeEntries()
        guard !state.entries.isEmpty else { return false }
        let hasSeparator = state.pinnedCount > 0 && state.pinnedCount < state.entries.count
        hideWork?.cancel()
        hideWork = nil
        menuHoldCount = 0
        panelIsOpen = true
        panelSeparator = hasSeparator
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
        drawerProgress = 0
        drawerElastic = 0
        positionPanelWindow(in: scene)
        updateHandleWindowFrame(in: scene)
        return true
    }

    private func positionPanelWindow(in scene: UIWindowScene) {
        guard let panelHostController else { return }
        let g = geometry(in: scene)
        let width = panelContentSize.width
        let height = min(panelContentSize.height,
                         max(120, g.bounds.height * CGFloat(prefs.clampedMaxHeightRatio)))
        let handleCenter = handleController?.view.frame.midY
            ?? g.bounds.height / 2
        var y = handleCenter - height / 2
        y = min(max(y, g.safe.top + 6),
                max(g.safe.top + 6, g.bounds.height - g.safe.bottom - height - 6))
        // Respect the orientation's real safe-area on the Dynamic
        // Island side; the opposite side sits flush with the screen edge.
        let x: CGFloat
        let travel = drawerProgress * (width + DockHandleMetrics.edgeGap)
        if prefs.side == .left {
            x = g.bounds.minX + g.safe.left - width
                + travel + drawerElastic
        } else {
            x = g.bounds.maxX - g.safe.right - travel - drawerElastic
        }
        panelHostController.setPanelFrame(CGRect(x: x, y: y, width: width, height: height))
    }

    // MARK: - Finger-tracked drawer

    private func rubberBandOffset(_ distance: CGFloat) -> CGFloat {
        let d = max(0, distance)
        // Resistance grows as the finger goes farther past the fully
        // open edge; 35pt is the asymptotic extra travel.
        return 35 * (1 - 1 / (1 + d / 75))
    }

    /// Called when a pan that started in the handle area begins.  The
    /// initial translation happened before UIPan entered .began.
    private func handleDrawerPanBegan(initialInward: CGFloat) {
        guard !isDrawerAnimating else { return }
        if !panelIsOpen {
            // Start following the finger immediately.  If the initial
            // translation is outward it simply remains at progress 0;
            // moving inward in the same gesture then opens it.
            guard preparePanelForPresentation() else { return }
        }
        hideWork?.cancel()
        hideWork = nil
        drawerPanActive = true
        drawerPanStartProgress = drawerProgress
        updateDrawerPan(totalInward: initialInward)
    }

    private func handleDrawerPanChanged(totalInward: CGFloat) {
        guard drawerPanActive else { return }
        updateDrawerPan(totalInward: totalInward)
    }

    private func updateDrawerPan(totalInward: CGFloat) {
        let travel = max(1, panelContentSize.width + DockHandleMetrics.edgeGap)
        let raw = drawerPanStartProgress + totalInward / travel
        if raw <= 0 {
            drawerProgress = 0
            drawerElastic = 0
        } else if raw <= 1 {
            drawerProgress = raw
            drawerElastic = 0
        } else {
            drawerProgress = 1
            drawerElastic = rubberBandOffset((raw - 1) * travel)
        }
        if let scene = activeScene() {
            positionPanelWindow(in: scene)
            updateHandleWindowFrame(in: scene)
        }
    }

    private func handleDrawerPanEnded(inwardVelocity: CGFloat) {
        guard drawerPanActive else { return }
        drawerPanActive = false
        let progress = drawerProgress
        var target: CGFloat = progress >= 0.5 ? 1 : 0
        if drawerElastic > 0.5 || (inwardVelocity > 350 && progress > 0.15) {
            target = 1
        } else if inwardVelocity < -350 && progress < 0.85 {
            target = 0
        }
        animateDrawer(to: target, spring: true)
    }

    private func handleDrawerPanCancelled() {
        guard drawerPanActive else { return }
        drawerPanActive = false
        animateDrawer(to: drawerProgress >= 0.5 ? 1 : 0, spring: true)
    }

    private func animateDrawer(to target: CGFloat, spring: Bool = false) {
        guard let scene = activeScene() else { return }
        isDrawerAnimating = true
        drawerProgress = target
        drawerElastic = 0
        let geometry = {
            self.positionPanelWindow(in: scene)
            self.updateHandleWindowFrame(in: scene)
        }
        let completion: (Bool) -> Void = { [weak self] _ in
            guard let self else { return }
            self.isDrawerAnimating = false
            if target <= 0.0001 {
                self.panelIsOpen = false
                self.drawerProgress = 0
                self.drawerElastic = 0
                self.panelHostController?.view.isHidden = true
                self.refreshHandleAfterClose()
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
        guard panelIsOpen, !isDrawerAnimating, !drawerPanActive else { return }
        menuHoldCount = 0
        hideWork?.cancel()
        hideWork = nil
        if animated {
            animateDrawer(to: 0)
        } else {
            drawerProgress = 0
            drawerElastic = 0
            panelIsOpen = false
            if let scene = activeScene() {
                positionPanelWindow(in: scene)
                updateHandleWindowFrame(in: scene)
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

        // Prefer LiveContainer's own minimize-all routine: it owns the
        // authoritative running-window list and the same animation that the
        // stock dock's minimize button uses.  The local loop is only a fallback
        // for a host build whose manager lacks the selector.
        if let manager, manager.responds(to: NSSelectorFromString("minimizeAllWindowsWithExcept:")) {
            typealias MinimizeAllIMP = @convention(c) (AnyObject, Selector, AnyObject?) -> Void
            let sel = NSSelectorFromString("minimizeAllWindowsWithExcept:")
            let method = class_getInstanceMethod(type(of: manager), sel)!
            let imp = unsafeBitCast(method_getImplementation(method), to: MinimizeAllIMP.self)
            imp(manager, sel, nil)
        } else {
            for window in registry.windows {
                guard let view = window.view, let controller = window.controller else { continue }
                view.layer.removeAllAnimations()
                perform(controller, "minimizeWindow")
            }
        }
        registry.notifyChanged()
    }

    // MARK: - Refresh after host changes

    func noteAddedWindow(view: UIView?) {
        DispatchQueue.main.async { self.refresh() }
    }

    func refresh() {
        guard started else { return }
        // Never re-layout the drawer while a finger or our own transition
        // currently owns its geometry.
        if isDrawerAnimating || drawerPanActive { return }
        let state = makeEntries()
        if panelIsOpen, let panelController {
            let hasSeparator = state.pinnedCount > 0 && state.pinnedCount < state.entries.count
            panelContentSize = DockPanelController.preferredSize(
                entryCount: state.entries.count,
                hasSeparator: hasSeparator,
                iconSize: prefs.clampedIconSize)
            panelSeparator = hasSeparator
            panelController.setEntries(state.entries,
                                       pinnedCount: state.pinnedCount,
                                       iconSize: prefs.clampedIconSize)
            if let scene = activeScene() {
                positionPanelWindow(in: scene)
                updateHandleWindowFrame(in: scene)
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

    private func focus(_ running: RunningWindow) {
        // bringMultitaskViewToFront(uuid:from:) is Swift-only (no @objc), and
        // release builds don't export a callable symbol for it, so it cannot
        // be reached with NSSelectorFromString/perform.  However, LCAppModel's
        // add-on bridge runFromObjectiveC → runApp calls that private helper
        // itself when a window for the container already exists.  Route focus
        // through the host instead of duplicating its PiP/animation behavior.
        if let app = installedApp(for: running) {
            HostAppLauncher.launch(app.model,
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
            showAlert(title: L10n.text("找不到这个 App", "App not found"),
                      message: L10n.text("它可能已被卸载。请在设置里取消固定，再重新选择。",
                                         "It may have been uninstalled. Unpin it in Settings and choose it again."))
            return
        }
        HostAppLauncher.launch(app.model, containerFolderName: entry.container) { [weak self] error in
            guard let error else { return }
            self?.showAlert(title: L10n.text("无法打开 App", "Cannot open app"),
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
            showAlert(title: L10n.text("没有数据文件夹", "No data folder"),
                      message: L10n.text("这个 App 尚未选择容器，先运行一次或在 App 设置里选择容器。",
                                         "This app has no selected container yet."))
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

    // MARK: - Context menu

    private func menu(for entry: DockEntry) -> UIMenu {
        var sections: [UIMenuElement] = []
        let running = entry.running
        let hasWindowActions = running?.controller != nil

        if let running, let controller = running.controller {
            let maxed = Runtime.bool(controller, "isMaximized")
            let hidden = running.isHidden
            var windowActions: [UIMenuElement] = []

            windowActions.append(UIAction(
                title: maxed ? L10n.text("退出全屏", "Exit Fullscreen")
                             : L10n.text("全屏", "Fullscreen"),
                image: UIImage(systemName: maxed
                                ? "arrow.down.right.and.arrow.up.left"
                                : "arrow.up.left.and.arrow.down.right")) { [weak self] _ in
                self?.fullscreen(entry)
                self?.hidePanel(animated: true)
            })

            if hidden {
                windowActions.append(UIAction(title: L10n.text("显示窗口", "Show Window"),
                                             image: UIImage(systemName: "macwindow")) { [weak self] _ in
                    self?.showWindow(entry)
                    self?.hidePanel(animated: true)
                })
            } else {
                windowActions.append(UIAction(title: L10n.text("隐藏窗口", "Hide Window"),
                                             image: UIImage(systemName: "minus.circle")) { [weak self] _ in
                    self?.hideWindow(entry)
                    self?.hidePanel(animated: true)
                })
            }

            sections.append(UIMenu(title: "", options: .displayInline,
                                   children: windowActions))
        }

        var appActions: [UIMenuElement] = []
        if entry.pin != nil {
            appActions.append(UIAction(title: L10n.text("取消固定", "Unpin"),
                                       image: UIImage(systemName: "pin.slash")) { [weak self] _ in
                self?.togglePin(entry)
                self?.hidePanel(animated: true)
            })
        } else if entry.relativeBundlePath?.isEmpty == false {
            appActions.append(UIAction(title: L10n.text("固定", "Pin"),
                                       image: UIImage(systemName: "pin")) { [weak self] _ in
                self?.togglePin(entry)
                self?.hidePanel(animated: true)
            })
        }

        // Match the app-page menu: shared apps do not have a private
        // data folder at LCPath.dataPath.
        let hasContainer = entry.container?.isEmpty == false && !entry.isShared
        appActions.append(UIAction(title: L10n.text("打开数据文件夹", "Open Data Folder"),
                                   image: UIImage(systemName: "folder"),
                                   attributes: hasContainer ? [] : .disabled) { [weak self] _ in
            self?.openDataFolder(entry)
            self?.hidePanel(animated: true)
        })

        if !appActions.isEmpty {
            sections.append(UIMenu(title: "", options: .displayInline,
                                   children: appActions))
        }

        if hasWindowActions {
            sections.append(UIMenu(title: "", options: .displayInline, children: [
                UIAction(title: L10n.text("退出", "Quit"),
                         image: UIImage(systemName: "xmark.circle"),
                         attributes: .destructive) { [weak self] _ in
                    self?.quitWindow(entry)
                    self?.hidePanel(animated: true)
                }
            ]))
        }

        return UIMenu(title: "", children: sections)
    }

    // MARK: - Small helpers

    private func showAlert(title: String, message: String) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first,
              let host = scene.windows.first(where: { $0 !== handleWindow }),
              let root = host.rootViewController else { return }
        var top = root
        while let presented = top.presentedViewController { top = presented }
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: L10n.text("好", "OK"), style: .default))
        DispatchQueue.main.async { top.present(alert, animated: true) }
    }
}
