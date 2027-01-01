import QuartzCore
import UIKit

/// Keeps two pieces of host window chrome in sync without changing LC:
///
/// * The host stores `secondarySystemBackgroundColor.CGColor` only once, so
///   its border keeps the light/dark color from when the window was created.
///   We re-resolve that dynamic color whenever the view's interface style
///   changes.
/// * LiveContainer has no per-window shadow.  Its window root clips to rounded
///   corners, so a shadow cannot live on that layer directly.  We mirror each
///   decorated window with a non-interactive layer just below the window and
///   give the frontmost visible window the larger, focused shadow.
/// * A passive gesture recognizer on the window host raises a background
///   window when a touch reaches any visible part of it, even when the app's
///   own view hierarchy consumes the touch.
///
/// All modifications stay inside LiveContainer's runtime view hierarchy.  No
/// host source is changed.
final class WindowChromeAppearance: NSObject {
    static let shared = WindowChromeAppearance()

    /// The shadow states from macOS: the frontmost visible window has the
    /// larger ambient shadow; other windows use a tighter one.
    private enum ShadowTier {
        case hidden
        case unfocused
        case focused
    }

    private struct ShadowSpec {
        let opacity: Float
        let radius: CGFloat
        let offset: CGSize
    }

    private static let focusedShadow = ShadowSpec(opacity: 0.30, radius: 24,
                                                  offset: CGSize(width: 0, height: 10))
    private static let unfocusedShadow = ShadowSpec(opacity: 0.15, radius: 10,
                                                    offset: CGSize(width: 0, height: 4))
    private static let shadowTransitionDuration: CFTimeInterval = 0.22

    private final class WindowRecord {
        let container = CALayer()
        let shadow = CALayer()
        var tier: ShadowTier = .hidden
        var lastStyle: UIUserInterfaceStyle
        var lastShadowSize: CGSize = .zero
        var lastShadowRadius: CGFloat = -1

