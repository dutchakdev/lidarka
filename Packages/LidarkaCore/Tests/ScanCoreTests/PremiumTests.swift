import Testing
@testable import ScanCore

@Suite("Supporters: the gate and where support shows")
struct PremiumTests {
    @Test func premiumFeaturesAreForSupportersOnly() {
        for feature in PremiumFeature.allCases {
            #expect(!feature.isUnlocked(isSupporter: false), "\(feature)")
            #expect(feature.isUnlocked(isSupporter: true), "\(feature)")
        }
    }

    /// Decision 3 (2026-12-06): only the on-device AI may be gated. A new case here is a product
    /// decision, not a code change: update docs/02-product-plan.md (P1) with it.
    @Test func onlyTheOnDeviceAIIsGated() {
        #expect(PremiumFeature.allCases == [.aiRefinement])
    }

    @Test func aSupporterSeesTheBadgeOthersSeeTheOffer() {
        #expect(SupportEntry(owned: []) == .offer)
        #expect(!SupportEntry(owned: []).showsBadge)
        #expect(SupportEntry(owned: []).tier == nil)
        #expect(SupportEntry(owned: [.supporter]) == .supporter(.supporter))
        #expect(SupportEntry(owned: [.supporter]).showsBadge)
    }

    /// The owner's decision of 2026-12-11: four tiers, cheapest first, the same thanks for each; the
    /// badge names the highest owned.
    @Test func fourTiersTheBadgeNamesTheHighestOwned() {
        #expect(SupportTier.allCases == [.patron, .supporter, .hero, .magnate])
        #expect(SupportTier.allCases.sorted() == SupportTier.allCases)
        #expect(SupportTier.patron < .supporter && .supporter < .hero && .hero < .magnate)
        #expect(SupportTier.allCases.map(\.badge) == ["PATRON ♥", "SUPPORTER ♥", "HERO ♥", "MAGNATE ♥"])
        #expect(SupportEntry(owned: [.patron, .hero]) == .supporter(.hero))
        #expect(SupportEntry(owned: [.magnate, .patron, .supporter]).tier == .magnate)
        #expect(SupportTier.highest(of: [SupportTier]()) == nil)
        // Every tier is the same gate.
        for tier in SupportTier.allCases {
            #expect(SupportEntry(owned: [tier]).showsBadge)
        }
    }

    /// `<bundle id>.<tier>`: the first tier keeps the product already in App Store Connect
    /// (`com.dutchakdev.lidarka.supporter`); a fork gets its own.
    @Test func productIDsFollowTheBundleID() {
        let official = "com.dutchakdev.lidarka"
        #expect(SupportTier.allCases.map { $0.productID(bundleID: official) } == [
            "com.dutchakdev.lidarka.patron", "com.dutchakdev.lidarka.supporter",
            "com.dutchakdev.lidarka.hero", "com.dutchakdev.lidarka.magnate",
        ])
        #expect(SupportTier.hero.productID(bundleID: "org.example.fork") == "org.example.fork.hero")
        for tier in SupportTier.allCases {
            #expect(SupportTier(productID: tier.productID(bundleID: official), bundleID: official) == tier)
        }
        #expect(SupportTier(productID: "org.example.fork.hero", bundleID: official) == nil)
        #expect(SupportTier(productID: "com.dutchakdev.lidarka.missing", bundleID: official) == nil)
    }
}
