import Foundation
import Testing
@testable import Lidarka

/// «Модель із фото» (`App/Photos/Photos.xcstrings`, table `Photos`): the same checks as the export
/// catalog, plus the counted lines word for word.
@Suite("Photos strings: en source, uk translation")
struct PhotosStringsTests {
    typealias Catalog = CaptureStringsTests.Catalog

    enum Sources {
        static let catalog = CaptureStringsTests.Sources.repository.appending(path: "App/Photos/Photos.xcstrings")
        static let strings = CaptureStringsTests.Sources.repository.appending(path: "App/Photos/PhotosL10n.swift")
    }

    static func catalog() throws -> Catalog {
        try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: Sources.catalog))
    }

    static func uk(_ resource: LocalizedStringResource) -> String {
        var resource = resource
        resource.locale = Locale(identifier: "uk")
        return String(localized: resource)
    }

    static func en(_ resource: LocalizedStringResource) -> String {
        var resource = resource
        resource.locale = Locale(identifier: "en")
        return String(localized: resource)
    }

    @Test func sourceLanguageIsEnglish() throws {
        #expect(try Self.catalog().sourceLanguage == "en")
    }

    @Test func everyKeyHasAUkrainianTranslation() throws {
        let catalog = try Self.catalog()
        #expect(catalog.strings.count == PhotosL10n.all.count)
        for key in catalog.strings.keys.sorted() {
            let uk = try #require(catalog.localization(key, "uk"), "\(key): no uk")
            if let plural = uk.variations?.plural {
                #expect(Set(plural.keys) == CaptureStringsTests.ukrainianPluralForms, "\(key): uk plural forms")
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
        let codeKeys = PhotosL10n.all.map(\.key)
        #expect(Set(codeKeys).count == codeKeys.count, "a string is listed twice in PhotosL10n.all")
        for key in codeKeys where !catalogKeys.contains(key) {
            Issue.record("\(key) is used in code but missing from the catalog")
        }
        for key in catalogKeys.subtracting(codeKeys) {
            Issue.record("\(key) is in the catalog but not in PhotosL10n.all")
        }
        #expect(PhotosL10n.all.allSatisfy { $0.table == PhotosL10n.table })
    }

    @Test func allListsEveryDefinition() throws {
        let source = try String(contentsOf: Sources.strings, encoding: .utf8)
        let definitions = source.components(separatedBy: "LocalizedStringResource(\"").count - 1
        #expect(definitions == PhotosL10n.all.count)
    }

    @Test func placeholdersSurviveTranslation() throws {
        let catalog = try Self.catalog()
        for key in catalog.strings.keys {
            let expected = CaptureStringsTests.placeholders(in: key)
            let uk = try #require(catalog.localization(key, "uk"))
            if let value = uk.stringUnit?.value {
                #expect(CaptureStringsTests.placeholders(in: value) == expected, "\(key) → \(value)")
            }
            for variant in uk.variations?.plural?.values.map(\.stringUnit.value) ?? [] {
                #expect(CaptureStringsTests.placeholders(in: variant) == expected, "\(key) → \(variant)")
            }
        }
    }

    @Test(arguments: PhotosL10n.all.indices)
    func bundleResolvesUkrainian(_ index: Int) {
        let resource = PhotosL10n.all[index]
        let ukrainian = Self.uk(resource)
        #expect(!ukrainian.isEmpty)
        #expect(ukrainian != Self.en(resource), "\(resource.key) resolves to English in uk")
    }

    @Test func theCountedLinesFollowTheNumber() {
        for (count, noun) in [(1, "фото"), (3, "фото"), (12, "фото")] {
            #expect(Self.uk(PhotosL10n.skipped(count)).contains("\(count) \(noun)"), "\(Self.uk(PhotosL10n.skipped(count)))")
        }
    }
}