        init(window: UIView) {
            self.lastStyle = window.traitCollection.userInterfaceStyle

            container.name = "com.zhang.lcdock.window-shadow-container"
            container.masksToBounds = false
            shadow.name = "com.zhang.lcdock.window-shadow"
            shadow.shadowColor = UIColor.black.cgColor
            shadow.shadowOpacity = 0
            shadow.shadowRadius = 0
            shadow.shadowOffset = .zero
            container.addSublayer(shadow)

            WindowChromeAppearance.applyBorderColor(to: window)
            if #available(iOS 17.0, *) {
                // The registration lives as long as the host view; Apple
                // explicitly allows ignoring the returned token.  All host
                // window work runs on the main thread (see attach below).
                _ = MainActor.assumeIsolated {
                    window.registerForTraitChanges([UITraitUserInterfaceStyle.self]) {
                        [weak window] (view: UIView, _: UITraitCollection) in
                        guard let window else { return }
                        WindowChromeAppearance.applyBorderColor(to: window)
                    }
                }
            }
        }
    }

    /// A passive touch observer installed on `windowHostingView`.
    ///
    /// The host's own `DecoratedAppSceneViewController.touchesBegan` only sees
    /// touches that are not consumed by the app's view hierarchy (there is a
    /// FIXME about this in LiveContainer).  Recognizers are delivered every
    /// touch regardless of whether a descendant consumes it.  This recognizer
    /// reports the touch and fails immediately, leaving the original hit view
    /// and all app gestures untouched.
    private final class WindowRaiseTouchObserver: UIGestureRecognizer {
        var onTouchBegan: ((UIView) -> Void)?

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            super.touchesBegan(touches, with: event)
            if let view = touches.first?.view {
                onTouchBegan?(view)
            }
            state = .failed
        }
    }

    private final class DisplayLinkProxy: NSObject {
        weak var owner: WindowChromeAppearance?

        @objc func displayLinkDidFire(_ link: CADisplayLink) {
            owner?.displayLinkDidFire()
        }
    }

    private weak var hostView: UIView?
    private var records: [ObjectIdentifier: WindowRecord] = [:]
    private var displayLink: CADisplayLink?
    private var raiseTouchObserver: WindowRaiseTouchObserver?
    private let linkProxy = DisplayLinkProxy()
    private var isForeground: Bool

    private override init() {
        isForeground = UIApplication.shared.applicationState == .active
        super.init()
        linkProxy.owner = self
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(applicationDidBecomeActive),
                           name: UIApplication.didBecomeActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(applicationWillResignActive),
                           name: UIApplication.willResignActiveNotification, object: nil)
    }

    // MARK: - Attaching to the host

    /// Install or update the host window collection.  Called from
    /// `WindowChrome.enforce` whenever a decorated window exists or changes.
    func attach(to host: UIView) {
        assert(Thread.isMainThread)
        if hostView !== host {
            removeAllRecords()
            hostView = host
            installRaiseTouchObserver(on: host)
        }
        refresh()
    }

    /// Raise the decorated window that owns a touched subview.  Runs at touch
    /// down, before the app's own gesture recognizers act, so tapping a visible
    /// part of a background window focuses it without requiring a hit outside
    /// the app's content.
    private func installRaiseTouchObserver(on host: UIView) {
        if let old = raiseTouchObserver {
            old.view?.removeGestureRecognizer(old)
        }
        let observer = WindowRaiseTouchObserver(target: nil, action: nil)
        observer.cancelsTouchesInView = false
        observer.delaysTouchesBegan = false
        observer.delaysTouchesEnded = false
        observer.onTouchBegan = { [weak self] hitView in
            self?.raiseWindow(containing: hitView)
        }
        host.addGestureRecognizer(observer)
        raiseTouchObserver = observer
    }

    private func raiseWindow(containing hitView: UIView) {
        guard let host = hostView, hitView !== host else { return }

        var candidate: UIView? = hitView
        while let view = candidate, view !== host {
            if view.superview === host {
                guard WindowChrome.controller(of: view) != nil else { return }
                if host.subviews.last !== view {
                    host.bringSubviewToFront(view)
                    refresh()
                }
                return
            }
            candidate = view.superview
        }
    }

    /// Reconcile immediately (used after adding a window and on app activation).
    private func refresh() {
        guard isForeground else { return }
        displayLink?.isPaused = false
        synchronize()
        if records.isEmpty {
            stopDisplayLink()
        } else {
            startDisplayLinkIfNeeded()
        }
    }

    private func startDisplayLinkIfNeeded() {
        guard displayLink == nil, isForeground, hostView != nil else { return }
        let link = CADisplayLink(target: linkProxy, selector: #selector(DisplayLinkProxy.displayLinkDidFire(_:)))
        if #available(iOS 15.0, *) {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        }
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    @objc private func applicationDidBecomeActive() {
        isForeground = true
        displayLink?.isPaused = false
        refresh()
    }

    @objc private func applicationWillResignActive() {
        isForeground = false
        displayLink?.isPaused = true
    }

    @objc private func displayLinkDidFire() {
        // refresh (rather than synchronize) also stops the link as soon as
        // the last window has left the host hierarchy.
        refresh()
    }

    // MARK: - Synchronization

    private func synchronize() {
        assert(Thread.isMainThread)
        guard let host = hostView else {
            removeAllRecords()
            stopDisplayLink()
            return
        }

        let windows: [(view: UIView, controller: NSObject)] = host.subviews.compactMap { view in
            guard let controller = WindowChrome.controller(of: view),
                  controller.responds(to: NSSelectorFromString("isMaximized"))
            else { return nil }
            return (view, controller)
        }

        // LiveContainer orders windows back-to-front in host.subviews and
        // uses the last subview as its frontmost anchor for status-bar
        // forwarding.  The focused window is the topmost *visible* window;
        // a maximized window can own focus but never draws a shadow.
        let visible = windows.filter { $0.view.isHidden == false && $0.view.alpha >= 0.05 }
        let focusedView = visible.last?.view
        var activeIDs = Set<ObjectIdentifier>()

        for (view, controller) in windows {
            let id = ObjectIdentifier(view)
            activeIDs.insert(id)
            let record = records[id] ?? makeRecord(for: view)
            synchronizeBorder(record, for: view)
            synchronizeGeometry(record, window: view, host: host)
            synchronizeShadow(record, window: view, controller: controller,
                              isFocused: view === focusedView)
        }

        let removedIDs = records.keys.filter { !activeIDs.contains($0) }
        for id in removedIDs {
            records[id]?.container.removeFromSuperlayer()
            records.removeValue(forKey: id)
        }
    }

    private func makeRecord(for view: UIView) -> WindowRecord {
        let record = WindowRecord(window: view)
        records[ObjectIdentifier(view)] = record
        return record
    }

    private func removeAllRecords() {
        for record in records.values {
            record.container.removeFromSuperlayer()
        }
        records.removeAll()
    }

    /// `secondarySystemBackgroundColor.CGColor` is a snapshot, not a dynamic
    /// color.  Resolve it again whenever this view's interface style changes.
    /// The trait-change registration above handles iOS 17+; this check also
    /// covers iOS 16 and rechecks after a view re-enters the hierarchy.
    private func synchronizeBorder(_ record: WindowRecord, for view: UIView) {
        let style = view.traitCollection.userInterfaceStyle
        guard record.lastStyle != style else { return }
        record.lastStyle = style
        Self.applyBorderColor(to: view)
    }

    /// Resolve the dynamic host color against this specific window's traits.
    private static func applyBorderColor(to view: UIView) {
        view.layer.borderColor = UIColor.secondarySystemBackground
            .resolvedColor(with: view.traitCollection).cgColor
    }

    private func synchronizeGeometry(_ record: WindowRecord, window: UIView, host: UIView) {
        // Use the presentation layer while LC animates a window, so the shadow
        // follows the frame/scale/alpha every display frame instead of jumping
        // to the final model value.
        let source = window.layer.presentation() ?? window.layer
        let bounds = source.bounds
        let radius = max(0, min(window.layer.cornerRadius, min(bounds.width, bounds.height) / 2))

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        record.container.isHidden = window.isHidden
        record.container.anchorPoint = source.anchorPoint
        record.container.bounds = bounds
        record.container.position = source.position
        record.container.transform = source.transform
        record.container.opacity = source.opacity
        record.shadow.frame = CGRect(origin: .zero, size: bounds.size)
        if record.lastShadowSize != bounds.size || record.lastShadowRadius != radius {
            record.lastShadowSize = bounds.size
            record.lastShadowRadius = radius
            record.shadow.shadowPath = UIBezierPath(roundedRect: CGRect(origin: .zero, size: bounds.size),
                                                    cornerRadius: radius).cgPath
        }
        CATransaction.commit()

        ensureShadowOrder(record, window: window, host: host)
    }

    /// A shadow must sit directly below its own window layer.  That lets the
    /// focused window cast its larger shadow over the windows behind it, and
    /// keeps the shadow intact when the host brings another window forward.
    private func ensureShadowOrder(_ record: WindowRecord, window: UIView, host: UIView) {
        let hostLayer = host.layer
        guard let layers = hostLayer.sublayers,
              let index = layers.firstIndex(where: { $0 === window.layer })
        else { return }
        if index > 0, layers[index - 1] === record.container { return }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        hostLayer.insertSublayer(record.container, below: window.layer)
        CATransaction.commit()
    }

    private func synchronizeShadow(_ record: WindowRecord, window: UIView, controller: NSObject,
                                   isFocused: Bool) {
        let isMaximized = Runtime.bool(controller, "isMaximized")
        let isVisible = !window.isHidden && window.alpha >= 0.05
        let tier: ShadowTier
        if !isVisible || isMaximized {
            tier = .hidden
        } else if isFocused {
            tier = .focused
        } else {
            tier = .unfocused
        }
        guard tier != record.tier else { return }
        record.tier = tier

        let spec: ShadowSpec
        switch tier {
        case .focused: spec = Self.focusedShadow
        case .unfocused: spec = Self.unfocusedShadow
        case .hidden: spec = Self.unfocusedShadow
        }
        let opacity: Float = tier == .hidden ? 0 : spec.opacity

        CATransaction.begin()
        CATransaction.setAnimationDuration(Self.shadowTransitionDuration)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut))
        record.shadow.shadowOpacity = opacity
        record.shadow.shadowRadius = spec.radius
        record.shadow.shadowOffset = spec.offset
        CATransaction.commit()
    }
}
