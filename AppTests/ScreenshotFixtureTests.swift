import Foundation
import MeshCore
import ScanCore
import Testing
@testable import Lidarka

@Suite("Screenshot mode")
struct ScreenshotFixtureTests {
    @Test func launchArgumentsChooseTheAppearanceAndTheScreen() {
        #expect(ScreenshotFixture.parse(["Lidarka"]) == nil)
        #expect(ScreenshotFixture.parse(["Lidarka", "-LKScreenshotFixture", "sepia"]) == nil)
        #expect(ScreenshotFixture.parse(["Lidarka", "-LKScreenshotFixture"]) == nil)
        #expect(ScreenshotFixture.parse(["Lidarka", "-LKScreenshotFixture", "dark"])
            == ScreenshotFixture.Request(appearance: .dark, route: .library))
        #expect(ScreenshotFixture.parse(["Lidarka", "-LKScreenshotRoute", "export", "-LKScreenshotFixture", "light"])
            == ScreenshotFixture.Request(appearance: .light, route: .export))
        // An unknown screen opens the library.
        #expect(ScreenshotFixture.parse(["Lidarka", "-LKScreenshotFixture", "light", "-LKScreenshotRoute", "nope"])?.route == .library)
    }

    @Test func aSupporterOnlyWhenAsked() {
        #expect(ScreenshotFixture.parse(["Lidarka", "-LKScreenshotFixture", "light"])?.supporter == false)
        #expect(ScreenshotFixture.parse(["Lidarka", "-LKScreenshotFixture", "light", "-LKScreenshotSupporter", "no"])?.supporter == false)
        #expect(ScreenshotFixture.parse(["Lidarka", "-LKScreenshotFixture", "dark", "-LKScreenshotRoute", "settings", "-LKScreenshotSupporter", "yes"])
            == ScreenshotFixture.Request(appearance: .dark, route: .settings, supporter: true))
        // The flag alone is not screenshot mode.
        #expect(ScreenshotFixture.parse(["Lidarka", "-LKScreenshotSupporter", "yes"]) == nil)
    }

    @Test func eachRouteStartsOnItsScreen() {
        let vase = FixtureLibrary.vaseID
        #expect(ScreenshotFixture.start(for: .library) == AppStart(turntable: false))
        #expect(ScreenshotFixture.start(for: .details).details == vase)
        #expect(ScreenshotFixture.start(for: .viewer).path == [.viewer(vase)])
        #expect(ScreenshotFixture.start(for: .export).export == vase)
        #expect(ScreenshotFixture.start(for: .about).path == [.settings, .about])
        #expect(ScreenshotFixture.start(for: .support).path == [.settings, .support])
        #expect(ScreenshotFixture.start(for: .roadmap).path == [.settings, .support, .roadmap])
        #expect(ScreenshotFixture.parse(["Lidarka", "-LKScreenshotFixture", "dark", "-LKScreenshotRoute", "support"])
            == ScreenshotFixture.Request(appearance: .dark, route: .support))
        #expect(ScreenshotFixture.start(for: .processing).path == [.processing])
        #expect(ScreenshotFixture.start(for: .onboarding3).onboardingPage == 2)
        #expect(ScreenshotFixture.start(for: .plan).plan == FixtureLibrary.roomID)
        #expect(ScreenshotFixture.start(for: .scale).scale == vase && ScreenshotFixture.start(for: .scale).scaleMarks.count == 2)
        #expect(ScreenshotFixture.start(for: .unsized).path == [.viewer(FixtureLibrary.fromPhotos.id)])
        let turning = ScreenshotFixture.Route.allCases.filter { ScreenshotFixture.start(for: $0).turntable }
        #expect(turning.isEmpty)
    }

    @Test func theFixtureIsALibraryTheAppReads() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "fixture-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let device = CaptureDevice(model: "iPhone18,2", systemVersion: "27.2", tier: .full)
        try FixtureLibrary.seed(in: root, scans: FixtureLibrary.full, device: device, language: .uk)

        let snapshot = try ScanLibrary(root: root).load()
        #expect(snapshot.unreadable.isEmpty)
        #expect(snapshot.items.count == FixtureLibrary.full.count)
        let statuses = Dictionary(grouping: snapshot.items, by: \.manifest.status).mapValues(\.count)
        #expect(statuses[.processing] == 1 && statuses[.captured] == 1 && statuses[.failed] == 1)
        let withoutThumbnail = snapshot.items.filter { !$0.hasThumbnail }
        #expect(withoutThumbnail.isEmpty)
        let vase = try #require(snapshot.items.first { $0.manifest.id == FixtureLibrary.vaseID })
        #expect(vase.manifest.name == "Керамічна ваза")
        #expect(vase.availableModel?.triangles == DemoModel.vase().triangleCount)
        // Sparse frames: gigabytes on paper.
        #expect(vase.usage.raw == 186 * 6_050_000)
        let imported = snapshot.items.filter { $0.manifest.origin?.kind == .imported }
        #expect(imported.count == 1)
    }

    @Test func theAIRoutesOpenTheSofa() {
        let sofa = FixtureAICleanup.sofaID
        #expect(ScreenshotFixture.start(for: .ai).path == [.viewer(sofa)])
        #expect(ScreenshotFixture.start(for: .ai).aiCleanup == AICleanupStart(scan: sofa))
        #expect(ScreenshotFixture.start(for: .versions).details == sofa)
        #expect(ScreenshotFixture.start(for: .versions).detailsShowsVersions)
        #expect(ScreenshotFixture.start(for: .details).detailsShowsVersions == false)
        #expect(ScreenshotFixture.Route.allCases.filter(\.showsAICleanup) == [.ai, .versions])
        #expect(ScreenshotFixture.parse(["Lidarka", "-LKScreenshotFixture", "light", "-LKScreenshotRoute", "ai", "-LKScreenshotSupporter", "yes"])
            == ScreenshotFixture.Request(appearance: .light, route: .ai, supporter: true))
    }

    /// «Синій диван»: the app's own cleanup on the synthetic sofa, saved as the app saves a run.
    @Test func theAIScanIsTheCleanupsRunOnTheSyntheticSofa() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "fixture-ai-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let device = CaptureDevice(model: "iPhone18,2", systemVersion: "27.2", tier: .full)
        let run = try FixtureAICleanup.seed(in: root, device: device, language: .en)

        let snapshot = try ScanLibrary(root: root).load()
        #expect(snapshot.unreadable.isEmpty)
        let sofa = try #require(snapshot.items.first { $0.manifest.id == FixtureAICleanup.sofaID })
        #expect(sofa.manifest.name == "Blue sofa" && sofa.manifest.mode == .quickLidar && sofa.manifest.status == .ready)
        #expect(sofa.frames == FixtureAICleanup.keyframes && sofa.hasRawData && sofa.hasThumbnail)
        // The original and the AI version, current: what the run saved.
        let versions = sofa.versions
        #expect(versions.map(\.kind) == [.original, .aiObject])
        #expect(versions.map(\.isCurrent) == [false, true])
        #expect(run.saved == sofa.availableModel)
        #expect(sofa.availableModel?.textureSize == FixtureAICleanup.textureSide)
        #expect(sofa.availableModel?.accuracyMillimetres == FixtureAICleanup.lidarMatch)
        // A cut-out: most of the scan was the room around the sofa, but far from all of it.
        #expect(run.summary.route == .object && run.summary.outcome == .cutOut)
        #expect(run.summary.removedShare > 0.4 && run.summary.removedShare < 0.9, "\(run.summary.removedShare)")
        // The sofa is 2 m wide, and nothing of the room is left beside it.
        let size = try #require(sofa.availableModel?.dimensionsMillimetres)
        #expect(abs(size.x - 2_000) < 60 && size.y < 1_000 && size.z < 1_000, "\(size)")
        // A supporter could run AI cleanup on it: the raw data and the original are there.
        #expect(AICleanupAvailability(sofa, isSupporter: true, isOn: true, scope: .everything) == .ready)
    }

    @Test func thumbnailsAreTheSamePixelsEveryTime() {
        let first = FixtureRenderer.render(.gardenTable)
        #expect(first.width == FixtureRenderer.size && first.height == FixtureRenderer.size)
        #expect(first.isOpaque)
        #expect(FixtureRenderer.render(.gardenTable) == first)
    }

    @Test func everyObjectMakesAModel() throws {
        for object in FixtureObject.allCases where object != .vase {
            let mesh = try object.modelMesh()
            #expect(mesh.triangleCount > 0, "\(object)")
        }
    }
}

