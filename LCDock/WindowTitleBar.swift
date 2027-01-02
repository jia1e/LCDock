import UIKit

/// The compact title bar for a decorated window.
///
/// At rest it shows the window title between three small traffic-light dots.
/// Tapping the dots expands them into a liquid-glass button group.  Tapping
/// the rest of the bar raises its window through the same path as the Dock;
/// interacting with the lights raises without the Dock's focus bounce.
/// A long press outside an expanded light starts a window drag.  Maximized
/// windows do not show this bar.
final class WindowTitleBar: UIView, UIGestureRecognizerDelegate {
    static let height: CGFloat = 30

    private enum Metrics {
        static let leadingInset: CGFloat = 10
        static let collapsedTopInset: CGFloat = 2
        static let expandedTopInset: CGFloat = 10
        static let collapsedHeight: CGFloat = 26
        static let expandedHeight: CGFloat = 44
        static let collapsedWidth: CGFloat = 32
        static let expandedWidth: CGFloat = 120
        static let lightSize: CGFloat = 8
        static let expandedLightSize: CGFloat = 30
        static let lightSpacing: CGFloat = 4
        static let expandedLightSpacing: CGFloat = 7
        static let collapsedHitInset: CGFloat = 7
        static let autoCollapseDelay: TimeInterval = 3.0
    }

    private enum Light: Int, CaseIterable {
        case close
        case minimize
        case maximize
    }

    private final class TrafficLightButton: UIButton {
        override func layoutSubviews() {
            super.layoutSubviews()
            layer.cornerRadius = min(bounds.width, bounds.height) / 2
        }
    }

    /// Return `true` when the tap changed which window is frontmost.
    var onRaiseWindow: (() -> Bool)?
    /// Raise without the host's bring-to-front bounce.  Used only while the
    /// user is manipulating the traffic lights.
    var onRaiseWindowWithoutBounce: (() -> Bool)?
    var onCloseWindow: (() -> Void)?
    var onMinimizeWindow: (() -> Void)?
    var onMaximizeWindow: (() -> Void)?

    private weak var controller: NSObject?
    private let titleLabel = UILabel()
    private let lightsHost = UIView()
    private let glassView = UIVisualEffectView()
    private let lightsStack = UIStackView()
    private let separator = UIView()
    private var lightButtons: [TrafficLightButton] = []
    private var lightsWidth: NSLayoutConstraint!
    private var lightWidths: [NSLayoutConstraint] = []
    private var lightHeights: [NSLayoutConstraint] = []
    private var lightsHeight: NSLayoutConstraint!
    private var lightsTop: NSLayoutConstraint!
    private let dismissOverlay = UIControl()
    private var autoCollapseWork: DispatchWorkItem?

    private var lightsExpanded = false
    private var dragStartCenter: CGPoint = .zero
    private var dragStartPoint: CGPoint = .zero
    private var isMovingWindow = false

    init(controller: NSObject) {
        self.controller = controller
        super.init(frame: .zero)

        backgroundColor = .secondarySystemBackground
        accessibilityIdentifier = "lcdock.window.titleBar"

        separator.translatesAutoresizingMaskIntoConstraints = false
        separator.backgroundColor = UIColor.separator.withAlphaComponent(0.55)
        addSubview(separator)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = .label
        titleLabel.textAlignment = .center
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.adjustsFontSizeToFitWidth = true
        titleLabel.minimumScaleFactor = 0.8
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.accessibilityTraits = .header
        addSubview(titleLabel)

        lightsHost.translatesAutoresizingMaskIntoConstraints = false
        lightsHost.layer.shadowColor = UIColor.black.cgColor
        lightsHost.layer.shadowOpacity = 0
        lightsHost.layer.shadowRadius = 12
        lightsHost.layer.shadowOffset = CGSize(width: 0, height: 5)
        addSubview(lightsHost)

        if #available(iOS 26.0, *) {
            let glass = UIGlassEffect(style: .regular)
            glass.isInteractive = false
            glassView.effect = glass
        } else {
            glassView.effect = UIBlurEffect(style: .systemThinMaterial)
        }
        glassView.translatesAutoresizingMaskIntoConstraints = false
        glassView.isUserInteractionEnabled = false
        glassView.clipsToBounds = true
        glassView.layer.cornerCurve = .continuous
        glassView.layer.cornerRadius = Metrics.collapsedHeight / 2
        glassView.alpha = 0
        glassView.transform = CGAffineTransform(scaleX: 0.94, y: 0.94)
        lightsHost.addSubview(glassView)

        lightsStack.translatesAutoresizingMaskIntoConstraints = false
        lightsStack.axis = .horizontal
        lightsStack.alignment = .center
        lightsStack.spacing = Metrics.lightSpacing
        lightsHost.addSubview(lightsStack)

