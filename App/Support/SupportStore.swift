import Foundation
import Observation
import ScanCore
import StoreKit

/// The one in-app purchase: a lifetime, voluntary supporter contribution. A non-consumable whose id
/// is the app's bundle id + `.supporter` (`com.dutchakdev.lidarka.supporter`), so a fork with its own
/// `LK_BUNDLE_ID` (config/app-ids.conf) gets its own product without code changes.
enum SupportProduct {
    static let suffix = ".supporter"
    /// The official build's bundle id: a fallback for a bundle without one (never in the app).
    static let officialBundleID = "com.dutchakdev.lidarka"

    static func id(bundleID: String?) -> String {
        guard let bundleID, !bundleID.isEmpty else { return officialBundleID + suffix }
        return bundleID + suffix
    }

    static var id: String { id(bundleID: Bundle.main.bundleIdentifier) }
}

/// The supporter status (docs/dev/support-purchase.md): the StoreKit 2 purchase, nothing else.
/// `isSupporter` drives the SUPPORTER ♥ badge and the supporters' section with its roadmap (`entry`)
/// and the library's prompt; `unlocks(_:)` and `isActive(_:)` are the gate an experimental
/// `PremiumFeature` will read. No network code of our own and no receipt server: StoreKit verifies
/// transactions on the device.
///
/// `start()` runs at launch: it listens to `Transaction.updates` (Ask to Buy approvals, purchases on
/// another device, refunds, and an App Store offer code redeemed in the App Store app), finishes
/// leftovers, reads `Transaction.currentEntitlements` and loads the product. `hasPurchase` always
/// comes from the current entitlements, which leave out refunded and revoked transactions.
@MainActor
@Observable
final class SupportStore {
    /// The product as the screen shows it.
    enum Offer: Equatable {
        case loading
        /// No network, or the product isn't set up in App Store Connect yet: a calm message.
        case unavailable
        /// The product is loaded (`product`): its price as the App Store shows it, `Product.displayPrice`.
        case available(price: String)
    }

    /// What the store is doing for the person.
    enum Activity: Equatable {
        case idle, purchasing, restoring
        /// Ask to Buy: someone in the family must approve. The approval arrives in `Transaction.updates`.
        case pending
        case failed(Failure)
    }

    enum Failure: Equatable {
        /// The purchase threw (network, App Store refused, not allowed on the device).
        case purchase
        /// StoreKit returned a transaction that doesn't verify.
        case unverified
        case restore
    }

    /// Starts a purchase: the SwiftUI `PurchaseAction` from the environment in the app; tests pass
    /// `Product.purchase(options:)`.
    typealias Purchase = @MainActor (Product) async throws -> Product.PurchaseResult
    /// `AppStore.sync()`: only after an explicit tap on «Відновити покупки».
    typealias Sync = @MainActor () async throws -> Void

    let productID: String
    private(set) var offer: Offer = .loading
    /// The loaded product, while the offer is `available`.
    private(set) var product: Product?
    /// The purchase is in the current entitlements (verified, not refunded or revoked).
    private(set) var hasPurchase = false

    /// The purchase: the only way to support Lidarka.
    var isSupporter: Bool { hasPurchase }
    /// The entitlements have been read once: until then the app doesn't know, and doesn't offer.
    private(set) var hasCheckedEntitlements = false
    private(set) var activity: Activity = .idle
    /// The last restore found nothing to restore.
    private(set) var restoreFoundNothing = false

    @ObservationIgnored private var listener: Task<Void, Never>?

    /// Where v0.6–v0.7 kept an activated supporter code (Ed25519, removed 2026-12-06). Nothing reads
    /// it any more; `init` deletes it so it doesn't linger on devices that had one.
    static let retiredRedeemedCodeKey = "support.redeemedCode"

    init(productID: String = SupportProduct.id, defaults: UserDefaults = .standard) {
        self.productID = productID
        defaults.removeObject(forKey: Self.retiredRedeemedCodeKey)
    }

    isolated deinit {
        listener?.cancel()
    }

    /// The library may show its prompt: the product is there and the person isn't a supporter.
    var canOffer: Bool { hasCheckedEntitlements && !isSupporter && product != nil }

    /// How the library's menu and header and Settings' first section show support: the offer, or
    /// the supporter's SUPPORTER ♥ badge and thanks.
    var entry: SupportEntry { SupportEntry(isSupporter: isSupporter) }

    /// Lidarka Premium's gate: a `PremiumFeature` works for supporters only (AI cleanup:
    /// `AICleanupAvailability`; docs/dev/support-purchase.md).
    func unlocks(_ feature: PremiumFeature) -> Bool {
        feature.isUnlocked(isSupporter: isSupporter)
    }

    /// An experimental feature runs: the supporter's switch in the supporters' section is on (it is
    /// until they turn it off, `PremiumFeature.isOnByDefault`), and it is in this build
    /// (`ExperimentalFeature.inThisBuild`).
    func isActive(_ feature: PremiumFeature, defaults: UserDefaults = .standard) -> Bool {
        feature.isActive(
            isSupporter: isSupporter, isOn: feature.isOn(stored: defaults.object(forKey: feature.settingKey) as? Bool),
            shipped: ExperimentalFeature.shipped)
    }

    // MARK: Launch

    /// At launch, once. Safe to call again: the listener starts only once.
    func start() {
        guard listener == nil else { return }
        listener = Task { [weak self] in
            for await update in Transaction.updates {
                guard let self else { return }
                await self.handle(update)
            }
        }
        Task { await prepare() }
    }

