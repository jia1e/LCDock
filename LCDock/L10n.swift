import Foundation

enum L10n {
    static let isChinese: Bool = {
        Locale.preferredLanguages.first?.lowercased().hasPrefix("zh") ?? false
    }()

    static func text(_ chinese: String, _ english: String) -> String {
        isChinese ? chinese : english
    }
}
