import UIKit

/// Sizes for the standalone scale HUD.  The reference values are taken from
/// the current iOS volume HUD on a 402pt-wide reference screen.  Scaling by
/// the shorter screen edge makes the resting and enlarged pill keep those
/// proportions on both phones and in landscape.
struct DockScaleControlMetrics {
    private static let referenceSide: CGFloat = 402
    private static let referenceResting = CGSize(width: 48.2, height: 147.2)
    private static let referenceActive = CGSize(width: 59.1, height: 170.1)

    let scale: CGFloat
    let restingSize: CGSize
    let activeSize: CGSize

    init(screenSize: CGSize) {
        scale = min(screenSize.width, screenSize.height) / Self.referenceSide
        restingSize = CGSize(width: Self.referenceResting.width * scale,
                             height: Self.referenceResting.height * scale)
        activeSize = CGSize(width: Self.referenceActive.width * scale,
                            height: Self.referenceActive.height * scale)
    }
}

private enum DockScalePalette {
    // The system volume HUD stays dark-on-light in both interface styles.
    static let trackTop = UIColor(white: 0.46, alpha: 0.80)
    static let trackBottom = UIColor(white: 0.33, alpha: 0.88)
    static let fill = UIColor(white: 0.985, alpha: 0.97)
    static let rim = UIColor(white: 1, alpha: 0.38)
    static let labelLight = UIColor(white: 0.985, alpha: 0.97)
    static let labelDark = UIColor(white: 0.10, alpha: 0.86)
    static let shadow = UIColor.black
}

/// The pill is one continuous touch and accessibility target.  There is no
/// thumb: a pan anywhere on it adjusts the value by drag distance instead of
/// snapping to the touch position.
private final class DockScalePillView: UIView {
    var onAccessibilityAdjust: ((CGFloat) -> Void)?
    var onTouchBegan: (() -> Void)?
    var onTouchEnded: (() -> Void)?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        onTouchBegan?()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        onTouchEnded?()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        onTouchEnded?()
    }

    override func accessibilityIncrement() {
        onAccessibilityAdjust?(0.05)
    }

    override func accessibilityDecrement() {
        onAccessibilityAdjust?(-0.05)
    }
}

/// The standalone vertical scale control shown after choosing "Scale" from
/// the dock item menu.  The window is a clear full-screen hit surface with
/// no dimming view; only the glass pill is drawn.
final class DockScaleControlController: UIViewController {
    var onValueChanged: ((CGFloat) -> Void)?
    var onDismissRequested: (() -> Void)?

    private static let minimumValue: CGFloat = 0.5
    private static let maximumValue: CGFloat = 2.0
    private static let initialDismissDelay: TimeInterval = 2.5
    private static let postDragDismissDelay: TimeInterval = 0.9
    private static let slideMargin: CGFloat = 24

    private let outsideControl = UIControl()
    private let stage = DockScalePillView()
    private var glassView: UIVisualEffectView!
    private let trackTintView = UIView()
    private let trackGradient = CAGradientLayer()
    private let fillView = UIView()
    private let valueLabel = UILabel()
    private var pan: UIPanGestureRecognizer!

    private var hideWork: DispatchWorkItem?
    private var side: DockSide = .right
    private var restingFrame: CGRect = .zero
    private var currentValue: CGFloat = 1
    private var dragStartValue: CGFloat = 1
    private var lastStep = 100
    private var isShowing = false
    private var isDismissing = false
    private var isTouchActive = false
    private var isExpanded = false
    private var isPresenting = false
    private var isReadyForInteraction = false

    private var metrics: DockScaleControlMetrics {
        DockScaleControlMetrics(screenSize: view.bounds.size)
    }

