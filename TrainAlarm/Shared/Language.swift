import Foundation

/// The app shows Traditional Chinese when the phone's first language is Chinese, otherwise English.
enum AppLanguage {
    static let isChinese: Bool = Locale.preferredLanguages.first?.hasPrefix("zh") ?? false
}

/// Picks the English or Chinese version of a piece of text.
func tr(_ english: String, _ chinese: String) -> String {
    AppLanguage.isChinese ? chinese : english
}
