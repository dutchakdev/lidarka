import Foundation
import Testing
@testable import LidarkaUI

/// The String Catalog of the package: source `en`, every key translated to `uk`, every string the
/// code uses present, and the compiled bundle really resolving Ukrainian.
@Suite("Component strings: en source, uk translation")
struct LocalizationTests {
    struct Catalog: Decodable {
        struct Entry: Decodable {
            let localizations: [String: Localization]?
        }

        struct Localization: Decodable {
            let stringUnit: StringUnit?
        }

        struct StringUnit: Decodable {
            let state: String
            let value: String
        }

        let sourceLanguage: String
        let strings: [String: Entry]

        func ukrainian(_ key: String) -> StringUnit? {
            strings[key]?.localizations?["uk"]?.stringUnit
        }
    }

    static func catalog() throws -> Catalog {
        try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: SourceFiles.catalog))
    }

    @Test func sourceLanguageIsEnglish() throws {
        #expect(try Self.catalog().sourceLanguage == "en")
    }

    @Test func everyKeyHasAUkrainianTranslation() throws {
        let catalog = try Self.catalog()
        #expect(!catalog.strings.isEmpty)
        for key in catalog.strings.keys.sorted() {
            let unit = catalog.ukrainian(key)
            #expect(unit?.state == "translated", "\(key): no translated uk string")
            #expect(unit?.value.isEmpty == false, "\(key): empty uk string")
        }
    }

    @Test func codeAndCatalogHoldTheSameKeys() throws {
        let catalogKeys = Set(try Self.catalog().strings.keys)
        let codeKeys = L10n.all.map(\.key)
        #expect(Set(codeKeys).count == codeKeys.count, "a string is listed twice in L10n.all")
        for key in codeKeys where !catalogKeys.contains(key) {
            Issue.record("\(key) is used in code but missing from the catalog")
        }
        for key in catalogKeys.subtracting(codeKeys) {
            Issue.record("\(key) is in the catalog but not in L10n.all (stale, or missing from the list)")
        }
    }

    /// `L10n.all` must list every definition: one entry per `string(` call in Strings.swift.
    @Test func allListsEveryDefinition() throws {
        let source = try String(contentsOf: SourceFiles.strings, encoding: .utf8)
        let definitions = source.components(separatedBy: "string(").count - 1
        #expect(definitions == L10n.all.count)
    }

    @Test func placeholdersSurviveTranslation() throws {
        let catalog = try Self.catalog()
        for key in catalog.strings.keys {
            let value = try #require(catalog.ukrainian(key)?.value)
            #expect(Self.placeholders(in: value) == Self.placeholders(in: key), "\(key) → \(value)")
        }
    }

    /// The compiled resource bundle resolves Ukrainian, not just the source file.
    @Test(arguments: L10n.all.indices)
    func bundleResolvesUkrainian(_ index: Int) throws {
        let resource = L10n.all[index]
        var uk = resource
        uk.locale = Locale(identifier: "uk")
        var en = resource
        en.locale = Locale(identifier: "en")
        let ukrainian = String(localized: uk)
        let english = String(localized: en)
        #expect(!ukrainian.isEmpty)
        let translation = try #require(try Self.catalog().ukrainian(resource.key)?.value)
        if translation != resource.key {
            #expect(ukrainian != english, "\(resource.key) resolves to English in uk")
        }
    }

    /// Format specifiers, positions dropped: `%1$lld` and `%lld` are the same placeholder.
    static func placeholders(in format: String) -> [String] {
        let pattern = /%(?:\d+\$)?(lld|ld|d|@|f|%)/
        return format.matches(of: pattern).map { String($0.output.1) }.filter { $0 != "%" }.sorted()
    }
}
