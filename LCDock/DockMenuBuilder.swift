import UIKit

/// Builds the dock icon context menu.  The coordinator supplies the action
/// closures, so this type owns only menu structure and wording.
struct DockMenuBuilder {
    typealias Action = (DockEntry) -> Void

    let toggleFullscreen: Action
    let showWindow: Action
    let hideWindow: Action
    let togglePin: Action
    let openDataFolder: Action
    let quitWindow: Action
    let dismiss: () -> Void

    func menu(for entry: DockEntry) -> UIMenu {
        var sections: [UIMenuElement] = []
        let running = entry.running
        let hasWindowActions = running?.controller != nil

        if let running, let controller = running.controller {
            let maxed = Runtime.bool(controller, "isMaximized")
            let hidden = running.isHidden
            var windowActions: [UIMenuElement] = []

            windowActions.append(UIAction(
                title: maxed ? L10n.text("退出全屏", "Exit Fullscreen")
                             : L10n.text("全屏", "Fullscreen"),
                image: UIImage(systemName: maxed
                                ? "arrow.down.right.and.arrow.up.left"
                                : "arrow.up.left.and.arrow.down.right")) { _ in
                toggleFullscreen(entry)
                dismiss()
            })

            if hidden {
                windowActions.append(UIAction(
                    title: L10n.text("显示窗口", "Show Window"),
                    image: UIImage(systemName: "macwindow")) { _ in
                    showWindow(entry)
                    dismiss()
                })
            } else {
                windowActions.append(UIAction(
                    title: L10n.text("隐藏窗口", "Hide Window"),
                    image: UIImage(systemName: "minus.circle")) { _ in
                    hideWindow(entry)
                    dismiss()
                })
            }

            sections.append(UIMenu(title: "", options: .displayInline,
                                   children: windowActions))
        }

        var appActions: [UIMenuElement] = []
        if entry.pin != nil {
            appActions.append(UIAction(
                title: L10n.text("取消固定", "Unpin"),
                image: UIImage(systemName: "pin.slash")) { _ in
                togglePin(entry)
                dismiss()
            })
        } else if entry.relativeBundlePath?.isEmpty == false {
            appActions.append(UIAction(
                title: L10n.text("固定", "Pin"),
                image: UIImage(systemName: "pin")) { _ in
                togglePin(entry)
                dismiss()
            })
        }

        // Match the app-page menu: shared apps do not have a private
        // data folder at LCPath.dataPath.
        let hasContainer = entry.container?.isEmpty == false && !entry.isShared
        appActions.append(UIAction(
            title: L10n.text("打开数据文件夹", "Open Data Folder"),
            image: UIImage(systemName: "folder"),
            attributes: hasContainer ? [] : .disabled) { _ in
            openDataFolder(entry)
            dismiss()
        })

        if !appActions.isEmpty {
            sections.append(UIMenu(title: "", options: .displayInline,
                                   children: appActions))
        }

        if hasWindowActions {
            sections.append(UIMenu(title: "", options: .displayInline, children: [
                UIAction(title: L10n.text("退出", "Quit"),
                         image: UIImage(systemName: "xmark.circle"),
                         attributes: .destructive) { _ in
                    quitWindow(entry)
                    dismiss()
                }
            ]))
        }

        return UIMenu(title: "", children: sections)
    }
}
