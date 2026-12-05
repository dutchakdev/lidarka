import Foundation

extension L10n {
    /// A string from this package's catalog (Resources/Localizable.xcstrings), resolved lazily in
    /// the reader's locale. Every call site lives in Strings.swift; LocalizationTests counts them.
    static func string(_ keyAndValue: String.LocalizationValue) -> LocalizedStringResource {
        LocalizedStringResource(keyAndValue, bundle: .atURL(Bundle.module.bundleURL))
    }
}
