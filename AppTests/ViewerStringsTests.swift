import Foundation
import MeshCore
import Testing
@testable import Lidarka

/// The viewer, editor, export, import and licences catalog (`App/Viewer/Viewer.xcstrings`, table
/// `Viewer`): the same checks as the capture catalog (CaptureStringsTests, whose decoding it reuses).
@Suite("Viewer strings: en source, uk translation")
struct ViewerStringsTests {
    typealias Catalog = CaptureStringsTests.Catalog

    enum Sources {
        static let catalog = CaptureStringsTests.Sources.repository.appending(path: "App/Viewer/Viewer.xcstrings")
        static let strings = CaptureStringsTests.Sources.repository.appending(path: "App/Viewer/ViewerL10n.swift")
    }

    static func catalog() throws -> Catalog {
        try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: Sources.catalog))
    }

    static func uk(_ resource: LocalizedStringResource) -> String {
        var resource = resource
        resource.locale = Locale(identifier: "uk")
        return String(localized: resource)
    }

    @Test func sourceLanguageIsEnglish() throws {
        #expect(try Self.catalog().sourceLanguage == "en")
    }

    @Test func everyKeyHasAUkrainianTranslation() throws {
        let catalog = try Self.catalog()
        #expect(catalog.strings.count == ViewerL10n.all.count)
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
        let codeKeys = ViewerL10n.all.map(\.key)
        #expect(Set(codeKeys).count == codeKeys.count, "a string is listed twice in ViewerL10n.all")
        for key in codeKeys where !catalogKeys.contains(key) {
            Issue.record("\(key) is used in code but missing from the catalog")
        }
        for key in catalogKeys.subtracting(codeKeys) {
            Issue.record("\(key) is in the catalog but not in ViewerL10n.all")
        }
        #expect(ViewerL10n.all.allSatisfy { $0.table == ViewerL10n.table })
    }

    @Test func allListsEveryDefinition() throws {
        let source = try String(contentsOf: Sources.strings, encoding: .utf8)
        let definitions = source.components(separatedBy: "LocalizedStringResource(\"").count - 1
        #expect(definitions == ViewerL10n.all.count)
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

    @Test(arguments: ViewerL10n.all.indices)
    func bundleResolvesUkrainian(_ index: Int) throws {
        let resource = ViewerL10n.all[index]
        var en = resource
        en.locale = Locale(identifier: "en")
        let ukrainian = Self.uk(resource)
        #expect(!ukrainian.isEmpty)
        #expect(ukrainian != String(localized: en), "\(resource.key) resolves to English in uk")
    }

    @Test func ukrainianPluralsFollowTheNumber() {
        #expect(Self.uk(ViewerL10n.trianglesCount(1)) == "1 трикутник")
        #expect(Self.uk(ViewerL10n.trianglesCount(22)) == "22 трикутники")
        #expect(Self.uk(ViewerL10n.trianglesCount(186)) == "186 трикутників")
        #expect(Self.uk(ViewerL10n.texturesCount(3)) == "3 текстури")
        #expect(Self.uk(ViewerL10n.texturesCount(5)) == "5 текстур")
    }

    @Test func ukrainianCopyFromTheDesign() {
        #expect(Self.uk(ViewerL10n.unsupportedMessage("model.fbx")) == "model.fbx — відкрий у USDZ, OBJ (+ZIP), GLB, PLY або STL.")
        #expect(Self.uk(ViewerL10n.shareWithSize("11,2 МБ")) == "Поділитися · 11,2 МБ")
        #expect(Self.uk(ViewerL10n.importProgress(68)) == "Імпорт · 68 % · після імпорту відкриється переглядач")
        #expect(Self.uk(ViewerL10n.pointCloudFormatsNote) == "STL недоступний для хмари точок — спершу обробка в меш.")
    }

    @Test func helpersPickTheirStrings() {
        #expect(ViewerL10n.title(of: ViewerMode.texture, pointCloud: true).key == ViewerL10n.modeColors.key)
        #expect(ViewerL10n.title(of: ViewerMode.texture, pointCloud: false).key == ViewerL10n.texture.key)
        #expect(ViewerL10n.title(of: TextureSize.twoK) == "2K")
        #expect(ViewerL10n.presetDetail(.print3D) == "3MF · STL")
        #expect(ViewerL10n.presetUnavailable(.arWeb, pointCloud: true) == String(localized: ViewerL10n.needsMesh))
        #expect(ViewerL10n.presetUnavailable(.rawData, pointCloud: false) == String(localized: ViewerL10n.rawDataDeleted))
        let failure = ImportModel.Failure.unsupportedFeature("KHR_draco_mesh_compression")
        #expect(ViewerL10n.title(of: failure).key == ViewerL10n.unsupportedFeatureTitle.key)
        #expect(ViewerL10n.message(of: failure, fileName: "car.glb").key == ViewerL10n.unsupportedFeatureMessage("car.glb", "x").key)
    }
}
