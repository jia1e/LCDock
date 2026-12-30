import UIKit

/// The visible dock panel.  It is entirely UIKit so the context menu
/// lifecycle (open/close) can pause the auto-hide timer reliably.
final class DockPanelController: UIViewController, UIScrollViewDelegate {
    /// More breathing room at the two ends of the dock than the old 5pt.
    static let verticalPadding: CGFloat = 12
    private static let stackSpacing: CGFloat = 8
    private static let separatorHeight: CGFloat = 5

    var onActivate: ((DockEntry) -> Void)?
    var menuBuilder: ((DockEntry) -> UIMenu)?
    var onInteraction: (() -> Void)?
    var onMenuOpen: (() -> Void)?
    var onMenuClose: (() -> Void)?
    var onHome: (() -> Void)?

    private let background = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
    private let scrollView = UIScrollView()
    private let stack = UIStackView()
    private var entries: [DockEntry] = []
    private var separatorAfterPinned: Int?
    private(set) var iconSize: CGFloat = 52

    override func loadView() {
        let root = UIView(frame: .zero)
        root.backgroundColor = .clear
        root.layer.cornerRadius = 24
        root.layer.cornerCurve = .continuous
        root.layer.masksToBounds = true
        root.layer.borderWidth = 0.6
        root.layer.borderColor = DockAppearance.panelBorder
            .resolvedColor(with: traitCollection).cgColor
        view = root

        background.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(background)
        NSLayoutConstraint.activate([
            background.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            background.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            background.topAnchor.constraint(equalTo: root.topAnchor),
            background.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])

        let tint = UIView()
        tint.translatesAutoresizingMaskIntoConstraints = false
        tint.isUserInteractionEnabled = false
        tint.backgroundColor = DockAppearance.panelFill
        root.addSubview(tint)
        NSLayoutConstraint.activate([
            tint.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            tint.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            tint.topAnchor.constraint(equalTo: root.topAnchor),
            tint.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.alwaysBounceVertical = true
        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.delegate = self
        root.addSubview(scrollView)
        // Full panel width so the edge-side running badges fit beside
        // the icons; the extra top/bottom padding is the open feel.
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: root.topAnchor,
                                             constant: Self.verticalPadding),
            scrollView.bottomAnchor.constraint(equalTo: root.bottomAnchor,
                                               constant: -Self.verticalPadding)
        ])

        if #available(iOS 26.0, *) {
            // iOS 26's UIScrollView edge effects add opaque blurred bands
            // at both ends of the dock. The dock is its own floating
            // surface, so those bands are unwanted.
            scrollView.topEdgeEffect.isHidden = true
            scrollView.bottomEdgeEffect.isHidden = true
        }

        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = Self.stackSpacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            stack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor)
        ])
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        applyAppearance()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard isViewLoaded else { return }
        applyAppearance()
    }

    private func applyAppearance() {
        view.layer.borderColor = DockAppearance.panelBorder
            .resolvedColor(with: traitCollection).cgColor
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        applyAppearance()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        onInteraction?()
    }

    func setEntries(_ entries: [DockEntry], pinnedCount: Int, iconSize: CGFloat) {
        self.entries = entries
        self.iconSize = iconSize
        self.separatorAfterPinned = (pinnedCount > 0 && pinnedCount < entries.count) ? pinnedCount : nil
        rebuild()
        scrollView.setContentOffset(.zero, animated: false)
    }

    private func rebuild() {
        guard isViewLoaded else { return }
        for subview in stack.arrangedSubviews {
            stack.removeArrangedSubview(subview)
            subview.removeFromSuperview()
        }

        let home = DockHomeButtonView(lightIcon: HostIntegration.hostIcons.light,
                                      darkIcon: HostIntegration.hostIcons.dark,
                                      iconSize: iconSize)
        home.onActivate = { [weak self] in self?.onHome?() }
        stack.addArrangedSubview(home)
        home.widthAnchor.constraint(equalToConstant: iconSize).isActive = true
        home.heightAnchor.constraint(equalToConstant: iconSize).isActive = true

        let side = DockPreferences.shared.side
        for (index, entry) in entries.enumerated() {
            if index == separatorAfterPinned {
                stack.addArrangedSubview(makeSeparator())
            }
            let item = DockItemView(entry: entry, iconSize: iconSize, side: side)
            item.onActivate = { [weak self] entry in self?.onActivate?(entry) }
            item.menuBuilder = { [weak self] entry in self?.menuBuilder?(entry) ?? UIMenu(children: []) }
            item.onMenuOpen = { [weak self] in self?.onMenuOpen?() }
            item.onMenuClose = { [weak self] in self?.onMenuClose?() }
            stack.addArrangedSubview(item)
            item.widthAnchor.constraint(equalToConstant: iconSize).isActive = true
            item.heightAnchor.constraint(equalToConstant: iconSize).isActive = true
        }
        view.setNeedsLayout()
    }

    private func makeSeparator() -> UIView {
        let wrapper = UIView()
        wrapper.translatesAutoresizingMaskIntoConstraints = false
        wrapper.heightAnchor.constraint(equalToConstant: Self.separatorHeight).isActive = true
        wrapper.widthAnchor.constraint(equalToConstant: iconSize).isActive = true
        let line = UIView()
        line.backgroundColor = DockAppearance.separator
        line.translatesAutoresizingMaskIntoConstraints = false
        wrapper.addSubview(line)
        NSLayoutConstraint.activate([
            line.centerYAnchor.constraint(equalTo: wrapper.centerYAnchor),
            line.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor, constant: 8),
            line.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor, constant: -8),
            line.heightAnchor.constraint(equalToConstant: 1)
        ])
        return wrapper
    }

    /// Height of the full panel including its top/bottom inset.
    static func preferredSize(entryCount: Int, hasSeparator: Bool,
                              iconSize: CGFloat) -> CGSize {
        // The first fixed item is the LiveContainer/home button.
        let count = max(1, entryCount) + 1
        let separators = hasSeparator ? 1 : 0
        let arranged = count + separators
        let contentHeight = CGFloat(count) * iconSize
            + CGFloat(separators) * separatorHeight
            + CGFloat(max(0, arranged - 1)) * stackSpacing
        return CGSize(width: iconSize + 20,
                      height: ceil(contentHeight) + verticalPadding * 2)
    }
}

