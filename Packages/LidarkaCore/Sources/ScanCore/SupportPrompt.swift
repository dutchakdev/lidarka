import Foundation

/// When the library may show its one gentle «Подобається Lidarka? Підтримайте проєкт» banner
/// (docs/dev/support-purchase.md, «Правило підказки»). Pure: the app stores `Memory` in
/// `AppSettings` and passes the facts in `Context`.
///
/// The banner appears once the person has `readyModelsNeeded` ready models of their own (captured
/// here, not the demo or an import), never in the first session, never while a capture or processing
/// runs, never for a supporter. × (or «Детальніше») hides it. It may come back once, after
/// `snoozeInterval`, and only if they made more models since; the second × is final. A purchase is
/// final at once, even if it is refunded later.
public enum SupportPrompt {
    /// Own ready models before the first showing.
    public static let readyModelsNeeded = 3
    /// The wait after the first ×: 60 days.
    public static let snoozeInterval: TimeInterval = 60 * 86_400
    /// The banner is shown at most this many times; each showing ends with × or «Детальніше».
    public static let maxDismissals = 2

    /// What the app remembers between launches.
    public struct Memory: Equatable, Sendable {
        /// Times the person closed the banner (× or «Детальніше»).
        public var dismissals: Int
        /// The last close.
        public var lastDismissedAt: Date?
        /// Own ready models at the last close: «they keep scanning» means more than this.
        public var readyModelsAtDismissal: Int
        /// They bought the supporter purchase at some point.
        public var supported: Bool

        public init(dismissals: Int = 0, lastDismissedAt: Date? = nil, readyModelsAtDismissal: Int = 0, supported: Bool = false) {
            self.dismissals = dismissals
            self.lastDismissedAt = lastDismissedAt
            self.readyModelsAtDismissal = readyModelsAtDismissal
            self.supported = supported
        }
    }

    /// The facts at the moment of asking.
    public struct Context: Equatable, Sendable {
        /// Ready models the person captured on this device (`ownReadyModels(in:)`).
        public var ownReadyModels: Int
        /// This is the first launch of the app (onboarding, first scans): never then.
        public var isFirstSession: Bool
        /// A capture or a processing job is running.
        public var isBusy: Bool
        /// The store has the product and knows the person is not a supporter. False while it loads,
        /// when the product is unavailable, and for a supporter.
        public var canOffer: Bool

        public init(ownReadyModels: Int, isFirstSession: Bool, isBusy: Bool, canOffer: Bool) {
            self.ownReadyModels = ownReadyModels
            self.isFirstSession = isFirstSession
            self.isBusy = isBusy
            self.canOffer = canOffer
        }
    }

    public static func shouldShow(_ memory: Memory, _ context: Context, now: Date) -> Bool {
        guard !memory.supported, context.canOffer, !context.isFirstSession, !context.isBusy,
              context.ownReadyModels >= readyModelsNeeded
        else { return false }
        switch memory.dismissals {
        case 0:
            return true
        case ..<maxDismissals:
            guard let last = memory.lastDismissedAt else { return false }
            return now.timeIntervalSince(last) >= snoozeInterval && context.ownReadyModels > memory.readyModelsAtDismissal
        default:
            return false
        }
    }

    /// The person closed the banner (× or «Детальніше»).
    public static func dismissed(_ memory: Memory, ownReadyModels: Int, now: Date) -> Memory {
        var memory = memory
        memory.dismissals += 1
        memory.lastDismissedAt = now
        memory.readyModelsAtDismissal = ownReadyModels
        return memory
    }

    /// Ready models captured on this device: imports and the demo have an `origin` and don't count.
    public static func ownReadyModels(in items: [LibraryScan]) -> Int {
        items.count { $0.manifest.origin == nil && $0.manifest.status == .ready && $0.availableModel != nil }
    }
}