/// The `support` route's offer: the fixture's prices, never StoreKit.
@MainActor
@Suite("Screenshot mode: the supporter offer", .timeLimit(.minutes(1)))
struct ScreenshotSupportOfferTests {
    static func configuredProducts() throws -> [[String: Any]] {
        let data = try Data(contentsOf: SupportStoreTests.configuration)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try #require(object["products"] as? [[String: Any]])
    }

    /// ICU puts a no-break space between the number and the symbol.
    static func plain(_ price: String) -> String {
        price.replacingOccurrences(of: "\u{00A0}", with: " ").replacingOccurrences(of: "\u{202F}", with: " ")
    }

    @Test func thePricesAreTheStoreKitConfigurationsInTheAppsLanguage() throws {
        let products = try Self.configuredProducts()
        for tier in SupportTier.allCases {
            let product = try #require(products.first { $0["productID"] as? String == SupportProduct.id(tier) }, "\(tier)")
            let configured = try #require((product["displayPrice"] as? String).flatMap { Decimal(string: $0) })
            let cents = try #require(ScreenshotFixture.tierPriceCents[tier])
            #expect(Decimal(cents) / 100 == configured, "\(tier)")
        }
        let en = ScreenshotFixture.tierPrices(locale: Locale(identifier: "en_US")).mapValues(Self.plain)
        let uk = ScreenshotFixture.tierPrices(locale: Locale(identifier: "uk_UA")).mapValues(Self.plain)
        #expect(en[.supporter] == "$4.99" && en[.patron] == "$0.99" && en[.hero] == "$9.99")
        #expect(uk[.supporter] == "4,99 $" && uk[.patron] == "0,99 $" && uk[.hero] == "9,99 $")
        #expect(en.count == SupportTier.allCases.count && uk.count == SupportTier.allCases.count)
    }