    override func loadView() {
        let root = UIView(frame: .zero)
        root.backgroundColor = .clear
        view = root

        outsideControl.backgroundColor = .clear
        outsideControl.isAccessibilityElement = false
        outsideControl.addTarget(self, action: #selector(outsideTapped), for: .touchUpInside)
        root.addSubview(outsideControl)

        stage.backgroundColor = .clear
        stage.isUserInteractionEnabled = true
        stage.isAccessibilityElement = true
        stage.accessibilityLabel = L10n.string(.menuScale)
        stage.accessibilityTraits = .adjustable
        stage.onAccessibilityAdjust = { [weak self] delta in
            self?.adjustForAccessibility(delta)
        }
        stage.onTouchBegan = { [weak self] in
            self?.beginTouchInteraction()
        }
        stage.onTouchEnded = { [weak self] in
            self?.endTouchInteraction()
        }
        stage.layer.shadowColor = DockScalePalette.shadow.cgColor
        stage.layer.shadowOpacity = 0.20
        stage.layer.shadowRadius = 12
        stage.layer.shadowOffset = CGSize(width: 0, height: 5)
        root.addSubview(stage)

        let effect: UIVisualEffect
        if #available(iOS 26.0, *) {
            let glass = UIGlassEffect(style: .regular)
            glass.isInteractive = false
            glass.tintColor = UIColor(white: 0.12, alpha: 0.32)
            effect = glass
        } else {
            effect = UIBlurEffect(style: .systemUltraThinMaterialDark)
        }
        glassView = UIVisualEffectView(effect: effect)
        glassView.isUserInteractionEnabled = false
        glassView.clipsToBounds = true
        glassView.layer.cornerCurve = .continuous
        glassView.layer.borderWidth = 0.8
        glassView.layer.borderColor = DockScalePalette.rim.cgColor
        stage.addSubview(glassView)

        trackTintView.isUserInteractionEnabled = false
        trackGradient.colors = [
            DockScalePalette.trackTop.cgColor,
            DockScalePalette.trackBottom.cgColor,
        ]
        trackGradient.startPoint = CGPoint(x: 0.5, y: 0)
        trackGradient.endPoint = CGPoint(x: 0.5, y: 1)
        trackTintView.layer.addSublayer(trackGradient)
        glassView.contentView.addSubview(trackTintView)

        fillView.isUserInteractionEnabled = false
        fillView.backgroundColor = DockScalePalette.fill
        glassView.contentView.addSubview(fillView)

        valueLabel.textAlignment = .center
        valueLabel.textColor = DockScalePalette.labelLight
        valueLabel.adjustsFontSizeToFitWidth = true
        valueLabel.minimumScaleFactor = 0.8
        valueLabel.isAccessibilityElement = false
        valueLabel.layer.shadowColor = UIColor.black.cgColor
        valueLabel.layer.shadowOpacity = 0.22
        valueLabel.layer.shadowRadius = 1
        valueLabel.layer.shadowOffset = CGSize(width: 0, height: 0.5)
        stage.addSubview(valueLabel)

        pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.maximumNumberOfTouches = 1
        // Keep the touch callbacks alive after the pan recognizes so touch up
        // restores the resting size even while a drag is still being tracked.
        pan.cancelsTouchesInView = false
        pan.delaysTouchesBegan = false
        stage.addGestureRecognizer(pan)

        view.isHidden = true
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        outsideControl.frame = view.bounds
        if isShowing, !isPresenting, !isDismissing {
            layoutPill(expanded: isExpanded)
        }
    }

    // MARK: - Presentation

    func present(value: CGFloat, frame: CGRect, side: DockSide) {
        guard !isShowing else { return }
        hideWork?.cancel()
        hideWork = nil
        isShowing = true
        isDismissing = false
        isTouchActive = false
        isExpanded = false
        isPresenting = true
        isReadyForInteraction = false
        self.side = side
        restingFrame = frame
        currentValue = min(max(value, Self.minimumValue), Self.maximumValue)
        lastStep = Int((currentValue * 100).rounded())

        view.isHidden = false
        view.isUserInteractionEnabled = true
        view.accessibilityViewIsModal = true
        view.setNeedsLayout()
        view.layoutIfNeeded()
        layoutPill(expanded: false)
        updateValueDisplay()

        stage.transform = CGAffineTransform(translationX: offscreenTranslation(), y: 0)
        UIView.animate(withDuration: 0.32, delay: 0,
                       usingSpringWithDamping: 0.84, initialSpringVelocity: 0.45,
                       options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.stage.transform = .identity
        } completion: { [weak self] _ in
            guard let self, self.isShowing, self.isPresenting, !self.isDismissing else { return }
            self.isPresenting = false
            self.isReadyForInteraction = true
            self.scheduleAutoDismiss(after: Self.initialDismissDelay)
            UIAccessibility.post(notification: .screenChanged, argument: self.stage)
        }
    }

