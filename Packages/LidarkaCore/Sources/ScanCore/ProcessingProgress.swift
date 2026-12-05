import Foundation

/// A run's progress as the UI shows it: the stage, the overall fraction and the time left.
/// Within a run neither the stage nor the fraction goes back.
public struct ProcessingProgress: Equatable, Sendable {
    /// While running, the shown fraction stops here: 100 % means done.
    public static let runningCeiling = 0.99

    public private(set) var stage: ReconstructionStage
    /// 0...1 over the whole run (the session's `requestProgress`).
    public private(set) var fraction: Double
    /// Seconds left, smoothed; nil while unknown.
    public var remaining: TimeInterval?

    public init(stage: ReconstructionStage = .frames, fraction: Double = 0, remaining: TimeInterval? = nil) {
        self.stage = stage
        self.fraction = min(max(fraction, 0), Self.runningCeiling)
        self.remaining = remaining
    }

    /// Returns whether the stage moved on.
    @discardableResult
    public mutating func advance(to stage: ReconstructionStage) -> Bool {
        guard stage > self.stage else { return false }
        self.stage = stage
        return true
    }

    public mutating func advance(fraction: Double) {
        guard fraction.isFinite else { return }
        self.fraction = max(self.fraction, min(max(fraction, 0), Self.runningCeiling))
    }

    /// 0...99 while running.
    public var percent: Int { Int((fraction * 100).rounded(.down)) }

    /// The stage when the session reports no stage of its own (`ProgressInfo.processingStage` is
    /// optional): the frames until the input is read, then by the overall fraction.
    public static func fallbackStage(fraction: Double, inputComplete: Bool) -> ReconstructionStage {
        guard inputComplete else { return .frames }
        switch fraction {
        case ..<0.8: return .reconstruction
        case ..<0.95: return .textures
        default: return .saving
        }
    }
}

/// Time left for a run, from the session's own estimate when it gives one, else from the pace so
/// far, smoothed so the minutes on screen do not jump with every sample.
public struct ETAEstimator: Equatable, Sendable {
    /// Weight of a new sample against the running estimate.
    public static let smoothing = 0.3
    /// Without the session's estimate, the pace is trusted only after this long…
    public static let minimumElapsed: TimeInterval = 15
    /// …and this much progress.
    public static let minimumFraction = 0.03

    public let startedAt: Date
    private var estimate: TimeInterval?
    private var estimatedAt: Date?

    public init(startedAt: Date) {
        self.startedAt = startedAt
    }

    public mutating func observe(fraction: Double, systemEstimate: TimeInterval?, at now: Date) {
        guard let sample = Self.sample(fraction: fraction, systemEstimate: systemEstimate, elapsed: now.timeIntervalSince(startedAt))
        else { return }
        if let projected = remaining(at: now) {
            estimate = projected + (sample - projected) * Self.smoothing
        } else {
            estimate = sample
        }
        estimatedAt = now
    }

    /// The smoothed estimate, counted down since the last sample.
    public func remaining(at now: Date) -> TimeInterval? {
        guard let estimate, let estimatedAt else { return nil }
        return max(0, estimate - max(0, now.timeIntervalSince(estimatedAt)))
    }

    static func sample(fraction: Double, systemEstimate: TimeInterval?, elapsed: TimeInterval) -> TimeInterval? {
        if let systemEstimate, systemEstimate.isFinite, systemEstimate >= 0 {
            return systemEstimate
        }
        guard fraction.isFinite, fraction >= minimumFraction, fraction < 1, elapsed >= minimumElapsed else { return nil }
        return elapsed * (1 - fraction) / fraction
    }
}

/// How the time left reads: whole minutes, rounded up («~3 хв»), in steps of 5 above 10 minutes
/// («~25 хв»), «<1 хв» under half a minute. The screens pass `Duration.seconds(minutes * 60)` to
/// `ProgressStages`, which then shows the same number.
public enum ProcessingETA {
    /// nil: unknown (nothing is shown); 0: under a minute.
    public static func displayMinutes(_ remaining: TimeInterval?) -> Int? {
        guard let remaining, remaining.isFinite, remaining >= 0 else { return nil }
        guard remaining >= 30 else { return 0 }
        let minutes = Int((remaining / 60).rounded(.up))
        guard minutes > 10 else { return minutes }
        return Int((Double(minutes) / 5).rounded(.up)) * 5
    }
}

/// When VoiceOver hears about progress: the stage changing, and the 25 / 50 / 75 % milestones no
/// more often than every `minimumInterval` — never every percent. The first observation only sets
/// the baseline (the screen reads the current value itself). Results are announced by the runner.
public struct ProgressAnnouncements: Equatable, Sendable {
    public enum Announcement: Equatable, Sendable {
        case stage(ReconstructionStage, percent: Int)
        case milestone(percent: Int)
    }

    public static let milestones = [25, 50, 75]
    public static let minimumInterval: TimeInterval = 15

    private var stage: ReconstructionStage?
    private var milestone = 0
    private var announcedAt: Date?

    public init() {}

    public mutating func next(for progress: ProcessingProgress, at now: Date) -> Announcement? {
        let reached = Self.milestones.last { progress.percent >= $0 } ?? 0
        guard let stage else {
            self.stage = progress.stage
            milestone = reached
            return nil
        }
        if progress.stage != stage {
            self.stage = progress.stage
            milestone = max(milestone, reached)
            announcedAt = now
            return .stage(progress.stage, percent: progress.percent)
        }
        guard reached > milestone else { return nil }
        if let announcedAt, now.timeIntervalSince(announcedAt) < Self.minimumInterval { return nil }
        milestone = reached
        announcedAt = now
        return .milestone(percent: reached)
    }
}
