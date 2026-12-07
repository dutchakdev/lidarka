import Foundation

/// What a supporter (the supporter purchase) gets as a thank-you on top of the free app: early access
/// to experimental features (docs/dev/support-purchase.md, «Для підтримувачів»; the owner's decisions
/// of 2026-12-06). Every regular feature stays free for everyone, without limits. Only the features
/// listed here are early access, and each ships only behind its `ReleaseScope` switch: a build
/// without it names no such feature, and the purchase is then support with the badge and the roadmap.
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