/// Full-screen, transparent host for the panel.  Making the source
/// window full-screen is important: UIKit lays out a context menu in the
/// source window's screen, and a panel-sized window led to menus being
/// clipped at the screen edge.  It also gives us a safe outside-tap
/// surface for "lose focus -> close" behaviour.
final class DockPanelHostController: UIViewController {
    let panelController: DockPanelController
    var onOutsideTap: (() -> Void)?
    private var panelFrame: CGRect = .zero
    private let outsideButton = UIButton(type: .custom)

    init(panelController: DockPanelController) {
        self.panelController = panelController
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        let root = UIView(frame: .zero)
        root.backgroundColor = .clear
        view = root

        outsideButton.backgroundColor = .clear
        outsideButton.accessibilityIdentifier = "lcdock.outside"
        outsideButton.addTarget(self, action: #selector(outsideTapped), for: .touchUpInside)
        root.addSubview(outsideButton)

        addChild(panelController)
        root.addSubview(panelController.view)
        panelController.didMove(toParent: self)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        outsideButton.frame = view.bounds
        panelController.view.frame = panelFrame
    }

    func setPanelFrame(_ frame: CGRect) {
        panelFrame = frame
        view.setNeedsLayout()
        view.layoutIfNeeded()
    }

    @objc private func outsideTapped() {
        onOutsideTap?()
    }
}

final class DockHomeButtonView: UIButton {
    var onActivate: (() -> Void)?
    private let iconSize: CGFloat
    private let lightIcon: UIImage?
    private let darkIcon: UIImage?
    private let gradient = CAGradientLayer()

    init(lightIcon: UIImage?, darkIcon: UIImage?, iconSize: CGFloat) {
        self.iconSize = iconSize
        self.lightIcon = lightIcon
        self.darkIcon = darkIcon
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        layer.cornerRadius = iconSize * 0.225
        layer.cornerCurve = .continuous
        layer.masksToBounds = true

        if lightIcon != nil || darkIcon != nil {
            applyIcon()
        } else {
            gradient.colors = [UIColor.systemBlue.cgColor,
                               UIColor(red: 0.25, green: 0.18, blue: 0.75, alpha: 1).cgColor]
            gradient.startPoint = CGPoint(x: 0, y: 0)
            gradient.endPoint = CGPoint(x: 1, y: 1)
            layer.insertSublayer(gradient, at: 0)
            let symbol = UIImage(systemName: "house.fill",
                                 withConfiguration: UIImage.SymbolConfiguration(
                                    pointSize: iconSize * 0.42, weight: .semibold))?
                .withRenderingMode(.alwaysTemplate)
            setImage(symbol, for: .normal)
            tintColor = .white
            imageView?.contentMode = .center
        }
        accessibilityLabel = L10n.text("隐藏所有窗口并回到 LiveContainer",
                                      "Hide all windows and return to LiveContainer")
        accessibilityHint = L10n.text("隐藏所有多任务窗口，回到 LiveContainer 主界面",
                                     "Minimizes every multitask window and returns to LiveContainer")
        addTarget(self, action: #selector(didTap), for: .touchUpInside)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        gradient.frame = bounds
        imageView?.frame = bounds
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.userInterfaceStyle != traitCollection.userInterfaceStyle {
            applyIcon()
        }
    }

    private func applyIcon() {
        let image = traitCollection.userInterfaceStyle == .dark
            ? (darkIcon ?? lightIcon) : (lightIcon ?? darkIcon)
        guard let image else { return }
        setImage(image, for: .normal)
        imageView?.contentMode = .scaleAspectFill
    }

    @objc private func didTap() {
        onActivate?()
    }
}

final class DockItemView: UIButton {
    let entry: DockEntry
    let iconSize: CGFloat
    let side: DockSide
    var onActivate: ((DockEntry) -> Void)?
    var menuBuilder: ((DockEntry) -> UIMenu)?
    var onMenuOpen: (() -> Void)?
    var onMenuClose: (() -> Void)?

