import Foundation
import ScanCore
import Testing
@testable import Lidarka

/// The capture flow's String Catalog (`App/Capture/Capture.xcstrings`, table `Capture`): source `en`,
/// every key in `uk` (plurals with all Ukrainian forms), the same keys in code and catalog, and the
/// built app resolving Ukrainian.
@Suite("Capture strings: en source, uk translation")
struct CaptureStringsTests {
    struct Catalog: Decodable {
        struct Entry: Decodable {
            let localizations: [String: Localization]?
        }

        struct Localization: Decodable {
            let stringUnit: StringUnit?
            let variations: Variations?
        }

        struct Variations: Decodable {
            let plural: [String: Variant]?
        }

        struct Variant: Decodable {
            let stringUnit: StringUnit
        }

        struct StringUnit: Decodable {
            let state: String
            let value: String
        }

        let sourceLanguage: String
        let strings: [String: Entry]

        func localization(_ key: String, _ language: String) -> Localization? {
            strings[key]?.localizations?[language]
        }
    }

    /// Paths in the checkout (the Simulator runs on the build Mac's file system).
    enum Sources {
        static let repository = URL(filePath: #filePath)
            .deletingLastPathComponent()  // AppTests
            .deletingLastPathComponent()
        static let catalog = repository.appending(path: "App/Capture/Capture.xcstrings")
        static let strings = repository.appending(path: "App/Capture/CaptureL10n.swift")
    }

    static let ukrainianPluralForms: Set<String> = ["one", "few", "many", "other"]

