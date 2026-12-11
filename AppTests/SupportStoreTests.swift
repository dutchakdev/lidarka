import Foundation
import ScanCore
import StoreKit
import StoreKitTest
import Synchronization
import Testing
@testable import Lidarka

@Suite("Support tiers' product ids")
struct SupportProductTests {
    @Test func followTheBundleID() {
        #expect(SupportProduct.id(.supporter) == "com.dutchakdev.lidarka.supporter")
        #expect(SupportProduct.id(.hero, bundleID: "org.example.fork") == "org.example.fork.hero")
        #expect(SupportProduct.id(.patron, bundleID: nil) == "com.dutchakdev.lidarka.patron")
        #expect(SupportProduct.id(.magnate, bundleID: "") == "com.dutchakdev.lidarka.magnate")
        #expect(SupportProduct.ids().count == SupportTier.allCases.count)
        #expect(Set(SupportProduct.ids().values).count == SupportTier.allCases.count)
    }

    @Test func theStoreKitConfigurationSellsTheFourTiers() throws {
        let data = try Data(contentsOf: SupportStoreTests.configuration)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let products = try #require(object["products"] as? [[String: Any]])
        #expect(products.compactMap { $0["productID"] as? String } == SupportTier.allCases.map { SupportProduct.id($0) })
        #expect(products.allSatisfy { $0["type"] as? String == "NonConsumable" })
        #expect((object["subscriptionGroups"] as? [Any])?.isEmpty == true)
    }
}


/// A StoreKit call that didn't return in time: the StoreKit Test environment is probably not active
/// (a purchase then falls through to the real App Store and waits for a sign-in that never comes).
struct StoreKitTimedOut: Error, CustomStringConvertible {
    let what: String
    var description: String { "\(what) didn't finish in time: is the StoreKit Test session active?" }
}

/// Resumes its continuation once, whichever of the operation and the deadline comes first.
private final class FirstResult<T: Sendable>: Sendable {
    private let continuation: Mutex<CheckedContinuation<T, any Error>?>

    init(_ continuation: CheckedContinuation<T, any Error>) {
        self.continuation = Mutex(continuation)
    }

    func resume(_ result: Result<T, any Error>) {
        continuation.withLock { pending in
            pending?.resume(with: result)
            pending = nil
        }
    }
}

/// Runs a StoreKit call with a hard deadline. A call that never returns is left behind (it can't be
/// cancelled from here); the test fails with `StoreKitTimedOut` instead of hanging the run.
@MainActor
func bounded<T: Sendable>(
    _ what: String, seconds: Double = 20, _ operation: @escaping @MainActor @Sendable () async throws -> T
) async throws -> T {
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, any Error>) in
        let first = FirstResult(continuation)
        Task { @MainActor in
            do {
                first.resume(.success(try await operation()))
            } catch {
                first.resume(.failure(error))
            }
        }
        Task {
            try? await Task.sleep(for: .seconds(seconds))
            first.resume(.failure(StoreKitTimedOut(what: what)))
        }
    }
}

/// The store against a local StoreKit Test session (`App/Lidarka.storekit`): the four tiers, purchase,
/// an upgrade, cancel, Ask to Buy, refund of one tier, restore, an unavailable product. Serialized: the session is process-wide. Every
/// StoreKit call is `bounded` and every wait for `Transaction.updates` is a bounded poll, so no test
/// can hang the run; the suite also has a time limit. `AppStore.sync()` itself is never called here
/// (it may ask to sign in): restore runs with a stand-in sync, the real one is checked in TestFlight.
@MainActor
@Suite("Supporter purchase with StoreKit Test", .serialized, .timeLimit(.minutes(1)))
struct SupportStoreTests {
    nonisolated static let configuration = CaptureStringsTests.Sources.repository.appending(path: "App/Lidarka.storekit")