    private let runningDot = UIView()

    init(entry: DockEntry, iconSize: CGFloat, side: DockSide) {
        self.entry = entry
        self.iconSize = iconSize
        self.side = side
        super.init(frame: .zero)

        translatesAutoresizingMaskIntoConstraints = false
        layer.cornerRadius = iconSize * 0.225
        layer.cornerCurve = .continuous
        // The running badge lives just outside the icon on the screen-edge
        // side, so the button itself must not clip its subviews.  Icons are
        // intentionally not stroked: even a hairline border reads as white
        // corners around the artwork on the dark glass panel.
        layer.masksToBounds = false
        contentHorizontalAlignment = .center
        contentVerticalAlignment = .center
        if let icon = entry.icon(for: traitCollection) {
            setImage(icon, for: .normal)
            imageView?.contentMode = .scaleAspectFill
        } else {
            // A cheap, consistent placeholder for apps whose icon could
            // not be generated from the host bundle.
            let symbol = UIImage(systemName: "app.dashed")?
                .withRenderingMode(.alwaysTemplate)
            setImage(symbol, for: .normal)
            imageView?.contentMode = .scaleAspectFit
        }
        imageView?.layer.cornerRadius = iconSize * 0.225
        imageView?.layer.cornerCurve = .continuous
        imageView?.layer.masksToBounds = true
        accessibilityLabel = entry.title
        accessibilityIdentifier = "lcdock.item." + entry.id

        runningDot.isUserInteractionEnabled = false
        runningDot.layer.cornerRadius = 3
        runningDot.layer.shadowColor = UIColor.black.cgColor
        runningDot.layer.shadowOpacity = 0.5
        runningDot.layer.shadowRadius = 2
        runningDot.layer.shadowOffset = CGSize(width: 0, height: 1)
        runningDot.isHidden = !entry.isRunning
        addSubview(runningDot)
        applyAppearance()

        addTarget(self, action: #selector(didTap), for: .touchUpInside)
        addInteraction(UIContextMenuInteraction(delegate: self))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        imageView?.frame = bounds
        if entry.isRunning {
            let size: CGFloat = 6
            // macOS-dock style: a dot just outside the edge-side of the
            // icon, vertically centered with it.  Left docks show it on
            // the left of the tile; right docks on the right.
            let x: CGFloat = side == .left ? -size - 2 : bounds.width + 2
            runningDot.frame = CGRect(x: x, y: (bounds.height - size) / 2,
                                      width: size, height: size)
        }
        applyAppearance()
    }

    private func applyAppearance() {
        backgroundColor = DockAppearance.itemBackground
        tintColor = DockAppearance.itemSymbol
        runningDot.backgroundColor = entry.isHidden ? .systemOrange : DockAppearance.runningBadge
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.userInterfaceStyle != traitCollection.userInterfaceStyle,
           let image = entry.icon(for: traitCollection) {
            setImage(image, for: .normal)
            imageView?.contentMode = .scaleAspectFill
        }
        applyAppearance()
    }

    @objc private func didTap() {
        onActivate?(entry)
    }

    override func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                         configurationForMenuAtLocation location: CGPoint)
        -> UIContextMenuConfiguration? {
        UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            guard let self else { return UIMenu(children: []) }
            return self.menuBuilder?(self.entry) ?? UIMenu(children: [])
        }
    }

    override func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                         willDisplayMenuFor configuration: UIContextMenuConfiguration,
                                         animator: UIContextMenuInteractionAnimating?) {
        onMenuOpen?()
    }

    override func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                         willEndFor configuration: UIContextMenuConfiguration,
                                         animator: UIContextMenuInteractionAnimating?) {
        onMenuClose?()
    }
}
