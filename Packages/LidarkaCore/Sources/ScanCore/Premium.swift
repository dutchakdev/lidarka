import Foundation

/// Lidarka Premium: what a supporter (the supporter purchase) gets on top of the free app
/// (docs/dev/support-purchase.md, «Lidarka Premium»; the owner's decision of 2026-12-06). Every
/// regular feature stays free for everyone. Only the features listed here are for supporters, and
/// none of them is in the app yet: until one ships, the purchase unlocks nothing and its copy says so.
public enum PremiumFeature: String, CaseIterable, Sendable {
    /// Additional on-device AI processing of a model (depth refinement on the Neural Engine). A
    /// spike, not in the app.
    case aiRefinement

    /// The one gate: a premium feature works for a supporter and for nobody else. Nothing outside
    /// this enum is ever gated.
    public func isUnlocked(isSupporter: Bool) -> Bool {
        isSupporter
    }
}

/// How the library's «…» menu, its header and Settings' first section show support.
public enum SupportEntry: Equatable, Sendable {
    /// «Підтримати проєкт»: someone who hasn't supported yet. No badge.
    case offer
    /// A supporter: the PREMIUM badge in the library's header, «PREMIUM · Дякуємо за підтримку ♥»
    /// in Settings, the thanks in the menu.
    case premium

    public init(isSupporter: Bool) {
        self = isSupporter ? .premium : .offer
    }

    /// The library header's PREMIUM badge: supporters only.
    public var showsBadge: Bool { self == .premium }
}
