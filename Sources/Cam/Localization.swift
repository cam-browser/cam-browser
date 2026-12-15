import Foundation

/// Cam's UI is English. `L("…")` turns a string with interpolations into a plain `String`
/// (alerts, ternaries, values stored in the model). It goes through `String(localized:)`, so a
/// fork can add `<lang>.lproj/Localizable.strings` files later without touching call sites.
func L(_ value: String.LocalizationValue) -> String { String(localized: value) }
