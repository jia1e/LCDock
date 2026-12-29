import UIKit

/// Overlay window that never steals key-window status from the host.
/// A tap on the edge capsule or dock item must not resign the host's
/// keyboard / first responder.
final class DockOverlayWindow: UIWindow {
    override var canBecomeKey: Bool { false }

    /// The window is full-screen so both the handle and the panel live in
    /// the same layer.  If no subview takes the touch (e.g. collapsed and
    /// outside the handle), pass it through to the host app.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        if hit === self || hit === rootViewController?.view { return nil }
        return hit
    }
}