    /// Update the resting position after rotation or a scene size change.  If
    /// the pill is expanded, it stays anchored to the same edge while resizing.
    func updateLayout(frame: CGRect, side: DockSide) {
        guard isShowing else { return }
        self.side = side
        restingFrame = frame
        guard !isPresenting, !isDismissing else { return }
        layoutPill(expanded: isExpanded)
    }

    func dismiss(animated: Bool, completion: @escaping () -> Void) {
        guard isShowing, !isDismissing else {
            if !isShowing { completion() }
            return
        }
        isDismissing = true
        isReadyForInteraction = false
        isPresenting = false
        isTouchActive = false
        hideWork?.cancel()
        hideWork = nil
        view.isUserInteractionEnabled = false
        let finish: () -> Void = { [weak self] in
            guard let self else { completion(); return }
            self.stage.transform = .identity
            self.view.isHidden = true
            self.view.accessibilityViewIsModal = false
            self.isShowing = false
            self.isDismissing = false
            self.isTouchActive = false
            self.isExpanded = false
            completion()
        }
        if animated {
            let translation = offscreenTranslation()
            UIView.animate(withDuration: 0.22, delay: 0,
                           options: [.curveEaseIn, .beginFromCurrentState]) {
                self.stage.transform = CGAffineTransform(translationX: translation, y: 0)
            } completion: { _ in finish() }
        } else {
            finish()
        }
    }

    /// Horizontal translation that puts the whole pill just outside its edge.
    private func offscreenTranslation() -> CGFloat {
        let halfWidth = stage.bounds.width / 2
        if side == .left {
            return -Self.slideMargin - halfWidth - stage.center.x
        }
        return view.bounds.width + Self.slideMargin + halfWidth - stage.center.x
    }

    // MARK: - Geometry and appearance

    /// The enlarged pill keeps the screen-facing edge fixed: the left edge for
    /// a left-side dock, mirroring to the right edge on a right-side dock.
    private func targetFrame(expanded: Bool) -> CGRect {
        let size = expanded ? metrics.activeSize : metrics.restingSize
        let rest = restingFrame
        let x: CGFloat
        switch side {
        case .left: x = rest.minX
        case .right: x = rest.maxX - size.width
        }
        return CGRect(x: x, y: rest.midY - size.height / 2,
                      width: size.width, height: size.height)
    }

    private func layoutPill(expanded: Bool) {
        let frame = targetFrame(expanded: expanded)
        let size = frame.size
        stage.bounds = CGRect(origin: .zero, size: size)
        stage.center = CGPoint(x: frame.midX, y: frame.midY)

        glassView.frame = stage.bounds
        glassView.layer.cornerRadius = size.width / 2
        stage.layer.shadowPath = UIBezierPath(roundedRect: stage.bounds,
                                              cornerRadius: size.width / 2).cgPath
        trackTintView.frame = stage.bounds
        trackGradient.frame = trackTintView.bounds

        let scale = metrics.scale
        valueLabel.font = .monospacedDigitSystemFont(ofSize: 14 * scale, weight: .semibold)
        valueLabel.frame = CGRect(x: 0, y: 10 * scale,
                                  width: size.width, height: 20 * scale)
        updateFillFrame()
    }

    private func updateFillFrame() {
        guard isViewLoaded else { return }
        let size = stage.bounds.size
        guard size.height > 0, size.width > 0 else { return }
        let range = Self.maximumValue - Self.minimumValue
        let fraction = min(max((currentValue - Self.minimumValue) / range, 0), 1)
        let fillHeight = size.height * fraction
        let fillTop = size.height - fillHeight
        fillView.frame = CGRect(x: 0, y: fillTop, width: size.width, height: fillHeight)

        // Above the fill the value reads light.  When a high scale brings
        // the near-white fill behind most of the top label, flip to dark text.
        let coveredThreshold = valueLabel.frame.minY + valueLabel.frame.height * 0.30
        valueLabel.textColor = fillTop <= coveredThreshold
            ? DockScalePalette.labelDark
            : DockScalePalette.labelLight
    }

