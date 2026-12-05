import Foundation

/// File names for exports: «Керамічна ваза» → `keramichna-vaza`.
///
/// Ukrainian is transliterated by the official table (Cabinet of Ministers of Ukraine resolution
/// No. 55 of 27 January 2010): Є, Ї, Й, Ю, Я are Ye, Yi, Y, Yu, Ya at the start of a word and ie,
/// i, i, iu, ia elsewhere; «зг» is «zgh»; Ь and the apostrophe are dropped. Russian-only letters
/// get the customary forms (ё yo, ъ —, ы y, э e). Latin letters lose their diacritics (é → e).
/// The result is lowercase `[a-z0-9-]`, without leading, trailing or doubled hyphens, at most
/// `maxLength` characters, never a Windows device name, and `scan` when nothing is left — safe on
/// every file system and in URLs.
public enum ExportFileName {
    public static let fallback = "scan"
    public static let maxLength = 64

    /// The base name (no extension) for a scan called `title`.
    public static func make(from title: String) -> String {
        var latin = ""
        var atWordStart = true
        var previous: Character?
        for character in title.lowercased() {
            if apostrophes.contains(character) {
                atWordStart = false  // «Знам'янка» → znamianka: the apostrophe does not start a word
                continue
            }
            if let initial = wordInitial[character], let medial = wordMedial[character] {
                latin += atWordStart ? initial : medial
            } else if character == "г" {
                latin += previous == "з" ? "gh" : "h"
            } else if let mapped = table[character] {
                latin += mapped
            } else {
                latin += foldedLatin(character)
            }
            atWordStart = !character.isLetter
            previous = character
        }

        var result = ""
        var pendingHyphen = false
        for scalar in latin.unicodeScalars {
            switch scalar {
            case "a"..."z", "0"..."9":
                if pendingHyphen, !result.isEmpty { result += "-" }
                pendingHyphen = false
                result.unicodeScalars.append(scalar)
            default:
                pendingHyphen = true
            }
        }
        if result.count > maxLength {
            let cut = String(result.prefix(maxLength))
            // Prefer ending at a word boundary when one is reasonably close.
            if let hyphen = cut.lastIndex(of: "-"), cut.distance(from: cut.startIndex, to: hyphen) >= maxLength / 2 {
                result = String(cut[..<hyphen])
            } else {
                result = cut
            }
            while result.hasSuffix("-") { result.removeLast() }
        }
        if result.isEmpty { return fallback }
        if windowsDeviceNames.contains(result) { return "\(result)-\(fallback)" }
        return result
    }

    /// The full file name: `make(from:)` plus the format's extension.
    public static func make(from title: String, format: ExportFormat) -> String {
        "\(make(from: title)).\(format.fileExtension)"
    }

    private static let apostrophes: Set<Character> = ["'", "\u{2019}", "\u{02BC}", "`", "\u{2018}"]

    /// Letters whose transliteration depends on the position in the word.
    private static let wordInitial: [Character: String] = ["є": "ye", "ї": "yi", "й": "y", "ю": "yu", "я": "ya"]
    private static let wordMedial: [Character: String] = ["є": "ie", "ї": "i", "й": "i", "ю": "iu", "я": "ia"]

    private static let table: [Character: String] = [
        "а": "a", "б": "b", "в": "v", "ґ": "g", "д": "d", "е": "e", "ж": "zh", "з": "z", "и": "y",
        "і": "i", "к": "k", "л": "l", "м": "m", "н": "n", "о": "o", "п": "p", "р": "r", "с": "s",
        "т": "t", "у": "u", "ф": "f", "х": "kh", "ц": "ts", "ч": "ch", "ш": "sh", "щ": "shch",
        "ь": "",
        // Not Ukrainian; customary forms so Russian titles still read.
        "ё": "yo", "ъ": "", "ы": "y", "э": "e",
    ]

    private static let windowsDeviceNames: Set<String> = Set(
        ["con", "prn", "aux", "nul"] + (1...9).flatMap { ["com\($0)", "lpt\($0)"] })

    /// `character` without diacritics (canonical decomposition minus combining marks), e.g. é → e,
    /// ł stays (no decomposition) and is then dropped by the `[a-z0-9]` filter.
    private static func foldedLatin(_ character: Character) -> String {
        var folded = String.UnicodeScalarView()
        for scalar in String(character).decomposedStringWithCanonicalMapping.unicodeScalars
        where scalar.properties.generalCategory != .nonspacingMark {
            folded.append(scalar)
        }
        return String(folded)
    }
}
