import Foundation
import Combine

struct PinnedApp: Codable, Hashable, Identifiable {
    /// The app's folder name, as in LCAppInfo.relativeBundlePath.
    let relativeBundlePath: String
    /// Shared and private installations can have the same relative path.
    let isShared: Bool

    /// Stable pin identity.  It is not persisted directly; decoding the old
    /// v0.1.0 JSON (which also contained displayName/bundleIdentifier/container)
    /// still succeeds because unknown keys are ignored.
    var id: String { "\(isShared ? "shared" : "private"):\(relativeBundlePath)" }

    var fallbackTitle: String {
        (relativeBundlePath as NSString).deletingPathExtension
    }

    private enum CodingKeys: String, CodingKey {
        case relativeBundlePath
        case isShared
    }

    init(relativeBundlePath: String, isShared: Bool) {
        self.relativeBundlePath = relativeBundlePath
        self.isShared = isShared
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        relativeBundlePath = try container.decode(String.self, forKey: .relativeBundlePath)
        isShared = try container.decodeIfPresent(Bool.self, forKey: .isShared) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(relativeBundlePath, forKey: .relativeBundlePath)
        try container.encode(isShared, forKey: .isShared)
    }
}

enum DockSide: String, Codable {
    case left
    case right
}

/// Persistent state owned by LCDock.  Kept in UserDefaults.standard under a
/// private prefix; the host's own settings remain untouched.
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
