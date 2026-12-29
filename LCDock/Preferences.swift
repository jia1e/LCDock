import Foundation
import Combine

struct PinnedApp: Codable, Hashable, Identifiable {
    /// `LCAppInfo.relativeBundlePath` (normally "Foo.app").  Also the
    /// value expected in LC's `livecontainer-launch?bundle-name=` URL.
    var relativeBundlePath: String
    var displayName: String
    var bundleIdentifier: String
    var isShared: Bool
    /// The container LC had selected when the pin was made.  Optional:
    /// the launch URL may omit it and let LC use its current selection.
    var container: String?

    var id: String { relativeBundlePath }
}

enum DockSide: String, Codable {
    case left
    case right
}

/// Persistent state owned by LCDock.  Kept in the host's standard
/// defaults under a private prefix; no LiveContainer settings are
/// repurposed except the two chrome workarounds documented separately.
final class DockPreferences: ObservableObject {
    static let shared = DockPreferences()

    @Published var pinned: [PinnedApp] { didSet { savePinned() } }
    @Published var side: DockSide { didSet { defaults.set(side.rawValue, forKey: K.side) } }
    @Published var handleYRatio: Double { didSet { defaults.set(handleYRatio, forKey: K.handleY) } }
    @Published var iconSize: Double { didSet { defaults.set(iconSize, forKey: K.iconSize) } }
    /// Fraction of the usable screen height the open dock may occupy.
    @Published var maxHeightRatio: Double { didSet { defaults.set(maxHeightRatio, forKey: K.maxHeight) } }
    @Published var autoHideDelay: Double { didSet { defaults.set(autoHideDelay, forKey: K.autoHide) } }
    @Published var enabled: Bool { didSet { defaults.set(enabled, forKey: K.enabled) } }

    private let defaults = UserDefaults.standard

    private enum K {
        static let prefix = "LCDock."
        static let pinned = prefix + "pinned"
        static let side = prefix + "side"
        static let handleY = prefix + "handleYRatio"
        static let iconSize = prefix + "iconSize"
        static let maxHeight = prefix + "maxHeightRatio"
        static let autoHide = prefix + "autoHideDelay"
        static let enabled = prefix + "enabled"
    }

    private init() {
        if let data = defaults.data(forKey: K.pinned),
           let apps = try? JSONDecoder().decode([PinnedApp].self, from: data) {
            pinned = apps
        } else {
            pinned = []
        }
        side = DockSide(rawValue: defaults.string(forKey: K.side) ?? "") ?? .right
        handleYRatio = defaults.object(forKey: K.handleY) as? Double ?? 0.5
        iconSize = defaults.object(forKey: K.iconSize) as? Double ?? 52
        maxHeightRatio = defaults.object(forKey: K.maxHeight) as? Double ?? 0.66
        autoHideDelay = defaults.object(forKey: K.autoHide) as? Double ?? 2.8
        enabled = defaults.object(forKey: K.enabled) as? Bool ?? true
    }

    private func savePinned() {
        if let data = try? JSONEncoder().encode(pinned) {
            defaults.set(data, forKey: K.pinned)
        }
    }

    var clampedIconSize: CGFloat { CGFloat(min(76, max(30, iconSize))) }
    var clampedMaxHeightRatio: Double { min(0.88, max(0.25, maxHeightRatio)) }
    var clampedAutoHideDelay: TimeInterval { min(10, max(0.8, autoHideDelay)) }

    func addPin(_ app: PinnedApp) {
        guard !pinned.contains(where: { $0.id == app.id }) else { return }
        pinned.append(app)
    }

    func removePin(_ app: PinnedApp) {
        pinned.removeAll { $0.id == app.id }
    }

    func movePin(from: IndexSet, to: Int) {
        var copy = pinned
        copy.move(fromOffsets: from, toOffset: to)
        pinned = copy
    }
}
