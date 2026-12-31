import SwiftUI
import UIKit

struct DockSettingsView: View {
    @ObservedObject private var prefs = DockPreferences.shared
    @State private var navigationController: UINavigationController?
    @State private var showAppListFallback = false

    private var iconSizeValue: String {
        prefs.iconSize.formatted(.number.precision(.fractionLength(0)))
    }

    private var maxHeightValue: String {
        prefs.maxHeightRatio.formatted(.percent.precision(.fractionLength(0)))
    }

    private var autoHideValue: String {
        Measurement(value: prefs.autoHideDelay, unit: UnitDuration.seconds)
            .formatted(.measurement(width: .narrow,
                                    numberFormatStyle: .number.precision(.fractionLength(1))))
    }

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
                DockSliderRow(title: L10n.string(.settingsIconSize),
                              valueText: iconSizeValue,
                              value: $prefs.iconSize, in: 30...76, step: 1)
                DockSliderRow(title: L10n.string(.settingsMaxHeight),
                              valueText: maxHeightValue,
                              value: $prefs.maxHeightRatio, in: 0.25...0.88, step: 0.01)
                DockSliderRow(title: L10n.string(.settingsAutoHide),
                              valueText: autoHideValue,
                              value: $prefs.autoHideDelay, in: 0.8...10, step: 0.1)
            } header: {
                Text(L10n.string(.settingsAppearance))
            }

            // The App list lives on its own page, entered at the same
            // settings level as the appearance controls above.
            Section {
                Button {
                    openAppList()
                } label: {
                    HStack(spacing: 12) {
                        Text(L10n.string(.commonApp))
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .foregroundStyle(.primary)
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
                        Text(L10n.string(.settingsRepository))
                        Spacer()
                        Text(DockInfo.repositoryName)
                            .foregroundStyle(.secondary)
                        Image(systemName: "arrow.up.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.primary)
                Link(destination: DockInfo.licenseURL) {
                    HStack(spacing: 12) {
                        Text(L10n.string(.settingsLicense))
                        Spacer()
                        Text("AGPL-3.0")
                            .foregroundStyle(.secondary)
                        Image(systemName: "arrow.up.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.primary)
            } header: {
                Text(L10n.string(.settingsAbout))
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

/// A settings slider whose label and value share the first line; the
/// slider gets the full row width on the second line.  The track width is
/// therefore independent of the localized label and value lengths.
private struct DockSliderRow: View {
    let title: String
    let valueText: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double

    init(title: String, valueText: String, value: Binding<Double>,
         in range: ClosedRange<Double>, step: Double) {
        self.title = title
        self.valueText = valueText
        self._value = value
        self.range = range
        self.step = step
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title)
                Spacer(minLength: 8)
                Text(valueText)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .accessibilityHidden(true)

            Slider(value: $value, in: range, step: step)
                .accessibilityLabel(Text(title))
                .accessibilityValue(Text(valueText))
        }
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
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
