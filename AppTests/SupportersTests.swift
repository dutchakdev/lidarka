import Foundation
import ScanCore
import Testing
@testable import Lidarka

/// «Для підтримувачів» (the owner's decisions of 2026-12-06): who sees it, the feature request's
/// email, the bundled roadmap. The purchase itself, with StoreKit Test: `SupportStoreTests`.
@MainActor
@Suite("Supporters' section")
struct SupportersTests {
    @Test func theSectionFollowsTheEntitlement() {
        let store = SupportStore(defaults: SupportStoreTests.isolatedDefaults())
        #expect(!store.entry.showsSupportersSection)
        store.showScreenshotSupporter(owned: [.supporter], prices: [.supporter: "$4.99"])
        #expect(store.entry.showsSupportersSection)
        store.showScreenshotOffer(prices: [.supporter: "$4.99"])
        #expect(!store.entry.showsSupportersSection)
    }

    /// AI cleanup is the experimental feature while its `ReleaseScope` switch is on: a supporter has
    /// it at once (the switch is on until they turn it off), nobody else does.
    @Test func aiCleanupIsTheExperimentalFeature() {
        #expect(ExperimentalFeature.inThisBuild.map(\.feature) == [.aiRefinement])
        let off = ReleaseScope(roomMode: false, macApp: false, aiProcessing: false)
        #expect(ExperimentalFeature.shipping(in: off).isEmpty)

        let defaults = SupportStoreTests.isolatedDefaults()
        let store = SupportStore(defaults: defaults)
        #expect(!store.isActive(.aiRefinement, defaults: defaults))
        store.showScreenshotSupporter(owned: [.supporter], prices: [.supporter: "$4.99"])
        #expect(store.unlocks(.aiRefinement))
        #expect(store.isActive(.aiRefinement, defaults: defaults))
        defaults.set(false, forKey: PremiumFeature.aiRefinement.settingKey)
        #expect(!store.isActive(.aiRefinement, defaults: defaults))
        defaults.set(true, forKey: PremiumFeature.aiRefinement.settingKey)
        #expect(store.isActive(.aiRefinement, defaults: defaults))
    }

    /// The prompt in the app's language, then the version and build, the commit and the device
    /// model: nothing else.
    @Test func theMailCarriesThePromptAndTheBuildOnly() throws {
        let mail = FeatureRequestMail.current()
        #expect(FeatureRequestMail.recipient == "lidarka@aws.ci")
        #expect(mail.subject == String(localized: SupportL10n.mailSubject))
        let lines = mail.body.components(separatedBy: "\n")
        #expect(lines == [
            String(localized: SupportL10n.mailPrompt), "", "", "", "—",
            "Lidarka \(BuildInfo.version) (\(BuildInfo.build))",
            "Commit \(BuildInfo.commit)",
            "Device \(DeviceProbe.modelIdentifier())",
        ])
        let url = try #require(mail.mailtoURL)
        #expect(url.scheme == "mailto")
    }

    @Test func theBundledRoadmapReadsInBothLanguages() throws {
        let en = try #require(RoadmapScreen.bundled(language: "en"))
        let uk = try #require(RoadmapScreen.bundled(language: "uk"))
        #expect(en.language == "en" && uk.language == "uk")
        for stage in Roadmap.Stage.allCases {
            #expect(!en.items(stage).isEmpty, "\(stage)")
            #expect(en.items(stage).map(\.id) == uk.items(stage).map(\.id), "\(stage)")
        }
        // The content of docs/02-product-plan.md (2026-12-24), with AI cleanup in this release.
        #expect(en.items(.now).map(\.title) == ["Lidarka 1.0", "Models from photos and plans", "AI cleanup, early access"])
        #expect(en.items(.next).map(\.title) == ["Rooms", "Measure", "Mac companion"])
        #expect(en.items(.later).map(\.title) == ["AI tools for models"])
        #expect(uk.items(.now).map(\.title) == ["Lidarka 1.0", "Моделі з фото і плани", "AI-обробка, ранній доступ"])

        // A release without it: the plan says it is being tested.
        let off = ReleaseScope(roomMode: false, macApp: false, aiProcessing: false)
        let enOff = try #require(RoadmapScreen.bundled(language: "en", scope: off))
        let ukOff = try #require(RoadmapScreen.bundled(language: "uk", scope: off))
        #expect(enOff.items(.now).map(\.title) == ["Lidarka 1.0", "Models from photos and plans", "On-device AI, experimental"])
        #expect(ukOff.items(.now).map(\.title) == ["Lidarka 1.0", "Моделі з фото і плани", "AI на пристрої, експериментально"])
        #expect(enOff.items(.now).map(\.id) == ukOff.items(.now).map(\.id))
    }

    /// The app ships the repository's source as it is.
    @Test func theBundleCarriesTheRepositorysRoadmap() throws {
        let bundled = try #require(Bundle.main.url(forResource: "Roadmap", withExtension: "json"))
        let source = CaptureStringsTests.Sources.repository.appending(path: "App/Support/Roadmap.json")
        #expect(try Data(contentsOf: bundled) == Data(contentsOf: source))
    }
}
