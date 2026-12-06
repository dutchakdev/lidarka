import Foundation

/// What a supporter (the supporter purchase) gets as a thank-you on top of the free app: early access
/// to experimental features (docs/dev/support-purchase.md, «Для підтримувачів»; the owner's decisions
/// of 2026-12-06). Every regular feature stays free for everyone, without limits. Only the features
/// listed here are early access, and none of them is in the app yet: until one ships, the purchase
/// unlocks nothing and the copy that ships says so.
public enum PremiumFeature: String, CaseIterable, Sendable {
    /// On-device AI: depth refinement on the Neural Engine, offline. Spike S-AI-1, not in the app.
    case aiRefinement

    /// The one gate: an experimental feature works for a supporter and for nobody else. Nothing
    /// outside this enum is ever gated.
    public func isUnlocked(isSupporter: Bool) -> Bool {
        isSupporter
    }
}

/// How the library's «…» menu, its header and Settings' first section show support.
public enum SupportEntry: Equatable, Sendable {
    /// «Підтримати проєкт»: someone who hasn't supported yet. No badge.
    case offer
    /// A supporter: the SUPPORTER ♥ badge in the library's header, «SUPPORTER ♥ · Дякуємо за
    /// підтримку» in Settings, the thanks in the menu.
    case supporter

    public init(isSupporter: Bool) {
        self = isSupporter ? .supporter : .offer
    }

    /// The library header's SUPPORTER ♥ badge: supporters only.
    public var showsBadge: Bool { self == .supporter }
}
