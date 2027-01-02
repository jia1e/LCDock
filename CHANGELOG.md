# Changelog

All notable changes to LCDock will be documented in this file. Version numbers
follow Semantic Versioning.

## [Unreleased]

## [0.2.2] - 2027-01-03

### Added

- Window chrome now follows interface-style changes on existing windows by
  re-resolving LiveContainer's dynamic border color for each window's current
  traits.
- Visible, non-maximized LiveContainer windows get macOS-style shadows. The
  frontmost visible window receives the larger focused shadow, with animated
  focus transitions, while other windows keep a smaller shadow.
- Non-maximized windows get a compact 30pt custom title bar with a centered
  title and three traffic-light controls. At rest the controls are dots; a tap
  expands them into a larger 120×44pt liquid-glass group anchored at the top
  left with matching top/left margins and a soft shadow, able to extend over
  content. Red exits, yellow hides, green enters fullscreen. The group
  collapses on a content/title-bar touch or after 3s of inactivity, stays
  expanded during a window drag, and collapses on release. Expanding or
  collapsing the lights does not bounce or scale the window and has no
  haptic feedback.
  Tapping the title bar uses the Dock focus path; operating a light raises
  without the host's focus bounce. Colors follow the interface style.
  Maximized windows remain bar-less and the Dock menu's Fullscreen / Exit
  Fullscreen action reflects the window state. Controls use light and medium
  feedback cues.

### Fixed

- Build and packaging scripts now explicitly sign the framework with a 16KiB
  code page (`codesign --pagesize 16384`) and verify it. This prevents an
  xtool build on an older macOS host from producing a 4KiB-signed arm64
  framework that passes local verification but is rejected on-device. Added
  `scripts/package-xtool.sh` to package the complete DerivedData framework
  product (Headers, Modules and Swift source-info) for xtool builds.

## [0.2.1] - 2026-12-31

### Added

- Running-window context menu now includes Copy PID, Enable Picture-in-Picture
  and Scale, using the host's `PiPManager` and scale update paths.
- Scale opens a standalone vertical Liquid Glass slider. The Dock collapses
  and the handle becomes fully transparent while the slider slides in; it
  does not dim the screen and slides out before the handle fades back to its
  default appearance. The pill matches the system volume HUD in its resting
  and expanded sizes, is draggable over its whole surface with delta-based
  movement (no thumb), shows the percentage at the top, enlarges from the
  screen-facing edge, and restarts the auto-dismiss delay after each drag.
- Touching the slider now enlarges it immediately and pauses the dismissal
  timer before any drag begins; lifting restores its size right away and
  restarts the delay. The size transitions use a livelier under-damped
  spring, and reversing mid-animation begins from the in-flight state.

## [0.2.0] - 2026-12-31

### Breaking changes

- LCDock now ships as a dynamic `LCDock.framework` bundle instead of a
  standalone `LCDock.dylib`. Remove the old dylib before installing the
  framework; the two formats are not interchangeable.
- Removed the old pin-snapshot decoding compatibility and the legacy cleanup
  of host-app pins in the App list. Version 0.2.0 does not migrate previous
  pin records.

### Added

- User-visible strings now live in `LCDock/Resources/Localizable.xcstrings`
  (String Catalog) with English and Simplified Chinese translations. The
  framework bundle resolves them via Foundation, so language selection follows
  the host's actual localization instead of a manual preferred-language check.

### Changed

- Settings sliders now put the label and localized value on the first line and
  a full-width slider on the second line, so their track lengths no longer vary
  with translated label or value widths. About links no longer use mismatched
  leading icons, and redundant footer text was removed. The enable toggle is
  now labelled “Enable” / “启用”.

## [0.1.1] - 2026-12-30

### Changed

- App discovery now uses LiveContainer's `LCUITweakHelper.apps()` /
  `hiddenApps()` models and its app-list change notification instead of
  scanning application folders and parsing plists.
- Pinned apps store only their identity; names, bundle IDs, containers and
  icons are read live from the host's `LCAppModel` objects. Old v0.1.0 pin
  JSON still decodes.
- App launch and focus go through `LCAppModel.runFromObjectiveC`, reusing the
  host's container selection, signing/JIT and window-focus behavior.
- The Home action uses the host's `minimizeAllWindows`; app icons use the
  host's borderless icon generator with light/dark variants and follow the
  system appearance.
- The plugin stays inert in LiveContainer's native-window multitask mode.
- DockInfo's version is generated from `MARKETING_VERSION` during the build.
- Host add-on API calls are centralized in `HostIntegration`; the drawer's
  numeric state (`DockDrawerState`), pure layout math (`DockGeometry`) and
  context-menu structure (`DockMenuBuilder`) are separated from
  `DockCoordinator`. `handleWindow` is now named `overlayWindow`.
- Running-app lookup uses one container/bundle-ID resolver; display-name
  matching was removed. `minimizeAllWindowsWithExcept:` is a required host
  selector.

### Removed

- Directory-scanning app catalog, persisted app metadata snapshots and dead
  model/coordinator helpers.

## [0.1.0] - 2026-12-29

### Added

- Host-only LiveContainer UI add-on that replaces the stock multitasking dock
  with a compact, edge-mounted vertical dock.
- Handle-driven drawer: tap to toggle, finger-tracked drag to reveal or hide,
  rubber-band overscroll when already open, and long-press repositioning.
- 10pt edge margins on both the Handle and the open dock, safe-area-aware
  placement, and rotation handling.
- Adaptive light/dark colors, 12pt vertical Dock padding, and no artificial
  icon outlines.
- Pinned apps, automatically listed running apps, a divider before unpinned
  running apps, and an edge-side running badge.
- LiveContainer Home button that minimizes every multitask window and returns
  to the host UI.
- Long-press menu with a single Fullscreen toggle, contextual Show Window /
  Hide Window, Pin/Unpin, Open Data Folder, and a destructive Quit action.
- SwiftUI settings page with Dock and Appearance controls, a dedicated App
  list page (Pinned Apps / More Apps, add/remove buttons, always-on drag
  reordering, clear-all confirmation), and an About section with version,
  repository link, and AGPL-3.0 license link.
- Native system navigation for the App list page inside LiveContainer's
  settings navigation stack.
- GitHub Actions CI build and tag-triggered release workflow for
  `LCDock.dylib` and `SHA256SUMS`.
- GNU AGPL v3.0 license.