    // MARK: - Touch and pan adjustment

    /// Touch down is enough to engage the control: enlarge it right away and
    /// keep the pending slide-out from firing until the finger lifts.  Actual
    /// value changes still use pan distance, not the touch location.
    private func beginTouchInteraction() {
        guard isShowing, isReadyForInteraction, !isDismissing, !isTouchActive else {
            return
        }
        hideWork?.cancel()
        hideWork = nil
        isTouchActive = true
        dragStartValue = currentValue
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        setExpanded(true, animated: true)
    }

    private func endTouchInteraction() {
        guard isShowing, isTouchActive, !isDismissing else { return }
        isTouchActive = false
        setExpanded(false, animated: true)
        scheduleAutoDismiss(after: Self.postDragDismissDelay)
    }

    @objc private func handlePan(_ pan: UIPanGestureRecognizer) {
        switch pan.state {
        case .changed:
            guard isShowing, isTouchActive, !isDismissing else { return }
            let travel = max(metrics.activeSize.height - 24 * metrics.scale, 1)
            let distance = pan.translation(in: view).y
            let delta = -distance / travel * (Self.maximumValue - Self.minimumValue)
            applyValue(dragStartValue + delta)

        case .ended, .cancelled:
            // touchesEnded normally handles this first; this fallback keeps
            // the resting size restoration tied to the pan lifecycle too.
            endTouchInteraction()

        case .began, .possible, .failed:
            break

        @unknown default:
            break
        }
    }

    private func adjustForAccessibility(_ delta: CGFloat) {
        guard isShowing, isReadyForInteraction, !isDismissing, !isTouchActive else { return }
        applyValue(currentValue + delta)
        scheduleAutoDismiss(after: Self.postDragDismissDelay)
    }

    private func applyValue(_ proposed: CGFloat) {
        let value = min(max(proposed, Self.minimumValue), Self.maximumValue)
        let stepped = (value * 100).rounded() / 100
        guard stepped != currentValue else { return }
        currentValue = stepped
        updateValueDisplay()
        onValueChanged?(stepped)

        let step = Int((stepped * 100).rounded())
        if (lastStep - 100) * (step - 100) < 0 {
            UISelectionFeedbackGenerator().selectionChanged()
        }
        lastStep = step
    }

    private func setExpanded(_ expanded: Bool, animated: Bool) {
        isExpanded = expanded
        guard isViewLoaded, !isPresenting, !isDismissing else { return }
        if animated {
            // A visibly under-damped spring lets the pill slightly overshoot
            // its target, then settle.  Begin from the presentation state so a
            // quick touch-up interrupts and reverses the enlargement smoothly.
            let duration: TimeInterval = expanded ? 0.42 : 0.34
            let damping: CGFloat = expanded ? 0.58 : 0.68
            let velocity: CGFloat = expanded ? 0.32 : 0.18
            UIView.animate(withDuration: duration, delay: 0,
                           usingSpringWithDamping: damping,
                           initialSpringVelocity: velocity,
                           options: [.allowUserInteraction, .beginFromCurrentState]) {
                self.layoutPill(expanded: expanded)
            }
        } else {
            layoutPill(expanded: expanded)
        }
    }

    private func updateValueDisplay() {
        let percent = "\(Int((currentValue * 100).rounded()))%"
        valueLabel.text = percent
        stage.accessibilityValue = percent
        updateFillFrame()
    }

    // MARK: - Dismissal

    private func scheduleAutoDismiss(after delay: TimeInterval) {
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isShowing, !self.isDismissing else { return }
            self.onDismissRequested?()
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    @objc private func outsideTapped() {
        guard isShowing, !isDismissing, !isTouchActive else { return }
        hideWork?.cancel()
        hideWork = nil
        onDismissRequested?()
    }

    override func accessibilityPerformEscape() -> Bool {
        guard isShowing, !isDismissing, !isTouchActive else { return false }
        hideWork?.cancel()
        hideWork = nil
        onDismissRequested?()
        return true
    }
}