    /// A UserDefaults of the test's own, so nothing one test stores reaches another.
    nonisolated static func isolatedDefaults() -> UserDefaults {
        let name = "lidarka.tests.support.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    let session: SKTestSession

    init() throws {
        session = try SKTestSession(contentsOf: Self.configuration)
        session.resetToDefaultState()
        session.disableDialogs = true
        // The session's settings are process-wide: an Ask to Buy test before this one must not leave
        // purchases pending here.
        session.askToBuyEnabled = false
        session.clearTransactions()
    }

    /// What the session holds, for a failure's message: each transaction's product and state.
    func sessionTransactions() -> String {
        session.allTransactions()
            .map { "\($0.productIdentifier) state \($0.state.rawValue)" }
            .joined(separator: "; ")
    }

    /// Waits (up to 5 s) until these tiers are in `Transaction.currentEntitlements`. A purchase made
    /// with `SKTestSession.buyProduct` stays unfinished, as one from another device does until the
    /// app's listener sees it, and StoreKit Test may leave it out of the entitlements until then:
    /// each round finishes the unfinished ones first, as `SupportStore.prepare()` and `restore()` do.
    func entitlementsHold(_ tiers: [SupportTier]) async throws -> Bool {
        let ids = tiers.map { SupportProduct.id($0) }
        return try await bounded("currentEntitlements") { () async -> Bool in
            for _ in 0..<50 {
                for await leftover in Transaction.unfinished {
                    if case .verified(let transaction) = leftover { await transaction.finish() }
                }
                var found: Set<String> = []
                for await entitlement in Transaction.currentEntitlements {
                    if case .verified(let transaction) = entitlement { found.insert(transaction.productID) }
                }
                if ids.allSatisfy(found.contains) { return true }
                try? await Task.sleep(for: .milliseconds(100))
            }
            return false
        }
    }

    /// A store that read the entitlements and loaded the products, without the launch listener, with
    /// its own UserDefaults.
    func preparedStore(
        productIDs: [SupportTier: String] = SupportProduct.ids(), defaults: UserDefaults = SupportStoreTests.isolatedDefaults()
    ) async throws -> SupportStore {
        let store = SupportStore(productIDs: productIDs, defaults: defaults)
        try await bounded("prepare()") { await store.prepare() }
        return store
    }

    /// Waits for an asynchronous update (Transaction.updates) to land, up to 10 s.
    func eventually(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<100 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return condition()
    }

    func purchase(_ store: SupportStore, _ tier: SupportTier = .supporter) async throws {
        try await bounded("purchase") {
            await store.purchase(tier) { product in try await product.purchase() }
        }
    }

    func buyOutsideTheApp(_ tier: SupportTier = .supporter) async throws -> Transaction {
        let session = session
        return try await bounded("SKTestSession.buyProduct") {
            try await session.buyProduct(identifier: SupportProduct.id(tier))
        }
    }

    @Test func loadsTheFourTiersWithTheirPrices() async throws {
        let store = try await preparedStore()
        try #require(store.products.count == SupportTier.allCases.count, "not every tier: is the StoreKit Test session active?")
        for tier in SupportTier.allCases {
            let product = try #require(store.products[tier])
            #expect(product.id == SupportProduct.id(tier))
            #expect(product.type == .nonConsumable)
        }
        guard case .available(let offers) = store.offer else {
            Issue.record("the offer is \(store.offer)")
            return
        }
        #expect(offers.map(\.tier) == SupportTier.allCases)
        let price = try #require(store.offer.price(.supporter))
        #expect(price.contains("4.99") || price.contains("4,99"))
        let hero = try #require(store.offer.price(.hero))
        #expect(hero.contains("9.99") || hero.contains("9,99"))
        #expect(store.hasCheckedEntitlements)
        #expect(!store.isSupporter)
        #expect(store.canOffer)
    }

    @Test func aPurchaseMakesASupporter() async throws {
        let store = try await preparedStore()
        try #require(store.products[.supporter] != nil)
        try await purchase(store)
        #expect(store.activity == .idle)
        #expect(store.isSupporter)
        #expect(store.ownedTiers == [.supporter])
        #expect(store.entry == .supporter(.supporter))
        #expect(!store.canOffer)
        // A new launch sees it in the entitlements.
        let relaunched = try await preparedStore()
        #expect(relaunched.isSupporter)
        #expect(relaunched.ownedTiers == [.supporter])
    }

    /// Any tier is the same thanks; a higher one changes only the badge, and both stay owned.
    @Test func eachTierMakesASupporterAndAHigherOneNamesTheBadge() async throws {
        let store = try await preparedStore()
        try #require(store.products.count == SupportTier.allCases.count)
        try await purchase(store, .patron)
        #expect(store.ownedTiers == [.patron])
        #expect(store.entry == .supporter(.patron))
        #expect(store.unlocks(.aiRefinement))
        try await purchase(store, .hero)
        #expect(store.ownedTiers == [.patron, .hero])
        #expect(store.highestTier == .hero)
        #expect(store.entry == .supporter(.hero))
        // A tier already owned is not bought again.
        await store.purchase(.hero) { _ in
            Issue.record("an owned tier is not bought again")
            throw CancellationError()
        }
        let relaunched = try await preparedStore()
        #expect(relaunched.ownedTiers == [.patron, .hero])
        #expect(relaunched.entry == .supporter(.hero))
    }

    /// A refund takes back the tier refunded, and only it.
    @Test func aRefundTakesBackOnlyThatTier() async throws {
        let store = try await preparedStore()
        store.start()
        _ = try await buyOutsideTheApp(.supporter)
        let magnate = try await buyOutsideTheApp(.magnate)
        try #require(try await entitlementsHold([.supporter, .magnate]), "not in the entitlements: \(sessionTransactions())")
        try await bounded("refreshEntitlements()") { await store.refreshEntitlements() }
        #expect(await eventually { store.ownedTiers == [.supporter, .magnate] })
        #expect(store.entry == .supporter(.magnate))

        try session.refundTransaction(identifier: .init(magnate.id))
        #expect(await eventually { store.ownedTiers == [.supporter] })
        #expect(store.entry == .supporter(.supporter))
        #expect(store.unlocks(.aiRefinement))
    }

    /// The supporters' gate: the purchase unlocks the experimental features and shows the badge and
    /// the supporters' section; a refund takes them back. No feature reads the gate yet.
    @Test func thePurchaseIsThePremiumGate() async throws {
        let store = try await preparedStore()
        try #require(store.products[.supporter] != nil)
        #expect(store.entry == .offer)
        #expect(!store.entry.showsSupportersSection)
        #expect(PremiumFeature.allCases.allSatisfy { !store.unlocks($0) })

        store.start()
        let transaction = try await buyOutsideTheApp()
        #expect(await eventually { store.isSupporter })
        #expect(store.entry == .supporter(.supporter))
        #expect(store.entry.showsSupportersSection)
        #expect(PremiumFeature.allCases.allSatisfy { store.unlocks($0) })

        try session.refundTransaction(identifier: .init(transaction.id))
        #expect(await eventually { !store.isSupporter })
        #expect(store.entry == .offer)
        #expect(!store.entry.showsSupportersSection)
        #expect(!store.unlocks(.aiRefinement))
    }

    @Test func cancellingChangesNothing() async throws {
        let store = try await preparedStore()
        try #require(store.products[.supporter] != nil)
        await store.purchase(.supporter) { _ in .userCancelled }
        #expect(store.activity == .idle)
        #expect(!store.isSupporter)
        await store.purchase(.supporter) { _ in throw StoreKitError.userCancelled }
        #expect(store.activity == .idle)
        #expect(!store.isSupporter)
    }

    @Test func aFailedPurchaseCanBeRetried() async throws {
        let store = try await preparedStore()
        try #require(store.products[.hero] != nil)
        await store.purchase(.hero) { _ in throw StoreKitError.networkError(URLError(.notConnectedToInternet)) }
        #expect(store.activity == .failed(.purchase(.hero)))
        #expect(!store.isSupporter)
        try await purchase(store, .hero)
        #expect(store.activity == .idle)
        #expect(store.ownedTiers == [.hero])
    }

    @Test func askToBuyWaitsForApprovalThenThanks() async throws {
        session.askToBuyEnabled = true
        let store = try await preparedStore()
        try #require(store.products[.supporter] != nil)
        store.start()
        try await purchase(store)
        #expect(store.activity == .pending)
        #expect(!store.isSupporter)

        let pending = try #require(session.allTransactions().first { $0.productIdentifier == SupportProduct.id(.supporter) })
        try session.approveAskToBuyTransaction(identifier: .init(pending.identifier))
        #expect(await eventually { store.isSupporter })
        #expect(store.activity == .idle)
    }

    @Test func aDeclinedAskToBuyStaysPending() async throws {
        session.askToBuyEnabled = true
        let store = try await preparedStore()
        try #require(store.products[.supporter] != nil)
        try await purchase(store)
        #expect(store.activity == .pending)
        let pending = try #require(session.allTransactions().first { $0.productIdentifier == SupportProduct.id(.supporter) })
        try session.declineAskToBuyTransaction(identifier: .init(pending.identifier))
        try await bounded("refreshEntitlements()") { await store.refreshEntitlements() }
        #expect(!store.isSupporter)
    }

    @Test func aRefundEndsTheSupport() async throws {
        let store = try await preparedStore()
        store.start()
        let transaction = try await buyOutsideTheApp()
        #expect(await eventually { store.isSupporter })

        try session.refundTransaction(identifier: .init(transaction.id))
        #expect(await eventually { !store.isSupporter })
        let relaunched = try await preparedStore()
        #expect(!relaunched.isSupporter)
    }

    /// A purchase made while the app was closed (on another device, or an App Store offer code the
    /// owner gifted and the person redeemed in the App Store app): the next launch reads it from
    /// the current entitlements. StoreKit Test can't redeem an offer code itself; the transaction it
    /// makes for the product is the same entitlement.
    @Test func aPurchaseFromOutsideTheAppCountsAtTheNextLaunch() async throws {
        _ = try await buyOutsideTheApp()
        let launched = try await preparedStore()
        #expect(launched.isSupporter)
        #expect(launched.entry == .supporter(.supporter))
    }

    /// The supporter codes of v0.6–v0.7 are gone: the stored one is deleted at launch and counts
    /// for nothing.
    @Test func theRetiredSupporterCodeIsDeletedAtLaunch() async throws {
        let defaults = Self.isolatedDefaults()
        defaults.set(Data("{\"code\":\"07402-0AJM6\"}".utf8), forKey: SupportStore.retiredRedeemedCodeKey)
        let store = try await preparedStore(defaults: defaults)
        #expect(defaults.object(forKey: SupportStore.retiredRedeemedCodeKey) == nil)
        #expect(!store.isSupporter)
        #expect(SupportStore.retiredRedeemedCodeKey == "support.redeemedCode")
    }

    @Test func restoreFindsAPurchaseFromElsewhere() async throws {
        let store = try await preparedStore()
        #expect(!store.isSupporter)
        // Bought on another device (two tiers): this store has not looked since.
        _ = try await buyOutsideTheApp(.patron)
        _ = try await buyOutsideTheApp(.hero)
        try #require(try await entitlementsHold([.patron, .hero]), "not in the entitlements: \(sessionTransactions())")
        try await bounded("restore") { await store.restore { } }
        #expect(store.activity == .idle)
        #expect(store.ownedTiers == [.patron, .hero])
        #expect(store.entry == .supporter(.hero))
        #expect(!store.restoreFoundNothing)
    }

    @Test func restoreSaysWhenThereIsNothing() async throws {
        let store = try await preparedStore()
        try await bounded("restore") { await store.restore { } }
        #expect(store.activity == .idle)
        #expect(!store.isSupporter)
        #expect(store.restoreFoundNothing)
    }

    @Test func aFailedOrCancelledRestore() async throws {
        let store = try await preparedStore()
        await store.restore { throw StoreKitError.networkError(URLError(.timedOut)) }
        #expect(store.activity == .failed(.restore))
        store.dismissFailure()
        #expect(store.activity == .idle)
        await store.restore { throw StoreKitError.userCancelled }
        #expect(store.activity == .idle)
        #expect(!store.restoreFoundNothing)
    }

    @Test func missingProductsAreUnavailableAndNeverOffered() async throws {
        let store = try await preparedStore(productIDs: SupportProduct.ids(bundleID: "com.dutchakdev.lidarka.missing"))
        #expect(store.offer == .unavailable)
        #expect(!store.canOffer)
    }

    /// A tier App Store Connect doesn't have yet is left out; the others are offered.
    @Test func aMissingTierIsLeftOut() async throws {
        var ids = SupportProduct.ids()
        ids[.magnate] = "com.dutchakdev.lidarka.missing"
        let store = try await preparedStore(productIDs: ids)
        guard case .available(let offers) = store.offer else {
            Issue.record("the offer is \(store.offer)")
            return
        }
        #expect(offers.map(\.tier) == [.patron, .supporter, .hero])
        #expect(store.offer.price(.magnate) == nil)
        #expect(store.canOffer)
    }

    @Test func noNetworkIsUnavailableThenLoadsOnRetry() async throws {
        let session = session
        try await bounded("setSimulatedError") {
            try await session.setSimulatedError(.generic(.networkError(URLError(.notConnectedToInternet))), forAPI: .loadProducts)
        }
        let store = try await preparedStore()
        #expect(store.offer == .unavailable)
        #expect(!store.canOffer)
        try await bounded("setSimulatedError(nil)") { try await session.setSimulatedError(nil, forAPI: .loadProducts) }
        try await bounded("loadProducts()") { await store.loadProducts() }
        #expect(store.products.count == SupportTier.allCases.count)
        #expect(store.canOffer)
    }
}
