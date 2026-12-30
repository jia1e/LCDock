import CoreGraphics

/// Numeric state and transitions for the finger-tracked drawer.
///
/// UIKit animation and view lookup stay in DockCoordinator; this pure value
/// type owns the progress/rubber-band state so its release thresholds and
/// clamping can be reasoned about (and tested) without a device.
struct DockDrawerState {
    private(set) var progress: CGFloat = 0
    private(set) var elastic: CGFloat = 0
    private(set) var isPanning = false
    private(set) var isAnimating = false
    private var panStartProgress: CGFloat = 0

    var isBusy: Bool { isPanning || isAnimating }

    /// Clear the visible drawer position.  Ownership flags are left to the
    /// pan/animation transitions and callers that already guarded on isBusy.
    mutating func resetPosition() {
        progress = 0
        elastic = 0
    }

    mutating func beginPan() {
        isPanning = true
        panStartProgress = progress
    }

    mutating func updatePan(totalInward: CGFloat, travel: CGFloat) {
        let raw = panStartProgress + totalInward / max(1, travel)
        if raw <= 0 {
            progress = 0
            elastic = 0
        } else if raw <= 1 {
            progress = raw
            elastic = 0
        } else {
            progress = 1
            elastic = DockGeometry.rubberBandOffset((raw - 1) * travel)
        }
    }

    /// Decide whether a released pan should settle at open (1) or closed (0).
    func targetAfterRelease(inwardVelocity: CGFloat) -> CGFloat {
        if elastic > 0.5 || (inwardVelocity > 350 && progress > 0.15) {
            return 1
        }
        if inwardVelocity < -350 && progress < 0.85 {
            return 0
        }
        return progress >= 0.5 ? 1 : 0
    }

    mutating func endPan() { isPanning = false }

    mutating func beginAnimation(to target: CGFloat) {
        isAnimating = true
        progress = target
        elastic = 0
    }

    mutating func finishAnimation(at target: CGFloat) {
        isAnimating = false
        if target <= 0.0001 {
            progress = 0
            elastic = 0
        }
    }
}
