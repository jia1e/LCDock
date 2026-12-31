import UIKit

/// The standalone vertical scale control shown after choosing "Scale" from
/// the dock item menu.  The window is a clear full-screen hit surface with
/// no dimming view; only the glass pill is drawn.
///
/// Dragging the transparent UISlider changes the host window's scale through
/// a callback.  Touching down enlarges the HUD, and lifting schedules a short
/// auto-dismiss so the interaction ends without requiring an outside tap.
final class DockScaleControlController: UIViewController {
    static let pillSize = CGSize(width: 56, height: 232)

    var onValueChanged: ((CGFloat) -> Void)?
    var onDismissRequested: (() -> Void)?

    private static let minimumValue: CGFloat = 0.5
    private static let maximumValue: CGFloat = 2.0
    private static let activeScale: CGFloat = 1.09
    private static let initialDismissDelay: TimeInterval = 2.5
    private static let postDragDismissDelay: TimeInterval = 0.9
    private static let slideMargin: CGFloat = 24

    private let outsideControl = UIControl()
    private let stage = UIView()
    private var glassView: UIVisualEffectView!
    private let fillView = UIView()
    private let valueLabel = UILabel()
    private let slider = UISlider()

    private var hideWork: DispatchWorkItem?
    private var side: DockSide = .right
    private var targetCenter: CGPoint = .zero
    private var currentValue: CGFloat = 1
    private var lastStep: Int = 100
    private var isShowing = false
    private var isDismissing = false
    private var isAdjusting = false

