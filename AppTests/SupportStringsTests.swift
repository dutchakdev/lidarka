import Foundation
import ScanCore
import Testing
@testable import Lidarka

/// The supporter purchase's catalog (`App/Support/Support.xcstrings`, table `Support`): the same
/// checks as the capture and viewer catalogs, plus the owner's copy word for word.
@Suite("Support strings: en source, uk translation")
struct SupportStringsTests {
    typealias Catalog = CaptureStringsTests.Catalog

    enum Sources {
        static let catalog = CaptureStringsTests.Sources.repository.appending(path: "App/Support/Support.xcstrings")
        static let strings = CaptureStringsTests.Sources.repository.appending(path: "App/Support/SupportL10n.swift")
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
        #expect(catalog.strings.count == SupportL10n.all.count)
        for key in catalog.strings.keys.sorted() {
            let unit = try #require(catalog.localization(key, "uk")?.stringUnit, "\(key): no uk string")
            #expect(unit.state == "translated", "\(key)")
            #expect(!unit.value.isEmpty, "\(key)")
            #expect(CaptureStringsTests.placeholders(in: unit.value) == CaptureStringsTests.placeholders(in: key), "\(key)")
        }
    }

    @Test func codeAndCatalogHoldTheSameKeys() throws {
        let catalogKeys = Set(try Self.catalog().strings.keys)
        let codeKeys = SupportL10n.all.map(\.key)
        #expect(Set(codeKeys).count == codeKeys.count, "a string is listed twice in SupportL10n.all")
        for key in codeKeys where !catalogKeys.contains(key) {
            Issue.record("\(key) is used in code but missing from the catalog")
        }
        for key in catalogKeys.subtracting(codeKeys) {
            Issue.record("\(key) is in the catalog but not in SupportL10n.all")
        }
        #expect(SupportL10n.all.allSatisfy { $0.table == SupportL10n.table })
    }

    @Test func allListsEveryDefinition() throws {
        let source = try String(contentsOf: Sources.strings, encoding: .utf8)
        let definitions = source.components(separatedBy: "LocalizedStringResource(").count - 1
        #expect(definitions == SupportL10n.all.count)
    }

    @Test(arguments: SupportL10n.all.indices)
    func bundleResolvesUkrainian(_ index: Int) {
        let resource = SupportL10n.all[index]
        let ukrainian = Self.uk(resource)
        #expect(!ukrainian.isEmpty)
        let same = SupportL10n.sameInEveryLanguage.contains { $0.key == resource.key }
        #expect(same || ukrainian != Self.en(resource), "\(resource.key) resolves to English in uk")
    }

    /// The supporter's badge and thanks (the owner's decisions of 2026-12-06 and 2026-12-11): the
    /// highest tier's «HERO ♥», the same in both languages and outside the catalog, never «PREMIUM».
    @Test func badgeCopy() throws {
        #expect(SupportL10n.sameInEveryLanguage.isEmpty)
        #expect(SupportTier.allCases.map(\.badge) == ["PATRON ♥", "SUPPORTER ♥", "HERO ♥", "MAGNATE ♥"])
        #expect(Self.en(SupportL10n.thanksForSupport) == "Thank you for your support")
        #expect(Self.uk(SupportL10n.thanksForSupport) == "Дякуємо за підтримку")
        #expect(Self.en(SupportL10n.badgeLabel(.supporter)) == "Lidarka supporter, thank you")
        #expect(Self.uk(SupportL10n.badgeLabel(.supporter)) == "Підтримувач Lidarka, дякуємо")
        #expect(Self.uk(SupportL10n.badgeLabel(.hero)) == "Герой Lidarka, дякуємо")
        #expect(Set(SupportTier.allCases.map { Self.en(SupportL10n.badgeLabel($0)) }).count == SupportTier.allCases.count)
        let text = try String(contentsOf: Sources.catalog, encoding: .utf8)
        #expect(!text.contains("PREMIUM") && !text.contains("Premium"))
    }

    /// The four tiers' names (the owner's decision of 2026-12-11), and the one line that says they
    /// all get the same thanks.
    @Test func tierCopy() {
        #expect(SupportTier.allCases.map { Self.en(SupportL10n.name($0)) } == ["Patron", "Supporter", "Hero", "Magnate"])
        #expect(SupportTier.allCases.map { Self.uk(SupportL10n.name($0)) } == ["Патрон", "Підтримувач", "Герой", "Магнат"])
        #expect(Self.en(SupportL10n.tiersNote) == "Every tier gets the same thanks. Your badge shows the highest tier you have.")
        #expect(Self.uk(SupportL10n.tiersTitle) == "Рівні підтримки")
        #expect(Self.uk(SupportL10n.owned) == "Ваш")
    }

    /// The owner's copy (2026-12-05), word for word; the price always comes from StoreKit.
    @Test func theOwnersCopy() {
        #expect(Self.en(SupportL10n.pitch) == "Lidarka is free for everyone, and it stays that way. Every core feature works without buying anything. If Lidarka is useful to you, a one-time contribution helps the project grow: new scan modes, AI tools to clean up and complete models.")
        #expect(Self.uk(SupportL10n.pitch) == "Lidarka безкоштовна для всіх і такою залишиться. Усі основні функції працюють без покупок. Якщо застосунок вам корисний, разова підтримка допоможе проєкту рости: нові режими, AI-інструменти для очищення й доповнення моделей.")
        #expect(Self.uk(SupportL10n.restore) == "Відновити покупки")
        #expect(Self.uk(SupportL10n.pendingTitle) == "Очікує схвалення")
        #expect(Self.uk(SupportL10n.thanksTitle) == "Дякуємо! Ви підтримуєте Lidarka.")
        #expect(Self.uk(SupportL10n.supportProject) == "Підтримати проєкт")
        #expect(Self.uk(SupportL10n.youSupport) == "Ви підтримуєте Lidarka ♥")
        #expect(Self.uk(SupportL10n.promptTitle) == "Подобається Lidarka? Підтримайте проєкт")
        #expect(Self.uk(SupportL10n.learnMore) == "Детальніше")
    }