        let colors: [UIColor] = [.systemRed, .systemYellow, .systemGreen]
        let labels: [L10n.Key] = [.windowClose, .windowMinimize, .windowMaximize]
        let identifiers = ["lcdock.window.close", "lcdock.window.minimize", "lcdock.window.maximize"]
        for light in Light.allCases {
            let button = TrafficLightButton(type: .custom)
            button.translatesAutoresizingMaskIntoConstraints = false
            button.tag = light.rawValue
            button.backgroundColor = colors[light.rawValue]
            button.layer.borderWidth = 0.5
            button.layer.borderColor = UIColor.black.withAlphaComponent(0.2).cgColor
            button.layer.shadowColor = UIColor.black.cgColor
            button.layer.shadowOpacity = 0.14
            button.layer.shadowRadius = 1.5
            button.layer.shadowOffset = CGSize(width: 0, height: 1)
            button.isUserInteractionEnabled = false
            button.accessibilityLabel = L10n.string(labels[light.rawValue])
            button.accessibilityIdentifier = identifiers[light.rawValue]
            button.addTarget(self, action: #selector(trafficLightTapped(_:)), for: .touchUpInside)
            lightsStack.addArrangedSubview(button)
            lightButtons.append(button)

            let width = button.widthAnchor.constraint(equalToConstant: Metrics.lightSize)
            let height = button.heightAnchor.constraint(equalToConstant: Metrics.lightSize)
            width.isActive = true
            height.isActive = true
            lightWidths.append(width)
            lightHeights.append(height)
        }

        lightsWidth = lightsHost.widthAnchor.constraint(equalToConstant: Metrics.collapsedWidth)
        lightsWidth.isActive = true
        lightsHeight = lightsHost.heightAnchor.constraint(equalToConstant: Metrics.collapsedHeight)
        lightsHeight.isActive = true
        lightsTop = lightsHost.topAnchor.constraint(equalTo: topAnchor,
                                                     constant: Metrics.collapsedTopInset)
        lightsTop.isActive = true

        dismissOverlay.translatesAutoresizingMaskIntoConstraints = false
        dismissOverlay.backgroundColor = .clear
        dismissOverlay.isHidden = true
        dismissOverlay.isAccessibilityElement = false
        dismissOverlay.addTarget(self, action: #selector(dismissExpandedLights),
                                 for: .touchUpInside)

        NSLayoutConstraint.activate([
            separator.leadingAnchor.constraint(equalTo: leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor),
            separator.bottomAnchor.constraint(equalTo: bottomAnchor),
            separator.heightAnchor.constraint(equalToConstant: 0.5),

            lightsHost.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Metrics.leadingInset),

            glassView.leadingAnchor.constraint(equalTo: lightsHost.leadingAnchor),
            glassView.trailingAnchor.constraint(equalTo: lightsHost.trailingAnchor),
            glassView.topAnchor.constraint(equalTo: lightsHost.topAnchor),
            glassView.bottomAnchor.constraint(equalTo: lightsHost.bottomAnchor),

            lightsStack.centerXAnchor.constraint(equalTo: lightsHost.centerXAnchor),
            lightsStack.centerYAnchor.constraint(equalTo: lightsHost.centerYAnchor),

            titleLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            titleLabel.leadingAnchor.constraint(greaterThanOrEqualTo: lightsHost.trailingAnchor, constant: 6),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12)
        ])

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tap.delegate = self
        tap.cancelsTouchesInView = false
        tap.delaysTouchesBegan = false
        tap.delaysTouchesEnded = false
        addGestureRecognizer(tap)

        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        longPress.delegate = self
        longPress.minimumPressDuration = 0.3
        longPress.allowableMovement = 12
        longPress.numberOfTouchesRequired = 1
        longPress.cancelsTouchesInView = false
        longPress.delaysTouchesBegan = false
        addGestureRecognizer(longPress)

        refreshTitle()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// The expanded glass group is deliberately taller than this view and
    /// reaches into the content area.  UIKit only asks subviews to hit-test
    /// points that pass their parent's `point(inside:)`; extend the bar's hit
    /// region over the expanded group so its buttons stay tappable there.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        if bounds.contains(point) { return true }
        return lightsExpanded && lightsHost.frame.contains(point)
    }

    func refreshTitle() {
        titleLabel.text = (controller as? UIViewController)?.title ?? ""
    }

    /// Animate the three dots into the glass-backed button group, or back.
    func setLightsExpanded(_ expanded: Bool, animated: Bool) {
        guard lightsExpanded != expanded else { return }
        lightsExpanded = expanded

        lightButtons.forEach { $0.isUserInteractionEnabled = expanded }
        if expanded {
            installDismissOverlayIfNeeded()
            dismissOverlay.isHidden = false
            scheduleAutoCollapse()
        } else {
            cancelAutoCollapse()
            dismissOverlay.isHidden = true
        }

        let size = expanded ? Metrics.expandedLightSize : Metrics.lightSize
        let width = expanded ? Metrics.expandedWidth : Metrics.collapsedWidth
        let height = expanded ? Metrics.expandedHeight : Metrics.collapsedHeight
        let spacing = expanded ? Metrics.expandedLightSpacing : Metrics.lightSpacing
        let changes = {
            self.lightsWidth.constant = width
            self.lightsHeight.constant = height
            self.lightsTop.constant = expanded
                ? Metrics.expandedTopInset
                : Metrics.collapsedTopInset
            self.glassView.layer.cornerRadius = height / 2
            let shadowRect = CGRect(x: 0, y: 0, width: width, height: height)
            self.lightsHost.layer.shadowPath = UIBezierPath(roundedRect: shadowRect,
                                                           cornerRadius: height / 2).cgPath
            self.lightsHost.layer.shadowOpacity = expanded ? 0.26 : 0
            self.lightsStack.spacing = spacing
            self.lightWidths.forEach { $0.constant = size }
            self.lightHeights.forEach { $0.constant = size }
            self.glassView.alpha = expanded ? 1 : 0
            self.glassView.transform = expanded
                ? .identity
                : CGAffineTransform(scaleX: 0.94, y: 0.94)
            self.layoutIfNeeded()
        }
        if animated {
            UIView.animate(withDuration: 0.28, delay: 0,
                           usingSpringWithDamping: 0.78, initialSpringVelocity: 0.4,
                           options: [.allowUserInteraction, .beginFromCurrentState],
                           animations: changes)
        } else {
            UIView.performWithoutAnimation(changes)
        }
    }

    private func installDismissOverlayIfNeeded() {
        guard dismissOverlay.superview == nil, let root = superview else { return }
        root.insertSubview(dismissOverlay, belowSubview: self)
        NSLayoutConstraint.activate([
            dismissOverlay.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            dismissOverlay.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            dismissOverlay.topAnchor.constraint(equalTo: root.topAnchor),
            dismissOverlay.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])
    }

    private func scheduleAutoCollapse() {
        autoCollapseWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.lightsExpanded, !self.isMovingWindow else { return }
            self.setLightsExpanded(false, animated: true)
        }
        autoCollapseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Metrics.autoCollapseDelay,
                                      execute: work)
    }

    private func cancelAutoCollapse() {
        autoCollapseWork?.cancel()
        autoCollapseWork = nil
    }

    @objc private func dismissExpandedLights() {
        guard lightsExpanded else { return }
        setLightsExpanded(false, animated: true)
    }

    // MARK: - Gestures

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended else { return }
        let location = gesture.location(in: self)
        let lightsHitArea = lightsHost.frame.insetBy(dx: -Metrics.collapsedHitInset, dy: -2)

        if lightsExpanded {
            // Collapsing the lights is not a normal title-bar click: do not
            // bounce the window or add feedback just for opening/closing them.
            _ = onRaiseWindowWithoutBounce?()
            setLightsExpanded(false, animated: true)
        } else if lightsHitArea.contains(location) {
            _ = onRaiseWindowWithoutBounce?()
            setLightsExpanded(true, animated: true)
        } else if onRaiseWindow?() == true {
            lightImpact()
        }
    }

    @objc private func trafficLightTapped(_ sender: UIButton) {
        guard lightsExpanded, let light = Light(rawValue: sender.tag) else { return }
        _ = onRaiseWindowWithoutBounce?()
        setLightsExpanded(false, animated: false)

        switch light {
        case .close:
            lightImpact()
            onCloseWindow?()
        case .minimize:
            lightImpact()
            onMinimizeWindow?()
        case .maximize:
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            onMaximizeWindow?()
        }
    }

    @objc private func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
        switch gesture.state {
        case .began:
            guard let controller, !Runtime.bool(controller, "isMaximized"),
                  let root = superview, let parent = root.superview
            else { return }

            cancelAutoCollapse()
            _ = onRaiseWindowWithoutBounce?()
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            dragStartCenter = root.center
            dragStartPoint = gesture.location(in: parent)
            isMovingWindow = true

        case .changed:
            guard isMovingWindow, let root = superview, let parent = root.superview else { return }
            let point = gesture.location(in: parent)
            root.center = CGPoint(x: dragStartCenter.x + point.x - dragStartPoint.x,
                                  y: dragStartCenter.y + point.y - dragStartPoint.y)
            updateOriginalFrame()

        case .ended, .cancelled, .failed:
            guard isMovingWindow else { return }
            isMovingWindow = false
            updateOriginalFrame()
            // The enlarged lights stay up for the whole drag and return to
            // dots when the window is released.
            if lightsExpanded { setLightsExpanded(false, animated: true) }

        default:
            break
        }
    }

    private func updateOriginalFrame() {
        guard let controller else { return }
        let selector = NSSelectorFromString("updateOriginalFrame")
        if controller.responds(to: selector) {
            _ = controller.perform(selector)
        }
    }

    private func lightImpact() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    // MARK: - UIGestureRecognizerDelegate

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldReceive touch: UITouch) -> Bool {
        // Expanded lights are ordinary buttons.  In the collapsed state they
        // are disabled so a tap anywhere near the dots expands the group.
        guard lightsExpanded, let touchedView = touch.view else { return true }
        return !lightButtons.contains {
            touchedView === $0 || touchedView.isDescendant(of: $0)
        }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        false
    }
}