    override func loadView() {
        let root = UIView(frame: .zero)
        root.backgroundColor = .clear
        view = root

        outsideControl.backgroundColor = .clear
        outsideControl.isAccessibilityElement = false
        outsideControl.addTarget(self, action: #selector(outsideTapped), for: .touchUpInside)
        root.addSubview(outsideControl)

        stage.isUserInteractionEnabled = true
        stage.layer.shadowColor = UIColor.black.cgColor
        stage.layer.shadowOpacity = 0.18
        stage.layer.shadowRadius = 16
        stage.layer.shadowOffset = CGSize(width: 0, height: 7)
        root.addSubview(stage)

        let effect: UIVisualEffect
        if #available(iOS 26.0, *) {
            let glass = UIGlassEffect(style: .regular)
            glass.isInteractive = true
            effect = glass
        } else {
            effect = UIBlurEffect(style: .systemChromeMaterial)
        }
        glassView = UIVisualEffectView(effect: effect)
        glassView.isUserInteractionEnabled = false
        glassView.clipsToBounds = true
        glassView.layer.cornerCurve = .continuous
        glassView.layer.borderWidth = 0.8
        glassView.layer.borderColor = UIColor.white.withAlphaComponent(0.58).cgColor
        stage.addSubview(glassView)

        fillView.isUserInteractionEnabled = false
        fillView.backgroundColor = UIColor.white.withAlphaComponent(0.93)
        glassView.contentView.addSubview(fillView)

        valueLabel.textAlignment = .center
        valueLabel.font = .monospacedDigitSystemFont(ofSize: 15, weight: .semibold)
        valueLabel.textColor = UIColor.black.withAlphaComponent(0.70)
        valueLabel.adjustsFontSizeToFitWidth = true
        valueLabel.minimumScaleFactor = 0.8
        valueLabel.isAccessibilityElement = false
        stage.addSubview(valueLabel)

        slider.minimumValue = Float(Self.minimumValue)
        slider.maximumValue = Float(Self.maximumValue)
        slider.isContinuous = true
        slider.minimumTrackTintColor = .clear
        slider.maximumTrackTintColor = .clear
        slider.thumbTintColor = .clear
        slider.accessibilityLabel = L10n.string(.menuScale)
        slider.addTarget(self, action: #selector(sliderTouchDown), for: .touchDown)
        slider.addTarget(self, action: #selector(sliderValueChanged), for: .valueChanged)
        slider.addTarget(self, action: #selector(sliderTouchEnded),
                         for: [.touchUpInside, .touchUpOutside, .touchCancel])
        stage.addSubview(slider)

        view.isHidden = true
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        outsideControl.frame = view.bounds
        guard isShowing else { return }
        stage.bounds = CGRect(origin: .zero, size: Self.pillSize)
        stage.center = targetCenter
        glassView.frame = stage.bounds
        glassView.layer.cornerRadius = Self.pillSize.width / 2
        slider.bounds = CGRect(x: 0, y: 0,
                               width: Self.pillSize.height - 28,
                               height: Self.pillSize.width)
        slider.center = CGPoint(x: stage.bounds.midX, y: stage.bounds.midY)
        slider.transform = CGAffineTransform(rotationAngle: -.pi / 2)
        valueLabel.frame = CGRect(x: 0,
                                  y: Self.pillSize.height - 36,
                                  width: Self.pillSize.width,
                                  height: 18)
        updateFillFrame()
        stage.layer.shadowPath = UIBezierPath(
            roundedRect: stage.bounds,
            cornerRadius: Self.pillSize.width / 2).cgPath
    }

    // MARK: - Presentation

    func present(value: CGFloat, frame: CGRect, side: DockSide) {
        guard !isShowing else { return }
        hideWork?.cancel()
        hideWork = nil
        isShowing = true
        isDismissing = false
        isAdjusting = false
        self.side = side
        targetCenter = CGPoint(x: frame.midX, y: frame.midY)
        currentValue = min(max(value, Self.minimumValue), Self.maximumValue)
        lastStep = Int((currentValue * 100).rounded())
        slider.value = Float(currentValue)
        slider.isEnabled = false
        view.isHidden = false
        view.isUserInteractionEnabled = true
        view.accessibilityViewIsModal = true
        updateValueDisplay()

        // -viewDidLayoutSubviews normally ran while this view was hidden.
        // Force the pill's first real layout before computing its offscreen
        // starting position.
        view.setNeedsLayout()
        view.layoutIfNeeded()
        let translation = offscreenTranslation()
        stage.transform = CGAffineTransform(translationX: translation, y: 0)
            .scaledBy(x: 0.96, y: 0.96)
        UIView.animate(withDuration: 0.32, delay: 0,
                       usingSpringWithDamping: 0.84, initialSpringVelocity: 0.45,
                       options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.stage.transform = .identity
        } completion: { [weak self] _ in
            guard let self, self.isShowing, !self.isDismissing else { return }
            self.slider.isEnabled = true
            self.scheduleAutoDismiss(after: Self.initialDismissDelay)
            UIAccessibility.post(notification: .screenChanged, argument: self.slider)
        }
    }

    /// Update the final position after rotation or a scene size change.
    func updateLayout(frame: CGRect, side: DockSide) {
        guard isShowing else { return }
        self.side = side
        targetCenter = CGPoint(x: frame.midX, y: frame.midY)
        guard !isDismissing else { return }
        stage.center = targetCenter
        view.setNeedsLayout()
    }

    func dismiss(animated: Bool, completion: @escaping () -> Void) {
        guard isShowing, !isDismissing else {
            if !isShowing { completion() }
            return
        }
        isDismissing = true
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
            self.isAdjusting = false
            completion()
        }
        if animated {
            let translation = offscreenTranslation()
            UIView.animate(withDuration: 0.22, delay: 0,
                           options: [.curveEaseIn, .beginFromCurrentState]) {
                self.stage.transform = CGAffineTransform(translationX: translation, y: 0)
                    .scaledBy(x: 0.96, y: 0.96)
            } completion: { _ in finish() }
        } else {
            finish()
        }
    }

    private func offscreenTranslation() -> CGFloat {
        let halfWidth = Self.pillSize.width / 2
        if side == .left {
            // Fully off the left edge, not just off the safe area.
            return -Self.slideMargin - halfWidth - stage.center.x
        }
        // Fully off the right edge.
        return view.bounds.width + Self.slideMargin + halfWidth - stage.center.x
    }

    // MARK: - Slider tracking

    @objc private func sliderTouchDown() {
        guard isShowing, !isDismissing else { return }
        hideWork?.cancel()
        hideWork = nil
        isAdjusting = true
        animateStage(active: true)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    @objc private func sliderValueChanged() {
        guard isShowing, !isDismissing else { return }
        let raw = CGFloat(slider.value)
        let stepped = min(max((raw * 100).rounded() / 100, Self.minimumValue),
                          Self.maximumValue)
        currentValue = stepped
        if slider.value != Float(stepped) {
            slider.value = Float(stepped)
        }
        updateValueDisplay()
        onValueChanged?(stepped)

        let step = Int((stepped * 100).rounded())
        if (lastStep - 100) * (step - 100) < 0 {
            UISelectionFeedbackGenerator().selectionChanged()
        }
        lastStep = step

        // VoiceOver adjustments do not send touchDown/touchUp.
        if !isAdjusting {
            scheduleAutoDismiss(after: Self.postDragDismissDelay)
        }
    }

    @objc private func sliderTouchEnded() {
        guard isShowing, !isDismissing else { return }
        isAdjusting = false
        animateStage(active: false)
        scheduleAutoDismiss(after: Self.postDragDismissDelay)
    }

    private func animateStage(active: Bool) {
        let scale = active ? Self.activeScale : 1
        UIView.animate(withDuration: active ? 0.16 : 0.20, delay: 0,
                       usingSpringWithDamping: active ? 0.78 : 0.92,
                       initialSpringVelocity: 0.4,
                       options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.stage.transform = CGAffineTransform(scaleX: scale, y: scale)
        }
    }

    private func updateValueDisplay() {
        let percent = "\(Int((currentValue * 100).rounded()))%"
        valueLabel.text = percent
        slider.accessibilityValue = percent
        updateFillFrame()
    }

    private func updateFillFrame() {
        guard isViewLoaded else { return }
        let total = max(Self.maximumValue - Self.minimumValue, 0.0001)
        let fraction = min(max((currentValue - Self.minimumValue) / total, 0), 1)
        let pathHeight = Self.pillSize.height
        let fillHeight = ceil(pathHeight * fraction)
        fillView.frame = CGRect(x: 0, y: pathHeight - fillHeight,
                                width: Self.pillSize.width, height: fillHeight)
    }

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
        guard isShowing, !isDismissing else { return }
        hideWork?.cancel()
        hideWork = nil
        onDismissRequested?()
    }

    override func accessibilityPerformEscape() -> Bool {
        guard isShowing, !isDismissing else { return false }
        hideWork?.cancel()
        hideWork = nil
        onDismissRequested?()
        return true
    }
}