    /// The local StoreKit configuration is the App Store Connect products (docs/release/app-store.md):
    /// the four tiers' ids, type and texts within ASC's limits (Display Name 30, Description 45).
    @Test func theStoreKitProductsAreTheAppStoreConnectOnes() throws {
        let products = try Self.configuredProducts()
        #expect(products.compactMap { $0["productID"] as? String } == [
            "com.dutchakdev.lidarka.patron", "com.dutchakdev.lidarka.supporter",
            "com.dutchakdev.lidarka.hero", "com.dutchakdev.lidarka.magnate",
        ])
        #expect(products.compactMap { $0["productID"] as? String }
            == SupportTier.allCases.map { SupportProduct.id($0, bundleID: SupportProduct.officialBundleID) })
        for product in products {
            #expect(product["type"] as? String == "NonConsumable")
            #expect(product["familyShareable"] as? Bool == false)
            let localizations = try #require(product["localizations"] as? [[String: String]])
            #expect(Set(localizations.compactMap { $0["locale"] }) == ["en_US", "uk"])
            for localization in localizations {
                let name = localization["displayName"] ?? "", description = localization["description"] ?? ""
                #expect(!name.isEmpty && name.count <= 30, "\(name)")
                #expect(!description.isEmpty && description.count <= 45, "\(description)")
            }
        }
    }

    @Test func theStoreOffersWithoutStoreKitToSomeoneWhoHasntSupported() async {
        let store = SupportStore(defaults: SupportStoreTests.isolatedDefaults())
        let prices = ScreenshotFixture.tierPrices(locale: Locale(identifier: "en_US"))
        store.showScreenshotSupporter(owned: ScreenshotFixture.supporterTiers, prices: prices)
        #expect(store.isSupporter)

        store.showScreenshotOffer(prices: prices)
        #expect(store.offer.price(.supporter) == prices[.supporter])
        #expect(store.offer.price(.magnate) == prices[.magnate])
        #expect(!store.isSupporter)
        #expect(store.hasCheckedEntitlements)
        // No products: the buttons buy nothing and the library's prompt never shows.
        #expect(store.products.isEmpty)
        #expect(!store.canOffer)
        await store.purchase(.hero) { _ in
            Issue.record("the screenshot offer has no product, so nothing is bought")
            throw CancellationError()
        }
        #expect(store.activity == .idle)
    }

    /// The fixture's supporter: a Patron who moved up to Hero, so the badge reads HERO ♥.
    @Test func theSupporterStateShowsTheHighestTiersBadgeWithoutStoreKit() {
        let store = SupportStore(defaults: SupportStoreTests.isolatedDefaults())
        #expect(store.entry == .offer)
        #expect(!store.unlocks(.aiRefinement))

        store.showScreenshotSupporter(owned: ScreenshotFixture.supporterTiers, prices: ScreenshotFixture.tierPrices())
        #expect(ScreenshotFixture.supporterTiers == [.patron, .hero])
        #expect(store.isSupporter)
        #expect(store.entry == .supporter(.hero))
        #expect(store.entry.showsBadge)
        #expect(store.unlocks(.aiRefinement))
        #expect(!store.canOffer)
        #expect(store.products.isEmpty)
        // The tiers not owned keep their prices, for the supporters' section.
        #expect(store.offer.price(.magnate) != nil)

        store.showScreenshotOffer(prices: ScreenshotFixture.tierPrices())
        #expect(store.entry == .offer)
    }
}
