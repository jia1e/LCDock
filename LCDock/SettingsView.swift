import SwiftUI
import UIKit

struct DockSettingsView: View {
    @ObservedObject private var prefs = DockPreferences.shared
    @State private var showAppList = false

    var body: some View {
        Form {
            Section {
                Toggle(L10n.text("启用 LCDock", "Enable LCDock"), isOn: $prefs.enabled)
                Picker(L10n.text("停靠边缘", "Edge"), selection: $prefs.side) {
                    Text(L10n.text("左", "Left")).tag(DockSide.left)
                    Text(L10n.text("右", "Right")).tag(DockSide.right)
                }
                .pickerStyle(.segmented)
            } header: {
                Text(L10n.text("Dock", "Dock"))
            } footer: {
                Text(L10n.text("也可以长按边缘胶囊，把它拖到另一侧；上下位置会自动保存。",
                               "You can also long-press the edge capsule to drag it up/down or to the other edge."))
            }

            Section {
                HStack {
                    Text(L10n.text("图标大小", "Icon size"))
                    Slider(value: $prefs.iconSize, in: 30...76, step: 1)
                    Text("\(Int(prefs.iconSize))")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 30, alignment: .trailing)
                }
                HStack {
                    Text(L10n.text("最大高度", "Max height"))
                    Slider(value: $prefs.maxHeightRatio, in: 0.25...0.88, step: 0.01)
                    Text("\(Int(prefs.maxHeightRatio * 100))%")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .trailing)
                }
                HStack {
                    Text(L10n.text("自动收起", "Auto-hide"))
                    Slider(value: $prefs.autoHideDelay, in: 0.8...10, step: 0.1)
                    Text(String(format: "%.1fs", prefs.autoHideDelay))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .trailing)
                }
            } header: {
                Text(L10n.text("外观", "Appearance"))
            } footer: {
                Text(L10n.text("内容超过最大高度时，Dock 内部可以滚动。",
                               "When the icons exceed the maximum height, the dock scrolls."))
            }

            // The App list lives on its own page, entered at the same
            // settings level as the appearance controls above.
            Section {
                Button {
                    showAppList = true
                } label: {
                    HStack(spacing: 12) {
                        Label(L10n.text("App", "App"), systemImage: "square.grid.2x2")
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .foregroundStyle(.primary)
            } footer: {
                Text(L10n.text("管理固定的 App 和更多 App。",
                               "Manage pinned apps and more apps."))
            }
        }
        .navigationTitle("LCDock")
        .fullScreenCover(isPresented: $showAppList) {
            DockAppListView()
        }
    }
}
