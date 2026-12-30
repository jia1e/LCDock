import Foundation

/// Version and project links shown in the Settings → About section.
/// `version` is rewritten by scripts/generate-dock-info.sh from the
/// MARKETING_VERSION build setting during the Xcode build.
enum DockInfo {
    static let version = "0.1.1"
    static let repositoryName = "jia1e/LCDock"
    static let repositoryURL = URL(string: "https://github.com/jia1e/LCDock")!
    static let licenseURL = URL(string: "https://github.com/jia1e/LCDock/blob/main/LICENSE")!
}
