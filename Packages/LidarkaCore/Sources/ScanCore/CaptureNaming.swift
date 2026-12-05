import Foundation

/// Scan names from the capture: the default «Скан 5 груд., 14:32» (S11) and the name the person
/// typed, cleaned up.
public enum CaptureNaming {
    /// Longer names are cut (the library's cards and the Files app stay readable).
    public static let maximumLength = 80

    /// «<prefix> <day> <month> <time>» in the locale's own order and clock (template `dMMMjmm`).
    /// The prefix is the localized word for a scan («Скан», "Scan").
    public static func defaultName(prefix: String, date: Date, locale: Locale, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.setLocalizedDateFormatFromTemplate("dMMMjmm")
        return "\(prefix) \(formatter.string(from: date))"
    }

    /// The name to save: whitespace trimmed, line breaks folded into spaces, the fallback when
    /// nothing is left, at most `maximumLength` characters.
    public static func finalName(entered: String, fallback: String) -> String {
        let folded = entered
            .components(separatedBy: .newlines)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let name = folded.isEmpty ? fallback.trimmingCharacters(in: .whitespacesAndNewlines) : folded
        return String(name.prefix(maximumLength))
    }
}
