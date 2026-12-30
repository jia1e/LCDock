import UIKit

/// Pure layout math for the edge handle and dock panel.
///
/// Keeping this free of scene/controller objects makes the safe-area,
/// rotation and drawer-position calculations easier to reason about and
/// test.  Inputs are the active scene's bounds, its host-window safe-area
/// insets and the current drawer state.
struct DockGeometry {
    let bounds: CGRect
    let safe: UIEdgeInsets

    private var handleVerticalLimits: (minCenter: CGFloat, maxCenter: CGFloat) {
        let size = DockHandleMetrics.windowSize
        let inset = DockHandleMetrics.verticalInset
        let minCenter = safe.top + inset + size.height / 2
        let maxCenter = max(minCenter, bounds.height - safe.bottom - inset - size.height / 2)
        return (minCenter, maxCenter)
    }

    /// Frame of the small handle window.  `panelWidth` is the open dock's
    /// content width; the same travel (panel width + edge gap) moves both.
    func handleFrame(side: DockSide, ratio: Double, progress: CGFloat = 0,
                     elastic: CGFloat = 0, panelWidth: CGFloat) -> CGRect {
        let size = DockHandleMetrics.windowSize
        let limits = handleVerticalLimits
        let centerY = limits.minCenter
            + CGFloat(min(1, max(0, ratio))) * (limits.maxCenter - limits.minCenter)
        let leftBase = bounds.minX + safe.left
        let rightBase = bounds.maxX - safe.right - size.width
        let baseX = side == .left ? leftBase : rightBase
        let travel = max(0, progress) * (panelWidth + DockHandleMetrics.edgeGap)
            + max(0, elastic)
        return CGRect(x: side == .left ? baseX + travel : baseX - travel,
                      y: centerY - size.height / 2,
                      width: size.width, height: size.height)
    }

    /// Inverse of the handle's vertical mapping, storing the handle's center
    /// as a normalized `handleYRatio`.
    func handleRatio(forCenterY centerY: CGFloat) -> Double {
        let limits = handleVerticalLimits
        guard limits.maxCenter > limits.minCenter else { return 0.5 }
        return Double(min(1, max(0, (centerY - limits.minCenter)
            / (limits.maxCenter - limits.minCenter))))
    }

    /// Clamp a dragged handle origin inside the safe-area/vertical-inset
    /// limits.  Used only during long-press repositioning.
    func clampedHandleOrigin(_ origin: CGPoint) -> CGPoint {
        let size = DockHandleMetrics.windowSize
        let limits = handleVerticalLimits
        let centerY = min(max(limits.minCenter, origin.y + size.height / 2), limits.maxCenter)
        let leftInset = bounds.minX + safe.left
        let rightInset = bounds.maxX - safe.right
        let x = min(max(origin.x, leftInset), max(leftInset, rightInset - size.width))
        return CGPoint(x: x, y: centerY - size.height / 2)
    }

    /// Frame of the sliding dock panel.  The dock is vertically centered on
    /// the handle and clamped inside 6pt from the vertical safe area; it is
    /// allowed to grow up to `maxHeightRatio` of the scene height and then scroll.
    func panelFrame(side: DockSide, progress: CGFloat, elastic: CGFloat,
                    width: CGFloat, contentHeight: CGFloat, maxHeightRatio: Double,
                    handleCenterY: CGFloat?) -> CGRect {
        let height = min(contentHeight,
                         max(120, bounds.height * CGFloat(maxHeightRatio)))
        let centerY = handleCenterY ?? bounds.height / 2
        var y = centerY - height / 2
        y = min(max(y, safe.top + 6),
                max(safe.top + 6, bounds.height - safe.bottom - height - 6))
        let travel = progress * (width + DockHandleMetrics.edgeGap)
        let x: CGFloat
        if side == .left {
            x = bounds.minX + safe.left - width + travel + elastic
        } else {
            x = bounds.maxX - safe.right - travel - elastic
        }
        return CGRect(x: x, y: y, width: width, height: height)
    }

    /// Resistance after the dock is fully open: 35pt is the asymptotic
    /// extra inward travel.
    static func rubberBandOffset(_ distance: CGFloat) -> CGFloat {
        let d = max(0, distance)
        return 35 * (1 - 1 / (1 + d / 75))
    }
}
