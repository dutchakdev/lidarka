import Foundation

/// A hint that stays on screen in S08 and S09: what to do when Object Capture keeps reporting the
/// same problem, or why no shot comes while capturing. The chip (`CaptureFeedbackFilter`) is the
/// instant signal and follows the session's feedback, which flickers; a hint waits until a problem
/// lasts, shows one at a time and leaves once the problem is gone (docs/dev/capture.md).
public struct CaptureGuidance: Equatable, Sendable {
    /// The problem to fix. Nil only when shots stall and the session reports nothing.
    public var issue: CaptureIssue?
    /// Capturing with automatic shots, yet no new shot for `CaptureGuidanceTracker.stallAfter`.
    public var isStalled: Bool

    public init(issue: CaptureIssue?, isStalled: Bool = false) {
        self.issue = issue
        self.isStalled = isStalled
    }
}

/// Turns the session's feedback over time into at most one `CaptureGuidance`. Feed it every change
/// (and at `Change.recheckAt`); tell it about each new shot.
public struct CaptureGuidanceTracker: Equatable, Sendable {
    /// A problem becomes a hint once it has lasted this long.
    public static let persistAfter: TimeInterval = 3
    /// A gap shorter than this does not end a problem: the session's feedback blinks on and off.
    public static let gapTolerance: TimeInterval = 1.5
    /// A hint stays at least this long before a more important one replaces it.
    public static let minimumDisplay: TimeInterval = 4
    /// Capturing with automatic shots and no new shot this long: say why.
    public static let stallAfter: TimeInterval = 10

    /// The order hints win in: light first, then the distance, the motion and the aim. An earlier
    /// problem often causes a later one (in dim light the object is not found; too close, it leaves
    /// the frame). The device's shot limit is not a problem: the counter shows it.
    public static let priority: [CaptureIssue] = [
        .trackingLost, .tooDark, .lowLight, .tooClose, .tooFar, .movingTooFast, .outOfFrame, .objectNotDetected,
    ]

    /// Whether a lasting `issue` deserves a hint in `stage`: only with the box (S08, S09).
    public static func guides(_ issue: CaptureIssue, in stage: CaptureStage) -> Bool {
        guard stage != .aiming, priority.contains(issue) else { return false }
        // Not a chip while capturing (the box is set), but no shot comes while it lasts.
        return issue == .objectNotDetected || issue.applies(to: stage)
    }

    /// The hint on screen.
    public private(set) var shown: CaptureGuidance?
    private var shownSince: Date?
    private var streaks: [CaptureIssue: Streak] = [:]
    /// The last shot, or when watching for shots began; nil while not watching.
    private var lastShotAt: Date?

    /// One problem, from when it appeared, across short gaps.
    private struct Streak: Equatable, Sendable {
        var since: Date
        var lastSeen: Date
        var isPresent: Bool

        func isAlive(at now: Date) -> Bool {
            isPresent || now < lastSeen.addingTimeInterval(CaptureGuidanceTracker.gapTolerance)
        }

        func lasts(at now: Date) -> Bool {
            isAlive(at: now) && now.timeIntervalSince(since) >= CaptureGuidanceTracker.persistAfter
        }
    }

    /// What an update did.
    public struct Change: Equatable, Sendable {
        /// `shown` changed (the problem, the stall, or the hint appeared or left).
        public var changed: Bool
        /// When the hint could change with no new feedback: call `update` again then.
        public var recheckAt: Date?

        public init(changed: Bool = false, recheckAt: Date? = nil) {
            self.changed = changed
            self.recheckAt = recheckAt
        }
    }

    public init() {}

    /// A new shot arrived: the stall clock starts over.
    public mutating func shotTaken(at now: Date) {
        if lastShotAt != nil { lastShotAt = now }
    }

