import Foundation

/// The UI follows the system language: Czech when the first preferred
/// language is Czech, English otherwise (see ___CODING-PROJECTS/CLAUDE.md).
let systemIsCzech = Locale.preferredLanguages.first?.hasPrefix("cs") ?? false

/// Picks the English or the Czech text for the UI.
func L(_ en: String, _ cs: String) -> String { systemIsCzech ? cs : en }

/// The system region with the UI language, for formatters that write words.
let uiLocale: Locale = {
    let language = systemIsCzech ? "cs" : "en"
    guard let region = Locale.current.region?.identifier else { return Locale(identifier: language) }
    return Locale(identifier: "\(language)_\(region)")
}()

/// A whole percentage (0–100) in the system's number format: "85%" or "85 %".
func percentText(_ level: Int) -> String {
    (Double(level) / 100).formatted(.percent.precision(.fractionLength(0)).locale(uiLocale))
}
