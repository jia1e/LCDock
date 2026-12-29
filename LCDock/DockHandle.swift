import UIKit

enum DockHandleMetrics {
    static let visibleSize = CGSize(width: 10, height: 68)
    /// The window is the actual touch target; it is deliberately larger
    /// than the visible capsule so a swipe doesn't need pixel accuracy.
    /// The touch area includes the 10pt gap from the screen/ safe-area
    /// edge to the visible capsule, and extends 52pt inward from there.
    static let windowSize = CGSize(width: 52 + 10, height: 100)
    /// Keep the visible capsule a small distance away from the edge
    /// (on top of any safe-area inset).
    static let edgeGap: CGFloat = 10
    static let verticalInset: CGFloat = 10
}

private final class DockHandleTouchView: UIView {
    var onTouchDown: (() -> Void)?
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        onTouchDown?()
    }
}

/// The small capsule left near the screen edge while the dock is hidden.
final class DockHandleController: UIViewController {
    var onOpen: (() -> Void)?
    var onDragBegan: ((CGPoint) -> Void)?
    var onDragMoved: ((CGPoint) -> Void)?
    var onDragEnded: ((CGPoint) -> Void)?
    var onDragCancelled: (() -> Void)?
    /// Continuous drawer drag. The value is the *total* inward travel in
    /// points since the gesture began, including the initial translation
    /// that occurred before UIPanGestureRecognizer entered .began.
    var onDrawerPanBegan: ((CGFloat) -> Void)?
    var onDrawerPanChanged: ((CGFloat) -> Void)?
    var onDrawerPanEnded: ((CGFloat) -> Void)?
    var onDrawerPanCancelled: (() -> Void)?

    var side: DockSide = .right {
        didSet {
            viewIfLoaded?.setNeedsLayout()
        }
    }

    private let capsule = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
    private let pan = UIPanGestureRecognizer()
    private let longPress = UILongPressGestureRecognizer()
    private let tap = UITapGestureRecognizer()
    private var panBeganAbsX: CGFloat = 0
    private var panBeganInward: CGFloat = 0

    private let defaultAlpha: CGFloat = 0.32
    private let highlightedAlpha: CGFloat = 0.96
    private var alphaWork: DispatchWorkItem?

    override func loadView() {
        let root = DockHandleTouchView(frame: .zero)
        root.backgroundColor = .clear
        root.isUserInteractionEnabled = true
        root.onTouchDown = { [weak self] in self?.highlightForTap() }
        root.isAccessibilityElement = true
        root.accessibilityTraits = .button
        root.accessibilityLabel = L10n.text("显示 Dock", "Show Dock")
        root.accessibilityHint = L10n.text("向内拖动打开 Dock；从 Dock 内向外拖动收起；长按可改变位置",
                                            "Drag inward to open the dock, drag outward to close it; long-press to reposition")
        view = root
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        capsule.isUserInteractionEnabled = false
        capsule.clipsToBounds = true
        capsule.layer.cornerRadius = DockHandleMetrics.visibleSize.width / 2
        capsule.layer.borderWidth = 0.7
        capsule.alpha = defaultAlpha
        capsule.contentView.backgroundColor = DockAppearance.handleFill
        applyAppearance()
        view.addSubview(capsule)

        // The pan is the drawer drag: it tracks continuously in both
        // directions instead of only firing at a fixed trigger point.
        pan.addTarget(self, action: #selector(handlePan(_:)))
        pan.maximumNumberOfTouches = 1
        view.addGestureRecognizer(pan)

        longPress.addTarget(self, action: #selector(handleLongPress(_:)))
        longPress.minimumPressDuration = 0.38
        longPress.allowableMovement = 16
        view.addGestureRecognizer(longPress)

        tap.addTarget(self, action: #selector(handleTap))
        view.addGestureRecognizer(tap)
    }

    private func applyAppearance() {
        capsule.layer.borderColor = DockAppearance.handleBorder
            .resolvedColor(with: traitCollection).cgColor
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard isViewLoaded else { return }
        applyAppearance()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let width = DockHandleMetrics.visibleSize.width
        let height = DockHandleMetrics.visibleSize.height
        let gap = DockHandleMetrics.edgeGap
        let x: CGFloat = side == .left ? gap : view.bounds.width - gap - width
        capsule.frame = CGRect(x: x, y: (view.bounds.height - height) / 2,
                               width: width, height: height)
        applyAppearance()
    }

    /// Reset the resting opacity when the handle comes back after a
    /// closed dock.  Called only on a hidden -> visible transition.
    func prepareForDisplay() {
        alphaWork?.cancel()
        alphaWork = nil
        capsule.layer.removeAllAnimations()
        capsule.alpha = defaultAlpha
    }

    /// Touch feedback: fade from the subtle resting value to a clearly
    /// visible state (low transparency), then after a short delay fade
    /// back to the more transparent resting value.
    private func highlightForTap() {
        alphaWork?.cancel()
        alphaWork = nil
        UIView.animate(withDuration: 0.16, delay: 0, options: [.beginFromCurrentState,
                                                               .allowUserInteraction]) {
            self.capsule.alpha = self.highlightedAlpha
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            UIView.animate(withDuration: 0.55, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.capsule.alpha = self.defaultAlpha
            }
        }
        alphaWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
    }

    @objc private func handleTap() {
        onOpen?()
    }

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began:
            // At this instant the handle view has not moved yet, so this
            // translation is stable. Later changes are measured in the
            // stationary overlay window's coordinate system because the
            // handle view itself moves with the finger.
            let translation = gesture.translation(in: view)
            panBeganInward = side == .left ? translation.x : -translation.x
            panBeganAbsX = windowLocation(of: gesture).x
            onDrawerPanBegan?(panBeganInward)
        case .changed:
            let absoluteX = windowLocation(of: gesture).x
            let delta = side == .left ? absoluteX - panBeganAbsX : panBeganAbsX - absoluteX
            onDrawerPanChanged?(panBeganInward + delta)
        case .ended:
            let velocity = gesture.velocity(in: view).x
            onDrawerPanEnded?(side == .left ? velocity : -velocity)
        case .cancelled, .failed:
            onDrawerPanCancelled?()
        default:
            break
        }
    }

    /// Window coordinates stay stable while the handle view follows the
    /// finger (the window is the full-screen overlay).
    private func windowLocation(of gesture: UIGestureRecognizer) -> CGPoint {
        if let window = view.window { return gesture.location(in: window) }
        return gesture.location(in: view)
    }

    @objc private func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
        let location = windowLocation(of: gesture)
        switch gesture.state {
        case .began:
            onDragBegan?(location)
        case .changed:
            onDragMoved?(location)
        case .ended:
            onDragEnded?(location)
        case .cancelled, .failed:
            onDragCancelled?()
        default:
            break
        }
    }
}