    /// - Parameters:
    ///   - issues: what the session reports now, tracking included.
    ///   - stage: the step on screen; nil while the camera is paused or hidden.
    ///   - watchesShots: capturing with automatic shots below the limit, so a long wait is a problem.
    public mutating func update(issues: Set<CaptureIssue>, stage: CaptureStage?, watchesShots: Bool, at now: Date) -> Change {
        guard let stage, stage != .aiming else {
            streaks = [:]
            lastShotAt = nil
            return show(nil, at: now, recheckAt: nil)
        }
        track(issues.filter { Self.guides($0, in: stage) }, at: now)

        var isStalled = false
        if watchesShots, stage == .capturing {
            let since = lastShotAt ?? now
            lastShotAt = since
            isStalled = now.timeIntervalSince(since) >= Self.stallAfter
        } else {
            lastShotAt = nil
        }

        // A lasting problem; when shots stall, whatever is reported now is the likely cause.
        let candidate = best { $0.lasts(at: now) } ?? (isStalled ? best { $0.isAlive(at: now) } : nil)
        var chosen = candidate
        var heldUntil: Date?
        if let current = shown?.issue, current != candidate, streaks[current]?.isAlive(at: now) == true {
            // The problem on screen goes on: a lesser one waits, a more important one after the hold.
            let until = (shownSince ?? now).addingTimeInterval(Self.minimumDisplay)
            if !Self.outranks(candidate, current) {
                chosen = current
            } else if now < until {
                chosen = current
                heldUntil = until
            }
        }
        let next = chosen != nil || isStalled ? CaptureGuidance(issue: chosen, isStalled: isStalled) : nil
        return show(next, at: now, recheckAt: nextCheck(after: now, heldUntil: heldUntil))
    }

    /// Forgets everything (the capture starts over).
    public mutating func reset() {
        self = CaptureGuidanceTracker()
    }

    private mutating func show(_ next: CaptureGuidance?, at now: Date, recheckAt: Date?) -> Change {
        guard next != shown else { return Change(recheckAt: recheckAt) }
        if next == nil {
            shownSince = nil
        } else if next?.issue != shown?.issue || shown == nil {
            shownSince = now
        }
        shown = next
        return Change(changed: true, recheckAt: recheckAt)
    }

    private mutating func track(_ issues: Set<CaptureIssue>, at now: Date) {
        for issue in issues {
            if var streak = streaks[issue], streak.isAlive(at: now) {
                streak.isPresent = true
                streak.lastSeen = now
                streaks[issue] = streak
            } else {
                streaks[issue] = Streak(since: now, lastSeen: now, isPresent: true)
            }
        }
        for (issue, var streak) in streaks where !issues.contains(issue) {
            if streak.isPresent {
                streak.isPresent = false
                streak.lastSeen = now
                streaks[issue] = streak
            } else if !streak.isAlive(at: now) {
                streaks[issue] = nil
            }
        }
    }

    private func best(_ include: (Streak) -> Bool) -> CaptureIssue? {
        Self.priority.first { issue in streaks[issue].map(include) ?? false }
    }

    private static func outranks(_ issue: CaptureIssue?, _ other: CaptureIssue) -> Bool {
        guard let issue, let rank = priority.firstIndex(of: issue), let otherRank = priority.firstIndex(of: other) else {
            return false
        }
        return rank < otherRank
    }

    /// The earliest moment the hint could change without new feedback: a problem reaching
    /// `persistAfter`, a gap running out, the stall clock, the hold on the hint.
    private func nextCheck(after now: Date, heldUntil: Date?) -> Date? {
        var times = heldUntil.map { [$0] } ?? []
        for streak in streaks.values where streak.isAlive(at: now) {
            let lastsAt = streak.since.addingTimeInterval(Self.persistAfter)
            if lastsAt > now { times.append(lastsAt) }
            if !streak.isPresent { times.append(streak.lastSeen.addingTimeInterval(Self.gapTolerance)) }
        }
        if let lastShotAt {
            let stallsAt = lastShotAt.addingTimeInterval(Self.stallAfter)
            if stallsAt > now { times.append(stallsAt) }
        }
        return times.min()
    }
}
