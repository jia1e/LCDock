import SwiftUI
import UIKit

/// The App settings page: pinned apps on top, everything else below.
/// This mirrors the grouped "Included Apps / More Apps" editor pattern:
/// all rows have an explicit add/remove control and the pinned block has
/// native SwiftUI drag handles for reordering.
struct DockAppListView: View {
    /// Only the fallback modal presentation needs its own dismiss button;
    /// the normal path is pushed onto LC's existing navigation stack and
    /// gets the system back button.
    let showsCustomBackButton: Bool

    @ObservedObject private var prefs = DockPreferences.shared
    @ObservedObject private var catalog = AppCatalog.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    /// Keep the reorder handles visible, as in the CarPlay App editor.
    @State private var editMode: EditMode = .active
    @State private var showClearConfirmation = false

    init(showsCustomBackButton: Bool = false) {
        self.showsCustomBackButton = showsCustomBackButton
    }

    private var pinned: [PinnedApp] { prefs.pinned }

    private var pinnedIDs: Set<String> {
        Set(prefs.pinned.map(\.id))
    }

    /// "更多 App" means installed apps that are not pinned yet.  The host
    /// LiveContainer entry is the permanently fixed Home icon, not an app
    /// that belongs in either editable list.
    private var moreApps: [InstalledApp] {
        catalog.apps.filter { !pinnedIDs.contains($0.id) && !isLiveContainerApp($0) }
    }

    var body: some View {
        List {
            Section {
                if pinned.isEmpty {
                    Text(L10n.string(.appListEmptyPinned))
                        .foregroundStyle(.secondary)
                }
                ForEach(Array(pinned.enumerated()), id: \.element.id) { _, pin in
                    pinnedRow(pin)
                }
                .onMove { source, destination in
                    prefs.movePin(from: source, to: destination)
                }
            } header: {
                Text(L10n.string(.appListPinnedTitle))
            }

            Section {
                if moreApps.isEmpty {
                    Text(catalog.apps.isEmpty
                         ? L10n.string(.appListEmpty)
                         : L10n.string(.appListAllPinned))
                        .foregroundStyle(.secondary)
                }
                ForEach(moreApps) { app in
                    moreRow(app)
                }
            } header: {
                Text(L10n.string(.appListMoreTitle))
            }
        }
        .listStyle(.insetGrouped)
        .environment(\.editMode, $editMode)
        .navigationTitle(Text(L10n.string(.commonApp)))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsCustomBackButton {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 15, weight: .semibold))
                            .frame(width: 32, height: 32)
                            .background(.thinMaterial, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L10n.string(.commonBack))
                }
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    showClearConfirmation = true
                } label: {
                    Text(L10n.string(.commonClear))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(pinned.isEmpty ? Color.secondary : Color.red)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(.thinMaterial, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(pinned.isEmpty)
                .accessibilityLabel(L10n.string(.appListClearAccessibilityLabel))
            }
        }
        .onAppear {
            catalog.reload()
        }
        .alert(L10n.string(.appListClearConfirmTitle),
               isPresented: $showClearConfirmation) {
            Button(L10n.string(.commonClear), role: .destructive) {
                withAnimation {
                    prefs.pinned = []
                }
            }
            Button(L10n.string(.commonCancel), role: .cancel) {}
        } message: {
            Text(L10n.string(.appListClearConfirmMessage))
        }
    }

    // MARK: - Rows

    @ViewBuilder
    private func pinnedRow(_ pin: PinnedApp) -> some View {
        HStack(spacing: 10) {
            circleAction(symbol: "minus", color: .red,
                         label: L10n.string(.commonRemove)) {
                withAnimation { prefs.removePin(pin) }
            }
            let app = catalog.app(matching: pin)
            appIcon(app.flatMap(icon(for:)))
            Text(app?.displayName ?? pin.fallbackTitle)
                .lineLimit(1)
            Spacer(minLength: 4)
        }
    }

    @ViewBuilder
    private func moreRow(_ app: InstalledApp) -> some View {
        HStack(spacing: 10) {
            circleAction(symbol: "plus", color: .green,
                         label: L10n.string(.commonAdd)) {
                withAnimation {
                    prefs.addPin(PinnedApp(relativeBundlePath: app.relativeBundlePath,
                                           isShared: app.isShared))
                }
            }
            appIcon(icon(for: app))
            Text(app.displayName)
                .lineLimit(1)
        }
    }

    private func circleAction(symbol: String, color: Color, label: String,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack {
                Circle().fill(color)
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 22, height: 22)
            .padding(4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    @ViewBuilder
    private func appIcon(_ image: UIImage?) -> some View {
        if let image {
            Image(uiImage: image)
                .resizable()
                .interpolation(.high)
                .frame(width: 30, height: 30)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        } else {
            Image(systemName: "app.dashed")
                .frame(width: 30, height: 30)
                .foregroundStyle(.secondary)
        }
    }

    private func icon(for app: InstalledApp) -> UIImage? {
        app.icon(for: UITraitCollection(userInterfaceStyle: colorScheme == .dark ? .dark : .light))
    }

    // MARK: - Host app filtering

    private func isLiveContainerApp(_ app: InstalledApp) -> Bool {
        isHostApp(bundleIdentifier: app.bundleIdentifier,
                  relativeBundlePath: app.relativeBundlePath)
    }

    private func isHostApp(bundleIdentifier: String, relativeBundlePath: String) -> Bool {
        if relativeBundlePath.caseInsensitiveCompare("LiveContainer.app") == .orderedSame {
            return true
        }
        if let host = Bundle.main.bundleIdentifier, !host.isEmpty,
           bundleIdentifier.caseInsensitiveCompare(host) == .orderedSame {
            return true
        }
        return false
    }
}
