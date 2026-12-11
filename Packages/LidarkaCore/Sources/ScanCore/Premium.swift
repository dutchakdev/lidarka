import Foundation

/// What a supporter (any support tier, `SupportTier`) gets as a thank-you on top of the free app: early access
/// to experimental features (docs/dev/support-purchase.md, «Для підтримувачів»; the owner's decisions
/// of 2026-12-06). Every regular feature stays free for everyone, without limits. Only the features
/// listed here are early access, and each ships only behind its `ReleaseScope` switch: a build
/// without it names no such feature, and a purchase is then support with the badge and the roadmap.
public enum PremiumFeature: String, CaseIterable, Sendable {
    /// On-device AI: «AI-обробка» (AI cleanup) cuts the object out of a scan or cleans up a room, on
    /// the Neural Engine, offline (`AICleanupAvailability`, `ReleaseScope.aiProcessing`). The case
    /// keeps its first name: it is the key of the supporter's switch (`settingKey`).
    case aiRefinement

    /// The one gate: an experimental feature works for a supporter and for nobody else. Nothing
    /// outside this enum is ever gated.
    public func isUnlocked(isSupporter: Bool) -> Bool {
        isSupporter
    }

    /// The supporter's switch before they touch it: on, so the thank-you is there at once; they can
    /// turn it off in «Для підтримувачів».
    public var isOnByDefault: Bool {
        switch self {
        case .aiRefinement: true
        }
    }
}

/// The four ways to support Lidarka (the owner's decision of 2026-12-11): non-consumable in-app
/// purchases at four prices, cheapest first. Every tier gives exactly the same thanks (supporter
/// status, the roadmap, «Suggest a feature», early access to experimental features); the only
/// difference is the badge, which names the highest tier the person owns. Owning several is fine:
/// a person upgrades by buying a higher one, and a refund takes back only the tier refunded.
/// docs/dev/support-purchase.md.
public enum SupportTier: String, CaseIterable, Comparable, Identifiable, Sendable {
    /// $0.99.
    case patron
    /// $4.99: the first tier, the product already in App Store Connect (`<bundle id>.supporter`).
    case supporter
    /// $9.99.
    case hero
    /// $99.
    case magnate

    public var id: String { rawValue }

    /// The App Store product id: the app's bundle id + `.<tier>` (`com.dutchakdev.lidarka.hero`), so
    /// a fork with its own bundle id gets its own products without code changes.
    public func productID(bundleID: String) -> String {
        "\(bundleID).\(rawValue)"
    }

    /// The tier a product id of this bundle names, or nil.
    public init?(productID: String, bundleID: String) {
        guard let tier = Self.allCases.first(where: { $0.productID(bundleID: bundleID) == productID }) else { return nil }
        self = tier
    }

    /// The badge's text, the same in every language: «PATRON ♥», «SUPPORTER ♥», «HERO ♥», «MAGNATE ♥».
    public var badge: String { "\(rawValue.uppercased()) ♥" }

    /// Cheapest first, the order of `allCases`.
    public static func < (lhs: Self, rhs: Self) -> Bool {
        rank(lhs) < rank(rhs)
    }

    private static func rank(_ tier: Self) -> Int {
        allCases.firstIndex(of: tier) ?? 0
    }

    /// The tier the badge names: the highest owned; nil for none.
    public static func highest(of owned: some Sequence<SupportTier>) -> SupportTier? {
        owned.max()
    }
}

/// How the library's «…» menu, its header and Settings' first section show support.
public enum SupportEntry: Equatable, Sendable {
    /// «Підтримати проєкт»: someone who hasn't supported yet. No badge.
    case offer
    /// A supporter, with the highest tier they own: its badge (HERO ♥) in the library's header,
    /// «HERO ♥ · Дякуємо за підтримку» in Settings, the thanks in the menu.
    case supporter(SupportTier)

    /// From the tiers the person owns: the highest names the badge.
    public init(owned: some Sequence<SupportTier>) {
        self = SupportTier.highest(of: owned).map(Self.supporter) ?? .offer
    }

    /// The tier the badge names; nil for someone who hasn't supported.
    public var tier: SupportTier? {
        if case .supporter(let tier) = self { return tier }
        return nil
    }

    /// The library header's badge: supporters only.
    public var showsBadge: Bool { tier != nil }
}