    static func catalog() throws -> Catalog {
        try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: Sources.catalog))
    }

    @Test func sourceLanguageIsEnglish() throws {
        #expect(try Self.catalog().sourceLanguage == "en")
    }

    @Test func everyKeyHasAUkrainianTranslation() throws {
        let catalog = try Self.catalog()
        #expect(catalog.strings.count == CaptureL10n.all.count)
        for key in catalog.strings.keys.sorted() {
            let uk = try #require(catalog.localization(key, "uk"), "\(key): no uk")
            if let plural = uk.variations?.plural {
                #expect(Set(plural.keys) == Self.ukrainianPluralForms, "\(key): uk plural forms")
                for (form, variant) in plural {
                    #expect(variant.stringUnit.state == "translated", "\(key) [\(form)]")
                    #expect(!variant.stringUnit.value.isEmpty, "\(key) [\(form)]")
                }
                let en = catalog.localization(key, "en")?.variations?.plural
                #expect(Set(en.map { Array($0.keys) } ?? []) == ["one", "other"], "\(key): en plural forms")
            } else {
                let unit = try #require(uk.stringUnit, "\(key): no uk string")
                #expect(unit.state == "translated", "\(key)")
                #expect(!unit.value.isEmpty, "\(key)")
            }
        }
    }

    @Test func codeAndCatalogHoldTheSameKeys() throws {
        let catalogKeys = Set(try Self.catalog().strings.keys)
        let codeKeys = CaptureL10n.all.map(\.key)
        #expect(Set(codeKeys).count == codeKeys.count, "a string is listed twice in CaptureL10n.all")
        for key in codeKeys where !catalogKeys.contains(key) {
            Issue.record("\(key) is used in code but missing from the catalog")
        }
        for key in catalogKeys.subtracting(codeKeys) {
            Issue.record("\(key) is in the catalog but not in CaptureL10n.all")
        }
        #expect(CaptureL10n.all.allSatisfy { $0.table == CaptureL10n.table })
    }

    /// `CaptureL10n.all` lists every definition: one per resource in CaptureL10n.swift.
    @Test func allListsEveryDefinition() throws {
        let source = try String(contentsOf: Sources.strings, encoding: .utf8)
        let definitions = source.components(separatedBy: "LocalizedStringResource(\"").count - 1
        #expect(definitions == CaptureL10n.all.count)
    }

    @Test func placeholdersSurviveTranslation() throws {
        let catalog = try Self.catalog()
        for key in catalog.strings.keys {
            let expected = Self.placeholders(in: key)
            let uk = try #require(catalog.localization(key, "uk"))
            if let value = uk.stringUnit?.value {
                #expect(Self.placeholders(in: value) == expected, "\(key) → \(value)")
            }
            // Xcode requires every plural form to show its number.
            for variant in uk.variations?.plural?.values.map(\.stringUnit.value) ?? [] {
                #expect(Self.placeholders(in: variant) == expected, "\(key) → \(variant)")
            }
        }
    }

    /// The built app resolves Ukrainian from the table, not just the source file.
    @Test(arguments: CaptureL10n.all.indices)
    func bundleResolvesUkrainian(_ index: Int) throws {
        let resource = CaptureL10n.all[index]
        var uk = resource
        uk.locale = Locale(identifier: "uk")
        var en = resource
        en.locale = Locale(identifier: "en")
        let ukrainian = String(localized: uk)
        let english = String(localized: en)
        #expect(!ukrainian.isEmpty)
        #expect(ukrainian != english, "\(resource.key) resolves to English in uk")
    }

    @Test func ukrainianPluralsFollowTheNumber() {
        func uk(_ resource: LocalizedStringResource) -> String {
            var resource = resource
            resource.locale = Locale(identifier: "uk")
            return String(localized: resource)
        }
        #expect(uk(CaptureL10n.framesCount(1)) == "1 кадр")
        #expect(uk(CaptureL10n.framesCount(22)) == "22 кадри")
        #expect(uk(CaptureL10n.framesCount(186)) == "186 кадрів")
        #expect(uk(CaptureL10n.framesSaved(84)) == "84 кадри збережено")
        #expect(uk(CaptureL10n.passesCount(3)) == "3 проходи")
        #expect(uk(CaptureL10n.passesCount(5)) == "5 проходів")
        #expect(StatColumn.word(of: uk(CaptureL10n.framesCount(186)), value: 186) == "кадрів")
        // The HUD counter (S09).
        #expect(uk(CaptureL10n.text(of: .count(16))) == "16 кадрів")
        #expect(uk(CaptureL10n.text(of: .nearLimit(shots: 170, remaining: 30))) == "ще 30 до ліміту")
        #expect(uk(CaptureL10n.text(of: .atLimit(200))) == "200 кадрів — ліміт")
        #expect(uk(CaptureL10n.framesAtLimit(201)) == "201 кадр — ліміт")
        #expect(uk(CaptureL10n.framesAtLimit(22)) == "22 кадри — ліміт")
    }

    /// Every lasting problem has its own headline and reason; a stall says so first.
    @Test func everyHintHasWordsOfItsOwn() {
        var reasons: [String] = []
        for issue in CaptureGuidanceTracker.priority {
            let hint = CaptureGuidance(issue: issue)
            let title = String(localized: CaptureL10n.title(of: hint))
            let message = String(localized: CaptureL10n.message(of: hint))
            #expect(!title.isEmpty && !message.isEmpty, "\(issue)")
            #expect(title != message, "\(issue)")
            reasons.append(message)
            let stalled = CaptureGuidance(issue: issue, isStalled: true)
            #expect(CaptureL10n.title(of: stalled).key == CaptureL10n.noShotsTitle.key)
            #expect(CaptureL10n.message(of: stalled).key == CaptureL10n.action(for: issue).key)
        }
        #expect(Set(reasons).count == reasons.count, "two problems share a reason")
        let noCause = CaptureGuidance(issue: nil, isStalled: true)
        #expect(CaptureL10n.message(of: noCause).key == CaptureL10n.noShotsWalkAround.key)
    }

    /// Format specifiers, positions dropped: `%1$lld` and `%lld` are the same placeholder.
    static func placeholders(in format: String) -> [String] {
        let pattern = /%(?:\d+\$)?(lld|ld|d|@|f|%)/
        return format.matches(of: pattern).map { String($0.output.1) }.filter { $0 != "%" }.sorted()
    }
}