    /// Finishes leftovers from a run that ended mid-purchase, reads the entitlements, loads the product.
    func prepare() async {
        for await leftover in Transaction.unfinished {
            await finish(leftover)
        }
        await refreshEntitlements()
        await loadProduct()
    }

    func loadProduct() async {
        product = nil
        offer = .loading
        do {
            let products = try await Product.products(for: [productID])
            product = products.first { $0.id == productID }
            offer = product.map { Offer.available(price: $0.displayPrice) } ?? .unavailable
            if product == nil { Log.support.warning("support_product_unavailable", "", ["found": .int(products.count)]) }
        } catch {
            Log.support.warning("support_product_unavailable", "", ["error": .string(Log.describe(error))])
            offer = .unavailable
        }
    }

    #if DEBUG || LIDARKA_INTERNAL
    /// Screenshot mode only (`ScreenshotFixture.launch`, docs/dev/screenshots.md): the support
    /// screen as a person who hasn't supported yet sees it, with the fixture's price, so the
    /// In-App Purchase's review screenshot is reproducible. Called instead of `start()`: StoreKit
    /// is never asked. There is no product, so the button buys nothing and the library never offers.
    func showScreenshotOffer(price: String) {
        hasPurchase = false
        hasCheckedEntitlements = true
        activity = .idle
        product = nil
        offer = .available(price: price)
    }

    /// Screenshot mode only (`-LKScreenshotSupporter yes`): a supporter, as after a purchase, so the
    /// library's SUPPORTER ♥ badge, Settings' thanks and the support screen's thank-you state can be
    /// shot. StoreKit is never asked; nothing is stored.
    func showScreenshotSupporter(price: String) {
        showScreenshotOffer(price: price)
        hasPurchase = true
    }
    #endif

    /// `hasPurchase` from the current entitlements: verified, this product, not revoked.
    func refreshEntitlements() async {
        var supporter = false
        for await entitlement in Transaction.currentEntitlements {
            if case .verified(let transaction) = entitlement, transaction.productID == productID,
               transaction.revocationDate == nil {
                supporter = true
            }
        }
        hasPurchase = supporter
        hasCheckedEntitlements = true
        if supporter, activity == .pending || activity == .restoring {
            activity = .idle
        }
    }

    // MARK: Updates

    /// A transaction from outside the purchase call: an approved Ask to Buy, a purchase on another
    /// device, a refund or a revocation (`revocationDate`). Finished, then the entitlements decide.
    func handle(_ update: VerificationResult<Transaction>) async {
        await finish(update)
        await refreshEntitlements()
    }

    /// Nothing to deliver, so every transaction is finished at once, verified or not; an unverified
    /// one never makes a supporter.
    private func finish(_ result: VerificationResult<Transaction>) async {
        switch result {
        case .verified(let transaction): await transaction.finish()
        case .unverified(let transaction, _): await transaction.finish()
        }
    }

    // MARK: Actions

    func purchase(using purchase: Purchase) async {
        guard let product, activity != .purchasing, activity != .restoring else { return }
        activity = .purchasing
        restoreFoundNothing = false
        do {
            switch try await purchase(product) {
            case .success(.verified(let transaction)):
                await transaction.finish()
                await refreshEntitlements()
                // The entitlements may lag the purchase by a moment; the verified transaction is enough.
                if transaction.productID == productID, transaction.revocationDate == nil {
                    hasPurchase = true
                }
                Log.support.notice("support_purchase", "", ["result": "success", "supporter": .bool(hasPurchase)])
                activity = .idle
            case .success(.unverified(let transaction, _)):
                await transaction.finish()
                Log.support.error("support_purchase", "", ["result": "unverified"])
                activity = .failed(.unverified)
            case .pending:
                Log.support.info("support_purchase", "", ["result": "pending"])
                activity = .pending
            case .userCancelled:
                Log.support.info("support_purchase", "", ["result": "cancelled"])
                activity = .idle
            @unknown default:
                Log.support.warning("support_purchase", "", ["result": "unknown"])
                activity = .idle
            }
        } catch {
            if Self.isCancellation(error) {
                Log.support.info("support_purchase", "", ["result": "cancelled"])
            } else {
                Log.support.error("support_purchase", error: error, ["result": "failed"])
            }
            activity = Self.isCancellation(error) ? .idle : .failed(.purchase)
        }
    }

    /// «Відновити покупки»: `AppStore.sync()` (it may ask to sign in), then the entitlements.
    func restore(using sync: Sync = { try await AppStore.sync() }) async {
        guard activity != .purchasing, activity != .restoring else { return }
        activity = .restoring
        restoreFoundNothing = false
        do {
            try await sync()
            await refreshEntitlements()
            activity = .idle
            restoreFoundNothing = !hasPurchase
            Log.support.info("support_restore", "", ["result": "success", "supporter": .bool(hasPurchase)])
        } catch {
            if Self.isCancellation(error) {
                Log.support.info("support_restore", "", ["result": "cancelled"])
            } else {
                Log.support.error("support_restore", error: error, ["result": "failed"])
            }
            activity = Self.isCancellation(error) ? .idle : .failed(.restore)
        }
    }

    /// Clears a failure (the banner's «Спробувати ще раз» starts the action again instead).
    func dismissFailure() {
        if case .failed = activity { activity = .idle }
    }

    /// Closing the sign-in or the payment sheet is not an error.
    static func isCancellation(_ error: any Error) -> Bool {
        if case StoreKitError.userCancelled = error { return true }
        return error is CancellationError
    }
}