    /// The supporters' section (the owner's decisions of 2026-12-06). Supporters see the roadmap and
    /// can suggest a feature, so the copy that ships no longer says the purchase unlocks nothing, and
    /// it names no future feature as something to buy.
    @Test func supportersCopy() throws {
        #expect(Self.uk(SupportL10n.forSupporters) == "Для підтримувачів")
        #expect(Self.en(SupportL10n.forSupporters) == "For supporters")
        #expect(Self.uk(SupportL10n.experimentalAppearHere) == "Експериментальні функції з'являтимуться тут")
        #expect(Self.uk(SupportL10n.suggestFeature) == "Запропонувати функцію")
        #expect(Self.en(SupportL10n.suggestFeature) == "Suggest a feature")
        #expect(Self.uk(SupportL10n.mailSubject) == "Lidarka: запит на функцію")
        #expect(Self.en(SupportL10n.mailSubject) == "Lidarka: feature request")
        #expect(Self.uk(SupportL10n.roadmap) == "Родмап")
        let stages = [SupportL10n.stageNow, SupportL10n.stageNext, SupportL10n.stageLater].map { Self.uk($0) }
        #expect(stages == ["Зараз", "Далі", "Пізніше"])
        #expect(Self.uk(SupportL10n.supportersSee) == "Підтримувачі бачать родмап і можуть запропонувати функцію.")
        #expect(Self.en(SupportL10n.smallPrint) == "A one-time purchase that supports development. Every core feature stays free.")
        #expect(Self.uk(SupportL10n.smallPrint) == "Разова покупка, що підтримує розробку. Усі основні функції лишаються безкоштовними.")
        // The roadmap screen says first that it is a plan, not a promise, and not what support buys.
        #expect(Self.en(SupportL10n.roadmapNote).hasPrefix("This is a plan, not a promise"))
        #expect(Self.uk(SupportL10n.roadmapNote).hasPrefix("Це план, а не обіцянка"))

        let text = try String(contentsOf: Sources.catalog, encoding: .utf8)
        for claim in ["unlocks nothing", "Unlocks nothing", "Нічого не відкриває", "нічого не відкриває", "Nothing changes in the app"] {
            #expect(!text.contains(claim), "Support.xcstrings still says «\(claim)»")
        }
        for line in [SupportL10n.supportersSee, SupportL10n.smallPrint, SupportL10n.aboutDetail, SupportL10n.experimentalAppearHere] {
            for language in [Self.en(line), Self.uk(line)] {
                #expect(!language.contains("AI"), "\(line.key) names a future feature")
            }
        }
    }

    /// The app no longer calls itself open source anywhere a person can read.
    @Test func noOpenSourceClaims() throws {
        let catalogs = ["App/Localizable.xcstrings", "App/Viewer/Viewer.xcstrings", "App/Support/Support.xcstrings",
                        "App/Capture/Capture.xcstrings", "App/InfoPlist.xcstrings"]
        for path in catalogs {
            let text = try String(contentsOf: CaptureStringsTests.Sources.repository.appending(path: path), encoding: .utf8)
            for claim in ["open source", "Open source", "Apache", "відкритий код", "Відкритий код", "GitHub Sponsors"] {
                #expect(!text.contains(claim), "\(path) still says «\(claim)»")
            }
        }
    }
}

/// Support is the in-app purchase only (the owner's decision of 2026-12-06): no supporter codes, no
/// Patreon, no `lidarka://` link left in what the app ships.
@Suite("Support: the purchase only")
struct SupportPurchaseOnlyTests {
    @Test func noCodesOrPatreonInTheCatalogs() throws {
        let catalogs = ["App/Localizable.xcstrings", "App/Support/Support.xcstrings", "App/InfoPlist.xcstrings"]
        for path in catalogs {
            let text = try String(contentsOf: CaptureStringsTests.Sources.repository.appending(path: path), encoding: .utf8)
            for word in ["Patreon", "supporter code", "Supporter code", "код підтримки", "Код підтримки"] {
                #expect(!text.contains(word), "\(path) still says «\(word)»")
            }
        }
    }

    @Test func noURLSchemeForCodes() throws {
        let spec = try String(
            contentsOf: CaptureStringsTests.Sources.repository.appending(path: "project.yml"), encoding: .utf8)
        #expect(!spec.contains("CFBundleURLTypes"))
        #expect(!spec.contains("CFBundleURLSchemes"))
    }
}

@MainActor
@Suite("Lidarka's licence")
struct LidarkaLicenseTests {
    @Test func theBundledTextIsPolyFormPerimeter() {
        #expect(LicenseScreen.text.hasPrefix("# PolyForm Perimeter License 1.0.1"))
        #expect(LicenseScreen.text.contains("https://polyformproject.org/licenses/perimeter/1.0.1"))
        #expect(LidarkaLicense.name == "PolyForm Perimeter 1.0.1")
    }
}
