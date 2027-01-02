import Foundation

/// User-visible strings live in `Resources/Localizable.xcstrings`.
/// Resolve them against LCDock's own framework bundle; the host's bundle
/// does not contain these keys.  The host's actual bundle localization
/// preference chooses one of LCDock's lproj resources, including when the
/// host is using an app-specific language.
enum L10n {
    enum Key: String {
        // Common actions and labels
        case commonAdd = "lcdock.common.add"
        case commonApp = "lcdock.common.app"
        case commonBack = "lcdock.common.back"
        case commonCancel = "lcdock.common.cancel"
        case commonClear = "lcdock.common.clear"
        case commonDock = "lcdock.common.dock"
        case commonOK = "lcdock.common.ok"
        case commonRemove = "lcdock.common.remove"

        // App list
        case appListAllPinned = "lcdock.appList.allPinned"
        case appListClearAccessibilityLabel = "lcdock.appList.clearAccessibilityLabel"
        case appListClearConfirmMessage = "lcdock.appList.clearConfirmMessage"
        case appListClearConfirmTitle = "lcdock.appList.clearConfirmTitle"
        case appListEmpty = "lcdock.appList.empty"
        case appListEmptyPinned = "lcdock.appList.emptyPinned"
        case appListMoreTitle = "lcdock.appList.moreTitle"
        case appListPinnedTitle = "lcdock.appList.pinnedTitle"

        // Settings
        case settingsAbout = "lcdock.settings.about"
        case settingsAppearance = "lcdock.settings.appearance"
        case settingsAutoHide = "lcdock.settings.autoHide"
        case settingsEdge = "lcdock.settings.edge"
        case settingsEdgeFooter = "lcdock.settings.edgeFooter"
        case settingsEdgeLeft = "lcdock.settings.edgeLeft"
        case settingsEdgeRight = "lcdock.settings.edgeRight"
        case settingsEnable = "lcdock.settings.enable"
        case settingsIconSize = "lcdock.settings.iconSize"
        case settingsLicense = "lcdock.settings.license"
        case settingsMaxHeight = "lcdock.settings.maxHeight"
        case settingsRepository = "lcdock.settings.repository"
        case settingsVersion = "lcdock.settings.version"

        // Alerts
        case alertAppNotFoundMessage = "lcdock.alert.appNotFoundMessage"
        case alertAppNotFoundTitle = "lcdock.alert.appNotFoundTitle"
        case alertCannotOpenTitle = "lcdock.alert.cannotOpenTitle"
        case alertNoDataFolderMessage = "lcdock.alert.noDataFolderMessage"
        case alertNoDataFolderTitle = "lcdock.alert.noDataFolderTitle"

        // Context menu
        case menuExitFullscreen = "lcdock.menu.exitFullscreen"
        case menuFullscreen = "lcdock.menu.fullscreen"
        case menuHideWindow = "lcdock.menu.hideWindow"
        case menuOpenDataFolder = "lcdock.menu.openDataFolder"
        case menuPin = "lcdock.menu.pin"
        case menuQuit = "lcdock.menu.quit"
        case menuShowWindow = "lcdock.menu.showWindow"
        case menuUnpin = "lcdock.menu.unpin"

        // Window-title-style actions
        case menuCopyPID = "lcdock.menu.copyPID"
        case menuEnablePiP = "lcdock.menu.enablePiP"
        case menuScale = "lcdock.menu.scale"

        // Window title bar
        case windowClose = "lcdock.window.close"
        case windowMinimize = "lcdock.window.minimize"
        case windowMaximize = "lcdock.window.maximize"

        // Edge handle
        case handleAccessibilityHint = "lcdock.handle.accessibilityHint"
        case handleAccessibilityLabel = "lcdock.handle.accessibilityLabel"

        // Home button
        case homeAccessibilityHint = "lcdock.home.accessibilityHint"
        case homeAccessibilityLabel = "lcdock.home.accessibilityLabel"
    }

    private static let bundle: Bundle = {
        let frameworkBundle = Bundle(for: BundleToken.self)
        let preferences = Bundle.main.preferredLocalizations
        let localizations = Bundle.preferredLocalizations(from: frameworkBundle.localizations,
                                                          forPreferences: preferences)
        guard let language = localizations.first,
              let path = frameworkBundle.path(forResource: language, ofType: "lproj"),
              let localizedBundle = Bundle(path: path)
        else { return frameworkBundle }
        return localizedBundle
    }()

    static func string(_ key: Key) -> String {
        bundle.localizedString(forKey: key.rawValue, value: nil, table: "Localizable")
    }
}

private final class BundleToken: NSObject {}
