import Foundation
import Testing
@testable import Lidarka

/// The export sheet's print line (`App/Export/Export.xcstrings`, table `Export`): the same checks as
/// the viewer catalog (CaptureStringsTests' decoding), plus the line word for word.
@Suite("Export strings: en source, uk translation")
struct ExportStringsTests {
    typealias Catalog = CaptureStringsTests.Catalog

    enum Sources {
        static let catalog = CaptureStringsTests.Sources.repository.appending(path: "App/Export/Export.xcstrings")
        static let strings = CaptureStringsTests.Sources.repository.appending(path: "App/Export/ExportL10n.swift")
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
        #expect(catalog.strings.count == ExportL10n.all.count)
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
        let codeKeys = ExportL10n.all.map(\.key)
        #expect(Set(codeKeys).count == codeKeys.count, "a string is listed twice in ExportL10n.all")
        for key in codeKeys where !catalogKeys.contains(key) {
            Issue.record("\(key) is used in code but missing from the catalog")
        }
        for key in catalogKeys.subtracting(codeKeys) {
            Issue.record("\(key) is in the catalog but not in ExportL10n.all")
        }
        #expect(ExportL10n.all.allSatisfy { $0.table == ExportL10n.table })
    }

    @Test func allListsEveryDefinition() throws {
        let source = try String(contentsOf: Sources.strings, encoding: .utf8)
        let definitions = source.components(separatedBy: "LocalizedStringResource(\"").count - 1
        #expect(definitions == ExportL10n.all.count)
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

    @Test(arguments: ExportL10n.all.indices)
    func bundleResolvesUkrainian(_ index: Int) {
        let resource = ExportL10n.all[index]
        let ukrainian = Self.uk(resource)
        #expect(!ukrainian.isEmpty)
        #expect(ukrainian != Self.en(resource), "\(resource.key) resolves to English in uk")
    }

    /// The line the owner asked for: «N отворів лишилося — слайсер може не надрукувати».
    @Test func theHolesLineFollowsTheNumber() {
        #expect(Self.uk(ExportL10n.holesLeft(1)) == "1 отвір лишився — слайсер може не надрукувати")
        #expect(Self.uk(ExportL10n.holesLeft(3)) == "3 отвори лишилися — слайсер може не надрукувати")
        #expect(Self.uk(ExportL10n.holesLeft(5)) == "5 отворів лишилося — слайсер може не надрукувати")
        #expect(Self.en(ExportL10n.holesLeft(1)) == "1 hole left — the slicer may not print it")
        #expect(Self.en(ExportL10n.holesLeft(5)) == "5 holes left — the slicer may not print it")
        #expect(Self.uk(ExportL10n.holesClosed(1)) == "Закрито 1 отвір — модель готова до друку.")
        #expect(Self.uk(ExportL10n.holesClosed(22)) == "Закрито 22 отвори — модель готова до друку.")
        #expect(Self.uk(ExportL10n.holesClosed(11)) == "Закрито 11 отворів — модель готова до друку.")
        #expect(Self.uk(ExportL10n.closedAlready) == "Модель замкнена й готова до друку.")
    }

    /// The hint names the editor's controls as the viewer's catalog spells them.
    @Test func theBottomHintNamesTheFloorTool() {
        let hint = Self.uk(ExportL10n.bottomHint)
        #expect(hint.contains("«\(ViewerStringsTests.uk(ViewerL10n.edit))»"))
        #expect(hint.contains("«\(ViewerStringsTests.uk(ViewerL10n.toolFloor))»"))
    }
}
