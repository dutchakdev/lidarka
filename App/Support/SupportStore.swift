import Foundation
import Observation
import ScanCore
import StoreKit

/// The in-app purchases: four lifetime, voluntary support tiers (`SupportTier`). Non-consumables
/// whose ids are the app's bundle id + `.<tier>` (`com.dutchakdev.lidarka.patron`, `.supporter`,
/// `.hero`, `.magnate`), so a fork with its own `LK_BUNDLE_ID` (config/app-ids.conf) gets its own
/// products without code changes.
enum SupportProduct {
    /// The official build's bundle id: a fallback for a bundle without one (never in the app).
    static let officialBundleID = "com.dutchakdev.lidarka"

    static func id(_ tier: SupportTier, bundleID: String? = Bundle.main.bundleIdentifier) -> String {
        tier.productID(bundleID: base(bundleID))
    }

    /// Every tier's product id for this bundle.
    static func ids(bundleID: String? = Bundle.main.bundleIdentifier) -> [SupportTier: String] {
        Dictionary(uniqueKeysWithValues: SupportTier.allCases.map { ($0, id($0, bundleID: bundleID)) })
    }

    private static func base(_ bundleID: String?) -> String {
        guard let bundleID, !bundleID.isEmpty else { return officialBundleID }
        return bundleID
    }
}

/// The supporter status (docs/dev/support-purchase.md): the StoreKit 2 purchases, nothing else.
/// `ownedTiers` are the tiers in the current entitlements; `isSupporter` (any tier) drives the
/// supporters' section with its roadmap and the library's prompt, `entry` the badge of the highest
/// tier owned; `unlocks(_:)` and `isActive(_:)` are the gate an experimental `PremiumFeature` reads.
/// Every tier is the same gate. No network code of our own and no receipt server: StoreKit verifies
/// transactions on the device.
///
/// `start()` runs at launch: it listens to `Transaction.updates` (Ask to Buy approvals, purchases on
/// another device, refunds, and an App Store offer code redeemed in the App Store app), finishes
/// leftovers, reads `Transaction.currentEntitlements` and loads the products. `ownedTiers` always
/// comes from the current entitlements, which leave out refunded and revoked transactions, so a
/// refund takes back only the tier refunded.
@MainActor
@Observable
final class SupportStore {
    /// One tier as the screen offers it: its price as the App Store shows it, `Product.displayPrice`.
    struct TierOffer: Equatable, Identifiable, Sendable {
        let tier: SupportTier
        let price: String
        var id: SupportTier { tier }
    }

    /// The products as the screen shows them.
    enum Offer: Equatable {
        case loading
        /// No network, or no tier is set up in App Store Connect yet: a calm message.
        case unavailable
        /// The tiers that loaded (`products`), cheapest first: a tier that didn't load is left out.
        case available([TierOffer])

        /// A tier's price, while it is offered.
        func price(_ tier: SupportTier) -> String? {
            guard case .available(let tiers) = self else { return nil }
            return tiers.first { $0.tier == tier }?.price
        }
    }

    /// What the store is doing for the person.
    enum Activity: Equatable {
        case idle, purchasing, restoring
        /// Ask to Buy: someone in the family must approve. The approval arrives in `Transaction.updates`.
        case pending
        case failed(Failure)
    }

    enum Failure: Equatable {
        /// Buying this tier threw (network, App Store refused, not allowed on the device).
        case purchase(SupportTier)
        /// StoreKit returned a transaction that doesn't verify.
        case unverified
        case restore
    }

    /// Starts a purchase: the SwiftUI `PurchaseAction` from the environment in the app; tests pass
    /// `Product.purchase(options:)`.
    typealias Purchase = @MainActor (Product) async throws -> Product.PurchaseResult
    /// `AppStore.sync()`: only after an explicit tap on «Відновити покупки».
    typealias Sync = @MainActor () async throws -> Void

    /// Each tier's product id (`SupportProduct.ids`).
    let productIDs: [SupportTier: String]
    private(set) var offer: Offer = .loading
    /// The loaded products, by tier: the tiers of the `available` offer.
    private(set) var products: [SupportTier: Product] = [:]
    /// The tiers in the current entitlements (verified, not refunded or revoked).
    private(set) var ownedTiers: Set<SupportTier> = []
    /// The tier being bought, while `activity` is `purchasing`.
    private(set) var purchasingTier: SupportTier?

    /// Any tier: the purchases are the only way to support Lidarka.
    var isSupporter: Bool { !ownedTiers.isEmpty }
    /// The tier the badge names.
    var highestTier: SupportTier? { SupportTier.highest(of: ownedTiers) }
    /// The entitlements have been read once: until then the app doesn't know, and doesn't offer.
    private(set) var hasCheckedEntitlements = false
    private(set) var activity: Activity = .idle
    /// The last restore found nothing to restore.
    private(set) var restoreFoundNothing = false

    @ObservationIgnored private var listener: Task<Void, Never>?

    /// Where v0.6–v0.7 kept an activated supporter code (Ed25519, removed 2026-12-06). Nothing reads
    /// it any more; `init` deletes it so it doesn't linger on devices that had one.
    static let retiredRedeemedCodeKey = "support.redeemedCode"

    init(productIDs: [SupportTier: String] = SupportProduct.ids(), defaults: UserDefaults = .standard) {
        self.productIDs = productIDs
        defaults.removeObject(forKey: Self.retiredRedeemedCodeKey)
    }

