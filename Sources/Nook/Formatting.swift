import Foundation

/// The UI is English only. Numbers follow the system region.
let uiLocale: Locale = {
    guard let region = Locale.current.region?.identifier else { return Locale(identifier: "en") }
    return Locale(identifier: "en_\(region)")
}()

/// A whole percentage (0–100) in the system's number format: "85%" or "85 %".
func percentText(_ level: Int) -> String {
    (Double(level) / 100).formatted(.percent.precision(.fractionLength(0)).locale(uiLocale))
}
