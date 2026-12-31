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
    let copyPID: Action
    let togglePictureInPicture: Action
    let scaleWindow: Action
    let dismiss: () -> Void

    func menu(for entry: DockEntry) -> UIMenu {
        var sections: [UIMenuElement] = []
        let running = entry.running
        let hasWindowActions = running?.controller != nil

        if let running, let controller = running.controller {
            let maxed = Runtime.bool(controller, "isMaximized")
            let hidden = running.isHidden
            let appScene = running.appScene
            let appIsRunning = appScene.map(HostIntegration.isAppRunning) ?? false
            var windowActions: [UIMenuElement] = []

            windowActions.append(UIAction(
                title: maxed ? L10n.string(.menuExitFullscreen)
                             : L10n.string(.menuFullscreen),
                image: UIImage(systemName: maxed
                                ? "arrow.down.right.and.arrow.up.left"
                                : "arrow.up.left.and.arrow.down.right")) { _ in
                toggleFullscreen(entry)
                dismiss()
            })

            if hidden {
                windowActions.append(UIAction(
                    title: L10n.string(.menuShowWindow),
                    image: UIImage(systemName: "macwindow")) { _ in
                    showWindow(entry)
                    dismiss()
                })
            } else {
                windowActions.append(UIAction(
                    title: L10n.string(.menuHideWindow),
                    image: UIImage(systemName: "minus.circle")) { _ in
                    hideWindow(entry)
                    dismiss()
                })
            }

            let windowControls: UIMenuElement.Attributes = appIsRunning ? [] : .disabled
            // Match the host title menu's "Enable" title.  The action
            // toggles PiP off when this app is already in PiP; probing the
            // PiP manager just to choose a title would create its singleton
            // and activate the host's audio session.
            windowActions.append(UIAction(
                title: L10n.string(.menuEnablePiP),
                image: UIImage(systemName: "pip.enter"),
                attributes: windowControls) { _ in
                togglePictureInPicture(entry)
                dismiss()
            })
            windowActions.append(UIAction(
                title: L10n.string(.menuScale),
                image: UIImage(systemName: "plus.magnifyingglass"),
                attributes: windowControls) { _ in
                scaleWindow(entry)
            })

            sections.append(UIMenu(title: "", options: .displayInline,
                                   children: windowActions))
        }

        var appActions: [UIMenuElement] = []
        if entry.pin != nil {
            appActions.append(UIAction(
                title: L10n.string(.menuUnpin),
                image: UIImage(systemName: "pin.slash")) { _ in
                togglePin(entry)
                dismiss()
            })
        } else if entry.relativeBundlePath?.isEmpty == false {
            appActions.append(UIAction(
                title: L10n.string(.menuPin),
                image: UIImage(systemName: "pin")) { _ in
                togglePin(entry)
                dismiss()
            })
        }

        // Match the app-page menu: shared apps do not have a private
        // data folder at LCPath.dataPath.
        let hasContainer = entry.container?.isEmpty == false && !entry.isShared
        appActions.append(UIAction(
            title: L10n.string(.menuOpenDataFolder),
            image: UIImage(systemName: "folder"),
            attributes: hasContainer ? [] : .disabled) { _ in
            openDataFolder(entry)
            dismiss()
        })

        if !appActions.isEmpty {
            sections.append(UIMenu(title: "", options: .displayInline,
                                   children: appActions))
        }

        if let appScene = running?.appScene {
            let pid = HostIntegration.processID(of: appScene)
            sections.append(UIMenu(title: "", options: .displayInline, children: [
                UIAction(title: L10n.string(.menuCopyPID),
                         image: UIImage(systemName: "doc.on.doc"),
                         attributes: pid == nil ? .disabled : []) { _ in
                    copyPID(entry)
                    dismiss()
                }
            ]))
        }

        if hasWindowActions {
            sections.append(UIMenu(title: "", options: .displayInline, children: [
                UIAction(title: L10n.string(.menuQuit),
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
