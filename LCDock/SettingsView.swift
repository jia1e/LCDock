import SwiftUI
import UIKit

struct DockSettingsView: View {
    @ObservedObject private var prefs = DockPreferences.shared
    @ObservedObject private var catalog = AppCatalog.shared
    @State private var showAddSheet = false
    @State private var editMode: EditMode = .inactive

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

            Section {
                if prefs.pinned.isEmpty {
                    Text(L10n.text("还没有固定的 App", "No pinned apps yet"))
                        .foregroundStyle(.secondary)
                }
                ForEach(Array(prefs.pinned.enumerated()), id: \.element.id) { _, app in
                    HStack(spacing: 12) {
                        appIcon(for: app)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(app.displayName).lineLimit(1)
                            if !app.relativeBundlePath.isEmpty {
                                Text(app.relativeBundlePath)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 8)
                        if editMode != .active {
                            Button(role: .destructive) {
                                prefs.removePin(app)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel(L10n.text("删除", "Delete"))
                        }
                    }
                }
                .onMove { source, destination in
                    prefs.movePin(from: source, to: destination)
                }
                if editMode != .active {
                    Button {
                        catalog.reload()
                        showAddSheet = true
                    } label: {
                        Label(L10n.text("添加 App", "Add App"), systemImage: "plus.circle")
                    }
                }
            } header: {
                Text(L10n.text("固定的 App", "Pinned Apps"))
            } footer: {
                Text(L10n.text("点右上角“排序”后拖动右侧手柄调整顺序；顺序就是 Dock 中显示的顺序，运行中的固定 App 会保留原位置。",
                               "Tap Reorder, then drag the handles at the right to change the dock order. Running pinned apps keep their slot."))
            }
        }
        .navigationTitle("LCDock")
        .environment(\.editMode, $editMode)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                if !prefs.pinned.isEmpty {
                    Button(editMode == .active
                           ? L10n.text("完成", "Done")
                           : L10n.text("排序", "Reorder")) {
                        withAnimation {
                            editMode = editMode == .active ? .inactive : .active
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $showAddSheet) {
            NavigationView {
                AddPinView(catalog: catalog,
                           alreadyPinned: Set(prefs.pinned.map(\.id))) { app in
                    pin(app)
                }
            }
        }
        .onAppear(perform: reloadApps)
    }

    private func reloadApps() {
        catalog.reload()
    }

    private func pin(_ app: InstalledApp) {
        prefs.addPin(PinnedApp(relativeBundlePath: app.relativeBundlePath,
                               displayName: app.displayName,
                               bundleIdentifier: app.bundleIdentifier,
                               isShared: app.isShared,
                               container: app.dataUUID))
    }

    @ViewBuilder
    private func appIcon(for app: PinnedApp) -> some View {
        let image = AppCatalog.shared.app(relativeBundlePath: app.relativeBundlePath)?.icon
        if let image {
            Image(uiImage: image)
                .resizable()
                .frame(width: 36, height: 36)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        } else {
            Image(systemName: "app.dashed")
                .frame(width: 36, height: 36)
                .foregroundStyle(.secondary)
        }
    }
}

private struct AddPinView: View {
    @ObservedObject var catalog: AppCatalog
    let alreadyPinned: Set<String>
    let onPin: (InstalledApp) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var candidates: [InstalledApp] {
        catalog.apps.filter { !alreadyPinned.contains($0.id) }.filter {
            query.isEmpty
                || $0.displayName.localizedCaseInsensitiveContains(query)
                || $0.bundleIdentifier.localizedCaseInsensitiveContains(query)
                || $0.relativeBundlePath.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        List(candidates) { app in
            Button {
                onPin(app)
                dismiss()
            } label: {
                HStack(spacing: 12) {
                    if let icon = app.icon {
                        Image(uiImage: icon)
                            .resizable()
                            .frame(width: 40, height: 40)
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    } else {
                        Image(systemName: "app.dashed")
                            .frame(width: 40, height: 40)
                            .foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(app.displayName)
                            .foregroundStyle(.primary)
                        Text(app.bundleIdentifier.isEmpty
                             ? app.relativeBundlePath : app.bundleIdentifier)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Image(systemName: "plus.circle")
                        .foregroundStyle(.tint)
                }
            }
            .buttonStyle(.plain)
        }
        .searchable(text: $query, prompt: L10n.text("搜索 App", "Search Apps"))
        .navigationTitle(L10n.text("添加 App", "Add App"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { catalog.reload() }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(L10n.text("完成", "Done")) { dismiss() }
            }
        }
        .overlay {
            if candidates.isEmpty {
                VStack(spacing: 10) {
                    Text(!query.isEmpty
                         ? L10n.text("没有匹配的 App", "No matching apps")
                         : catalog.apps.isEmpty
                            ? L10n.text("没有找到可用的 App", "No apps found")
                            : L10n.text("所有 App 都已固定", "All apps are already pinned"))
                        .foregroundStyle(.secondary)
                    if catalog.apps.isEmpty {
                        Button(L10n.text("重新扫描", "Rescan")) {
                            catalog.reload()
                        }
                        if let reason = catalog.emptyReason {
                            Text(reason)
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .multilineTextAlignment(.center)
                        }
                    }
                }
            }
        }
    }
}
