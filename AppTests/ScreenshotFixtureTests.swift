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

/// The `support` route's offer: the fixture's price, never StoreKit.
@MainActor
@Suite("Screenshot mode: the supporter offer", .timeLimit(.minutes(1)))
struct ScreenshotSupportOfferTests {
    @Test func thePriceIsTheStoreKitConfigurationsInTheAppsLanguage() throws {
        let data = try Data(contentsOf: SupportStoreTests.configuration)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let product = try #require((object["products"] as? [[String: Any]])?.first)
        let configured = try #require((product["displayPrice"] as? String).flatMap { Decimal(string: $0) })
        #expect(Decimal(ScreenshotFixture.supporterPriceCents) / 100 == configured)

        // ICU puts a no-break space between the number and the symbol.
        func plain(_ price: String) -> String {
            price.replacingOccurrences(of: "\u{00A0}", with: " ").replacingOccurrences(of: "\u{202F}", with: " ")
        }
        #expect(plain(ScreenshotFixture.supporterPrice(locale: Locale(identifier: "en_US"))) == "$4.99")
        #expect(plain(ScreenshotFixture.supporterPrice(locale: Locale(identifier: "uk_UA"))) == "4,99 $")
    }

    @Test func theStoreOffersWithoutStoreKitToSomeoneWhoHasntSupported() async {
        let store = SupportStore(defaults: SupportStoreTests.isolatedDefaults())
        store.showScreenshotSupporter(price: "$4.99")
        #expect(store.isSupporter)

        store.showScreenshotOffer(price: "$4.99")
        #expect(store.offer == .available(price: "$4.99"))
        #expect(!store.isSupporter)
        #expect(store.hasCheckedEntitlements)
        // No product: the button buys nothing and the library's prompt never shows.
        #expect(store.product == nil)
        #expect(!store.canOffer)
        await store.purchase { _ in
            Issue.record("the screenshot offer has no product, so nothing is bought")
            throw CancellationError()
        }
        #expect(store.activity == .idle)
    }

    @Test func theSupporterStateShowsTheBadgeWithoutStoreKit() {
        let store = SupportStore(defaults: SupportStoreTests.isolatedDefaults())
        #expect(store.entry == .offer)
        #expect(!store.unlocks(.aiRefinement))

        store.showScreenshotSupporter(price: "$4.99")
        #expect(store.isSupporter)
        #expect(store.entry == .supporter)
        #expect(store.entry.showsBadge)
        #expect(store.unlocks(.aiRefinement))
        #expect(!store.canOffer)
        #expect(store.product == nil)

        store.showScreenshotOffer(price: "$4.99")
        #expect(store.entry == .offer)
    }
}
