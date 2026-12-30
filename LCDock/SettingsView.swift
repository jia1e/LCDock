import SwiftUI
import UIKit

struct DockSettingsView: View {
    @ObservedObject private var prefs = DockPreferences.shared
    @State private var navigationController: UINavigationController?
    @State private var showAppListFallback = false

    var body: some View {
        Form {
            Section {
                Toggle(L10n.string(.settingsEnable), isOn: $prefs.enabled)
                Picker(L10n.string(.settingsEdge), selection: $prefs.side) {
                    Text(L10n.string(.settingsEdgeLeft)).tag(DockSide.left)
                    Text(L10n.string(.settingsEdgeRight)).tag(DockSide.right)
                }
                .pickerStyle(.segmented)
            } header: {
                Text(L10n.string(.commonDock))
            } footer: {
                Text(L10n.string(.settingsEdgeFooter))
            }

            Section {
                HStack {
                    Text(L10n.string(.settingsIconSize))
                    Slider(value: $prefs.iconSize, in: 30...76, step: 1)
                    Text("\(Int(prefs.iconSize))")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 30, alignment: .trailing)
                }
                HStack {
                    Text(L10n.string(.settingsMaxHeight))
                    Slider(value: $prefs.maxHeightRatio, in: 0.25...0.88, step: 0.01)
                    Text("\(Int(prefs.maxHeightRatio * 100))%")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .trailing)
                }
                HStack {
                    Text(L10n.string(.settingsAutoHide))
                    Slider(value: $prefs.autoHideDelay, in: 0.8...10, step: 0.1)
                    Text(String(format: "%.1fs", prefs.autoHideDelay))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .trailing)
                }
            } header: {
                Text(L10n.string(.settingsAppearance))
            } footer: {
                Text(L10n.string(.settingsAppearanceFooter))
            }

            // The App list lives on its own page, entered at the same
            // settings level as the appearance controls above.
            Section {
                Button {
                    openAppList()
                } label: {
                    HStack(spacing: 12) {
                        Label(L10n.string(.commonApp), systemImage: "square.grid.2x2")
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .foregroundStyle(.primary)
            } footer: {
                Text(L10n.string(.settingsAppFooter))
            }

            Section {
                HStack {
                    Text(L10n.string(.settingsVersion))
                    Spacer()
                    Text(DockInfo.version)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                Link(destination: DockInfo.repositoryURL) {
                    HStack(spacing: 12) {
                        Label(L10n.string(.settingsRepository),
                              systemImage: "chevron.left.forwardslash.chevron.right")
                        Spacer()
                        Text(DockInfo.repositoryName)
                            .foregroundStyle(.secondary)
                        Image(systemName: "arrow.up.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.primary)
                Link(destination: DockInfo.licenseURL) {
                    HStack(spacing: 12) {
                        Label(L10n.string(.settingsLicense), systemImage: "doc.text")
                        Spacer()
                        Text("AGPL-3.0")
                            .foregroundStyle(.secondary)
                        Image(systemName: "arrow.up.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.primary)
            } header: {
                Text(L10n.string(.settingsAbout))
            } footer: {
                Text(L10n.string(.settingsAboutFooter))
            }
        }
        .navigationTitle("LCDock")
        .background(DockNavigationControllerReader { controller in
            guard let controller else { return }
            if navigationController !== controller {
                navigationController = controller
            }
        })
        // Only used if the hosting navigation controller could not be
        // resolved at runtime; the normal path pushes onto that stack.
        .fullScreenCover(isPresented: $showAppListFallback) {
            NavigationStack {
                DockAppListView(showsCustomBackButton: true)
            }
        }
    }

    private func openAppList() {
        guard let navigationController else {
            NSLog("[LCDock] navigation controller unavailable; showing modal App list")
            showAppListFallback = true
            return
        }
        let host = UIHostingController(rootView: DockAppListView())
        host.title = "App"
        host.navigationItem.largeTitleDisplayMode = .never
        navigationController.pushViewController(host, animated: true)
    }
}

/// Finds the UIKit navigation controller that hosts LC's SwiftUI settings
/// stack.  A SwiftUI UIHostingController's root doesn't inherit the outer
/// SwiftUI navigation environment, so we use this instead of assuming a
/// NavigationLink inside the hosted page would push.
private struct DockNavigationControllerReader: UIViewControllerRepresentable {
    let onResolve: (UINavigationController?) -> Void

    func makeUIViewController(context: Context) -> ReaderController {
        let controller = ReaderController()
        controller.onResolve = onResolve
        DispatchQueue.main.async { controller.resolve() }
        return controller
    }

    func updateUIViewController(_ controller: ReaderController, context: Context) {
        controller.onResolve = onResolve
        DispatchQueue.main.async { controller.resolve() }
    }

    final class ReaderController: UIViewController {
        var onResolve: ((UINavigationController?) -> Void)?

        override func loadView() {
            let view = UIView(frame: .zero)
            view.backgroundColor = .clear
            view.isUserInteractionEnabled = false
            self.view = view
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            resolve()
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            resolve()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            resolve()
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            resolve()
        }

        func resolve() {
            guard let onResolve else { return }
            let controller = navigationController
            DispatchQueue.main.async { onResolve(controller) }
        }
    }
}
