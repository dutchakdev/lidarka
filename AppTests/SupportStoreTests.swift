import Foundation
import ScanCore
import StoreKit
import StoreKitTest
import Synchronization
import Testing
@testable import Lidarka

@Suite("Supporter product id")
struct SupportProductTests {
    @Test func followsTheBundleID() {
        #expect(SupportProduct.id == "com.dutchakdev.lidarka.supporter")
        #expect(SupportProduct.id(bundleID: "org.example.fork") == "org.example.fork.supporter")
        #expect(SupportProduct.id(bundleID: nil) == "com.dutchakdev.lidarka.supporter")
        #expect(SupportProduct.id(bundleID: "") == "com.dutchakdev.lidarka.supporter")
    }

    @Test func theStoreKitConfigurationSellsIt() throws {
        let data = try Data(contentsOf: SupportStoreTests.configuration)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let products = try #require(object["products"] as? [[String: Any]])
        #expect(products.count == 1)
        #expect(products.first?["productID"] as? String == SupportProduct.id)
        #expect(products.first?["type"] as? String == "NonConsumable")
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

/// The store against a local StoreKit Test session (`App/Lidarka.storekit`): purchase, cancel, Ask to
/// Buy, refund, restore, an unavailable product. Serialized: the session is process-wide. Every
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
        session.clearTransactions()
    }

    /// A store that read the entitlements and loaded the product, without the launch listener, with
    /// its own UserDefaults.
    func preparedStore(
        productID: String = SupportProduct.id, defaults: UserDefaults = SupportStoreTests.isolatedDefaults()
    ) async throws -> SupportStore {
        let store = SupportStore(productID: productID, defaults: defaults)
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

    func purchase(_ store: SupportStore) async throws {
        try await bounded("purchase") {
            await store.purchase { product in try await product.purchase() }
        }
    }

    func buyOutsideTheApp() async throws -> Transaction {
        let session = session
        return try await bounded("SKTestSession.buyProduct") {
            try await session.buyProduct(identifier: SupportProduct.id)
        }
    }

    @Test func loadsTheProductWithItsPrice() async throws {
        let store = try await preparedStore()
        let product = try #require(store.product, "no product: the StoreKit Test session is not active")
        #expect(product.id == SupportProduct.id)
        #expect(product.type == .nonConsumable)
        #expect(product.displayPrice.contains("4.99") || product.displayPrice.contains("4,99"))
        #expect(store.hasCheckedEntitlements)
        #expect(!store.isSupporter)
        #expect(store.canOffer)
    }

    @Test func aPurchaseMakesASupporter() async throws {
        let store = try await preparedStore()
        try #require(store.product != nil)
        try await purchase(store)
        #expect(store.activity == .idle)
        #expect(store.isSupporter)
        #expect(!store.canOffer)
        // A new launch sees it in the entitlements.
        let relaunched = try await preparedStore()
        #expect(relaunched.isSupporter)
    }

    /// The supporters' gate: the purchase unlocks the experimental features and shows the badge and
    /// the supporters' section; a refund takes them back. No feature reads the gate yet.
    @Test func thePurchaseIsThePremiumGate() async throws {
        let store = try await preparedStore()
        try #require(store.product != nil)
        #expect(store.entry == .offer)
        #expect(!store.entry.showsSupportersSection)
        #expect(PremiumFeature.allCases.allSatisfy { !store.unlocks($0) })

        store.start()
        let transaction = try await buyOutsideTheApp()
        #expect(await eventually { store.isSupporter })
        #expect(store.entry == .supporter)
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
        try #require(store.product != nil)
        await store.purchase { _ in .userCancelled }
        #expect(store.activity == .idle)
        #expect(!store.isSupporter)
        await store.purchase { _ in throw StoreKitError.userCancelled }
        #expect(store.activity == .idle)
        #expect(!store.isSupporter)
    }

    @Test func aFailedPurchaseCanBeRetried() async throws {
        let store = try await preparedStore()
        try #require(store.product != nil)
        await store.purchase { _ in throw StoreKitError.networkError(URLError(.notConnectedToInternet)) }
        #expect(store.activity == .failed(.purchase))
        #expect(!store.isSupporter)
        try await purchase(store)
        #expect(store.activity == .idle)
        #expect(store.isSupporter)
    }

    @Test func askToBuyWaitsForApprovalThenThanks() async throws {
        session.askToBuyEnabled = true
        let store = try await preparedStore()
        try #require(store.product != nil)
        store.start()
        try await purchase(store)
        #expect(store.activity == .pending)
        #expect(!store.isSupporter)

        let pending = try #require(session.allTransactions().first { $0.productIdentifier == SupportProduct.id })
        try session.approveAskToBuyTransaction(identifier: .init(pending.identifier))
        #expect(await eventually { store.isSupporter })
        #expect(store.activity == .idle)
    }

    @Test func aDeclinedAskToBuyStaysPending() async throws {
        session.askToBuyEnabled = true
        let store = try await preparedStore()
        try #require(store.product != nil)
        try await purchase(store)
        #expect(store.activity == .pending)
        let pending = try #require(session.allTransactions().first { $0.productIdentifier == SupportProduct.id })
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
        #expect(launched.entry == .supporter)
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
        // Bought on another device: this store has not looked since.
        _ = try await buyOutsideTheApp()
        try await bounded("restore") { await store.restore { } }
        #expect(store.activity == .idle)
        #expect(store.isSupporter)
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

    @Test func aMissingProductIsUnavailableAndNeverOffered() async throws {
        let store = try await preparedStore(productID: "com.dutchakdev.lidarka.missing")
        #expect(store.offer == .unavailable)
        #expect(!store.canOffer)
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
        try await bounded("loadProduct()") { await store.loadProduct() }
        #expect(store.product != nil)
        #expect(store.canOffer)
    }
}
