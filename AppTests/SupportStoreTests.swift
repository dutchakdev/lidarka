import Foundation
import StoreKit
import StoreKitTest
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

/// The store against a local StoreKit Test session (`App/Lidarka.storekit`): purchase, cancel, Ask to
/// Buy, refund, restore, an unavailable product. Serialized: the session is process-wide.
@MainActor
@Suite("Supporter purchase with StoreKit Test", .serialized)
struct SupportStoreTests {
    nonisolated static let configuration = CaptureStringsTests.Sources.repository.appending(path: "App/Lidarka.storekit")

    let session: SKTestSession

    init() throws {
        session = try SKTestSession(contentsOf: Self.configuration)
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()
    }

    /// A store that read the entitlements and loaded the product, without the launch listener. Its
    /// own UserDefaults, so a test's supporter code never leaks into another.
    func preparedStore(defaults: UserDefaults = SupportCodeVerificationTests.isolatedDefaults()) async -> SupportStore {
        let store = SupportStore(codeVerifier: SupportCodeVerificationTests.testVerifier, defaults: defaults)
        await store.prepare()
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

    static func buy(_ product: Product) async throws -> Product.PurchaseResult {
        try await product.purchase()
    }

    @Test func loadsTheProductWithItsPrice() async throws {
        let store = await preparedStore()
        let product = try #require(store.product)
        #expect(product.id == SupportProduct.id)
        #expect(product.type == .nonConsumable)
        #expect(product.displayPrice.contains("4.99") || product.displayPrice.contains("4,99"))
        #expect(store.hasCheckedEntitlements)
        #expect(!store.isSupporter)
        #expect(store.canOffer)
    }

    @Test func aPurchaseMakesASupporter() async throws {
        let store = await preparedStore()
        await store.purchase(using: Self.buy)
        #expect(store.activity == .idle)
        #expect(store.isSupporter)
        #expect(!store.canOffer)
        // A new launch sees it in the entitlements.
        let relaunched = await preparedStore()
        #expect(relaunched.isSupporter)
    }

    @Test func cancellingChangesNothing() async throws {
        let store = await preparedStore()
        await store.purchase { _ in .userCancelled }
        #expect(store.activity == .idle)
        #expect(!store.isSupporter)
        await store.purchase { _ in throw StoreKitError.userCancelled }
        #expect(store.activity == .idle)
        #expect(!store.isSupporter)
    }

    @Test func aFailedPurchaseCanBeRetried() async throws {
        let store = await preparedStore()
        await store.purchase { _ in throw StoreKitError.networkError(URLError(.notConnectedToInternet)) }
        #expect(store.activity == .failed(.purchase))
        #expect(!store.isSupporter)
        await store.purchase(using: Self.buy)
        #expect(store.activity == .idle)
        #expect(store.isSupporter)
    }

    @Test func askToBuyWaitsForApprovalThenThanks() async throws {
        session.askToBuyEnabled = true
        let store = await preparedStore()
        store.start()
        await store.purchase(using: Self.buy)
        #expect(store.activity == .pending)
        #expect(!store.isSupporter)

        let pending = try #require(session.allTransactions().first { $0.productIdentifier == SupportProduct.id })
        try session.approveAskToBuyTransaction(identifier: .init(pending.identifier))
        #expect(await eventually { store.isSupporter })
        #expect(store.activity == .idle)
    }

    @Test func aDeclinedAskToBuyStaysPending() async throws {
        session.askToBuyEnabled = true
        let store = await preparedStore()
        await store.purchase(using: Self.buy)
        let pending = try #require(session.allTransactions().first { $0.productIdentifier == SupportProduct.id })
        try session.declineAskToBuyTransaction(identifier: .init(pending.identifier))
        await store.refreshEntitlements()
        #expect(!store.isSupporter)
    }

    @Test func aRefundEndsTheSupport() async throws {
        let store = await preparedStore()
        store.start()
        let transaction = try await session.buyProduct(identifier: SupportProduct.id)
        #expect(await eventually { store.isSupporter })

        try session.refundTransaction(identifier: .init(transaction.id))
        #expect(await eventually { !store.isSupporter })
        let relaunched = await preparedStore()
        #expect(!relaunched.isSupporter)
    }

    @Test func aCodeKeepsTheSupportThroughARefund() async throws {
        let store = await preparedStore()
        store.start()
        let transaction = try await session.buyProduct(identifier: SupportProduct.id)
        #expect(await eventually { store.hasPurchase })
        store.redeem(SupportCodeVerificationTests.vector)
        try session.refundTransaction(identifier: .init(transaction.id))
        #expect(await eventually { !store.hasPurchase })
        #expect(store.isSupporter)
    }

    @Test func restoreFindsAPurchaseFromElsewhere() async throws {
        let store = await preparedStore()
        #expect(!store.isSupporter)
        // Bought on another device: this store has not looked since.
        try await session.buyProduct(identifier: SupportProduct.id)
        await store.restore()
        #expect(store.activity == .idle)
        #expect(store.isSupporter)
        #expect(!store.restoreFoundNothing)
    }

    @Test func restoreSaysWhenThereIsNothing() async throws {
        let store = await preparedStore()
        await store.restore()
        #expect(store.activity == .idle)
        #expect(!store.isSupporter)
        #expect(store.restoreFoundNothing)
    }

    @Test func aFailedOrCancelledRestore() async throws {
        let store = await preparedStore()
        await store.restore { throw StoreKitError.networkError(URLError(.timedOut)) }
        #expect(store.activity == .failed(.restore))
        store.dismissFailure()
        #expect(store.activity == .idle)
        await store.restore { throw StoreKitError.userCancelled }
        #expect(store.activity == .idle)
        #expect(!store.restoreFoundNothing)
    }

    @Test func aMissingProductIsUnavailableAndNeverOffered() async throws {
        let store = SupportStore(productID: "com.dutchakdev.lidarka.missing", defaults: SupportCodeVerificationTests.isolatedDefaults())
        await store.prepare()
        #expect(store.offer == .unavailable)
        #expect(!store.canOffer)
    }

    @Test func noNetworkIsUnavailableThenLoadsOnRetry() async throws {
        try await session.setSimulatedError(.generic(.networkError(URLError(.notConnectedToInternet))), forAPI: .loadProducts)
        let store = await preparedStore()
        #expect(store.offer == .unavailable)
        #expect(!store.canOffer)
        try await session.setSimulatedError(nil, forAPI: .loadProducts)
        await store.loadProduct()
        #expect(store.product != nil)
        #expect(store.canOffer)
    }
}
