import Testing
@testable import ScanCore

@Suite("Lidarka Premium: the gate and where support shows")
struct PremiumTests {
    @Test func premiumFeaturesAreForSupportersOnly() {
        for feature in PremiumFeature.allCases {
            #expect(!feature.isUnlocked(isSupporter: false), "\(feature)")
            #expect(feature.isUnlocked(isSupporter: true), "\(feature)")
        }
    }

    /// Decision 3 (2026-12-06): only the additional on-device AI processing may be gated. A new case
    /// here is a product decision, not a code change: update docs/02-product-plan.md (P1) with it.
    @Test func onlyTheOnDeviceAIIsGated() {
        #expect(PremiumFeature.allCases == [.aiRefinement])
    }

    @Test func aSupporterSeesTheBadgeOthersSeeTheOffer() {
        #expect(SupportEntry(isSupporter: false) == .offer)
        #expect(!SupportEntry(isSupporter: false).showsBadge)
        #expect(SupportEntry(isSupporter: true) == .premium)
        #expect(SupportEntry(isSupporter: true).showsBadge)
    }
}
