import UIKit

/// Adaptive colors for the glass surfaces.  The blur material already
/// follows the system appearance, but the white-only strokes and tile
/// fills disappeared on a light background.  Light mode uses a restrained
/// ink tint; dark mode keeps the lighter, more glassy treatment.
enum DockAppearance {
    private static func adaptive(light: UIColor, dark: UIColor) -> UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark ? dark : light
        }
    }

    static let handleBorder = adaptive(
        light: UIColor(white: 0.08, alpha: 0.36),
        dark: UIColor(white: 1, alpha: 0.50))
    static let handleFill = adaptive(
        light: UIColor(white: 0.08, alpha: 0.09),
        dark: UIColor(white: 1, alpha: 0.05))

    static let panelBorder = adaptive(
        light: UIColor(white: 0.06, alpha: 0.18),
        dark: UIColor(white: 1, alpha: 0.32))
    static let panelFill = adaptive(
        light: UIColor(white: 0.06, alpha: 0.05),
        dark: UIColor(white: 1, alpha: 0.04))
    static let separator = adaptive(
        light: UIColor(white: 0.06, alpha: 0.22),
        dark: UIColor(white: 1, alpha: 0.26))

    static let itemBorder = adaptive(
        light: UIColor(white: 0.05, alpha: 0.16),
        dark: UIColor(white: 1, alpha: 0.18))
    static let itemBackground = adaptive(
        light: UIColor(white: 0.05, alpha: 0.09),
        dark: UIColor(white: 0.24, alpha: 0.55))
    static let itemSymbol = adaptive(
        light: UIColor(white: 0.10, alpha: 0.58),
        dark: UIColor(white: 1, alpha: 0.65))
    static let runningBadge = adaptive(
        light: UIColor(white: 0.08, alpha: 0.78),
        dark: UIColor(white: 1, alpha: 0.95))

    static let homeBorder = adaptive(
        light: UIColor(white: 0.05, alpha: 0.15),
        dark: UIColor(white: 1, alpha: 0.22))
}