    isolated deinit {
        listener?.cancel()
    }

    /// The library may show its prompt: a tier is there to buy and the person isn't a supporter.
    var canOffer: Bool { hasCheckedEntitlements && !isSupporter && !products.isEmpty }

    /// How the library's menu and header and Settings' first section show support: the offer, or
    /// the badge of the highest tier owned and the thanks.
    var entry: SupportEntry { SupportEntry(owned: ownedTiers) }

    /// The tier a transaction's product id names; nil for a product that is none of ours.
    func tier(for productID: String) -> SupportTier? {
        productIDs.first { $0.value == productID }?.key
    }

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

    /// Finishes leftovers from a run that ended mid-purchase, reads the entitlements, loads the products.
    func prepare() async {
        for await leftover in Transaction.unfinished {
            await finish(leftover)
        }
        await refreshEntitlements()
        await loadProducts()
    }

    /// Every tier in one request; a tier App Store Connect doesn't have yet is left out of the offer.
    func loadProducts() async {
        products = [:]
        offer = .loading
        do {
            let loaded = try await Product.products(for: SupportTier.allCases.compactMap { productIDs[$0] })
            var found: [SupportTier: Product] = [:]
            for product in loaded {
                if let tier = self.tier(for: product.id) { found[tier] = product }
            }
            products = found
            let tiers = SupportTier.allCases.compactMap { tier in found[tier].map { TierOffer(tier: tier, price: $0.displayPrice) } }
            offer = tiers.isEmpty ? .unavailable : .available(tiers)
            if found.count < SupportTier.allCases.count {
                let missing = SupportTier.allCases.filter { found[$0] == nil }.map(\.rawValue).joined(separator: ",")
                Log.support.warning("support_product_unavailable", "", ["found": .int(found.count), "missing": .string(missing)])
            }
        } catch {
            Log.support.warning("support_product_unavailable", "", ["error": .string(Log.describe(error))])
            offer = .unavailable
        }
    }

    #if DEBUG || LIDARKA_INTERNAL
    /// Screenshot mode only (`ScreenshotFixture.launch`, docs/dev/screenshots.md): the support
    /// screen as a person who hasn't supported yet sees it, with the fixture's prices, so the
    /// In-App Purchases' review screenshot is reproducible. Called instead of `start()`: StoreKit
    /// is never asked. There are no products, so the buttons buy nothing and the library never offers.
    func showScreenshotOffer(prices: [SupportTier: String]) {
        ownedTiers = []
        hasCheckedEntitlements = true
        activity = .idle
        purchasingTier = nil
        products = [:]
        offer = .available(SupportTier.allCases.compactMap { tier in prices[tier].map { TierOffer(tier: tier, price: $0) } })
    }

    /// Screenshot mode only (`-LKScreenshotSupporter yes`): a supporter owning these tiers, as after
    /// the purchases, so the library's badge, Settings' thanks and «Для підтримувачів» with its tiers
    /// can be shot. StoreKit is never asked; nothing is stored.
    func showScreenshotSupporter(owned: Set<SupportTier>, prices: [SupportTier: String]) {
        showScreenshotOffer(prices: prices)
        ownedTiers = owned
    }
    #endif

    /// `ownedTiers` from the current entitlements: verified, one of the tiers, not revoked.
    func refreshEntitlements() async {
        var owned: Set<SupportTier> = []
        for await entitlement in Transaction.currentEntitlements {
            if case .verified(let transaction) = entitlement, transaction.revocationDate == nil,
               let tier = self.tier(for: transaction.productID) {
                owned.insert(tier)
            }
        }
        ownedTiers = owned
        hasCheckedEntitlements = true
        if !owned.isEmpty, activity == .pending || activity == .restoring {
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

    /// Buys one tier. A tier already owned is not bought again.
    func purchase(_ tier: SupportTier, using purchase: Purchase) async {
        guard let product = products[tier], !ownedTiers.contains(tier), activity != .purchasing, activity != .restoring
        else { return }
        activity = .purchasing
        purchasingTier = tier
        restoreFoundNothing = false
        defer { purchasingTier = nil }
        do {
            switch try await purchase(product) {
            case .success(.verified(let transaction)):
                await transaction.finish()
                await refreshEntitlements()
                // The entitlements may lag the purchase by a moment; the verified transaction is enough.
                if let bought = self.tier(for: transaction.productID), transaction.revocationDate == nil {
                    ownedTiers.insert(bought)
                }
                Log.support.notice(
                    "support_purchase", "", ["result": "success", "tier": .string(tier.rawValue), "supporter": .bool(isSupporter)])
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
            activity = Self.isCancellation(error) ? .idle : .failed(.purchase(tier))
        }
    }

    /// «Відновити покупки»: `AppStore.sync()` (it may ask to sign in), then whatever it brought that
    /// is still unfinished is finished, then the entitlements: every tier the Apple Account bought.
    func restore(using sync: Sync = { try await AppStore.sync() }) async {
        guard activity != .purchasing, activity != .restoring else { return }
        activity = .restoring
        restoreFoundNothing = false
        do {
            try await sync()
            for await leftover in Transaction.unfinished {
                await finish(leftover)
            }
            await refreshEntitlements()
            activity = .idle
            restoreFoundNothing = !isSupporter
            Log.support.info("support_restore", "", ["result": "success", "tiers": .int(ownedTiers.count)])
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
