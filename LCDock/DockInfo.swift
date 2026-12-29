import Foundation

/// Version and project links shown in the Settings → About section.
/// Keep `version` in sync with MARKETING_VERSION in project.yml.
enum DockInfo {
    static let version = "0.1.0"
    static let repositoryName = "jia1e/LCDock"
    static let repositoryURL = URL(string: "https://github.com/jia1e/LCDock")!
    static let licenseURL = URL(string: "https://github.com/jia1e/LCDock/blob/main/LICENSE")!
}
