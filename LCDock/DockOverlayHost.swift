import UIKit

/// Root of the single overlay window.  Returning nil from the root's own
/// hit test lets touches outside the handle fall through to the host app
/// while the drawer is collapsed.
private final class DockOverlayRootView: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }
}

/// Hosts the handle, panel and scale HUD in one window.  Keeping them in the
/// same view hierarchy makes them the same window level as each other, and
/// lets UIKit's context-menu container sit above them (the panel's own
/// full-screen window used to clip the menu, while a higher-level handle
/// window could cover it).
final class DockOverlayRootController: UIViewController {
    let handleController: DockHandleController
    let panelHostController: DockPanelHostController
    let scaleController: DockScaleControlController

    init(handleController: DockHandleController,
         panelHostController: DockPanelHostController,
         scaleController: DockScaleControlController) {
        self.handleController = handleController
        self.panelHostController = panelHostController
        self.scaleController = scaleController
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let root = DockOverlayRootView(frame: .zero)
        root.backgroundColor = .clear
        view = root

        addChild(panelHostController)
        panelHostController.view.frame = root.bounds
        panelHostController.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        root.addSubview(panelHostController.view)
        panelHostController.didMove(toParent: self)

        // Added after the panel host so it is above the panel / outside
        // button; UIKit inserts its context-menu presentation above both.
        addChild(handleController)
        handleController.view.frame = .zero
        root.addSubview(handleController.view)
        handleController.didMove(toParent: self)

        // The scale HUD is a clear full-screen layer above both.  It stays
        // hidden except while the scale adjustment is active.
        addChild(scaleController)
        scaleController.view.frame = root.bounds
        root.addSubview(scaleController.view)
        scaleController.didMove(toParent: self)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        panelHostController.view.frame = view.bounds
        scaleController.view.frame = view.bounds
    }
}
