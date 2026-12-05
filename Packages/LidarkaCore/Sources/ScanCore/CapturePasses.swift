import Foundation

/// How a capture pass began (brief F2: flip onto a side, or another lap from higher up).
public enum CapturePassKind: String, Codable, Sendable {
    /// The first lap around the object (or the whole freeform capture of an area).
    case first
    /// After `beginNewScanPassAfterFlip()`: the object lies on another side, a new box.
    case flipped
    /// After `beginNewScanPass()`: same box, another height.
    case higher
}

/// One lap around the object.
public struct CapturePass: Equatable, Sendable {
    /// 1-based.
    public var number: Int
    public var kind: CapturePassKind
    /// Shots taken in the whole capture when the pass began.
    public var startShots: Int
    /// Shots taken in the whole capture when the pass ended; nil while it runs.
    public var endShots: Int?
    /// Object Capture filled its dial (`userCompletedScanPass`), rather than the person ending early.
    public var isComplete: Bool

    public init(number: Int, kind: CapturePassKind, startShots: Int, endShots: Int? = nil, isComplete: Bool = false) {
        self.number = number
        self.kind = kind
        self.startShots = startShots
        self.endShots = endShots
        self.isComplete = isComplete
    }

    public var isRunning: Bool { endShots == nil }

    /// Shots in this pass, given the capture's running total.
    public func shots(total: Int) -> Int {
        max((endShots ?? total) - startShots, 0)
    }
}

/// The passes of one capture and what S10 offers between them. Object mode plans three passes:
/// one upright and two flipped (the spike's protocol); an area is one freeform pass.
public struct CapturePasses: Equatable, Sendable {
    /// Passes planned for an object: «Прохід N з 3».
    public static let plannedForObject = 3

    public let mode: CaptureMode
    public private(set) var passes: [CapturePass]
    /// Object Capture reported `objectNotFlippable`: flipping is discouraged from now on.
    public private(set) var isFlipDiscouraged = false

    public init(mode: CaptureMode, startShots: Int = 0) {
        self.mode = mode
        passes = [CapturePass(number: 1, kind: .first, startShots: startShots)]
    }

    public var current: CapturePass { passes[passes.count - 1] }
    /// The pass on screen, 1-based.
    public var number: Int { passes.count }
    /// «з 3»: the plan, or more once the person went beyond it.
    public var planned: Int { mode == .object ? max(Self.plannedForObject, number) : 1 }
    /// Passes that ended (complete or not).
    public var endedCount: Int { passes.filter { !$0.isRunning }.count }
    /// Passes worth counting in the scan's stats: ended ones and a running one with shots.
    public func countForStats(totalShots: Int) -> Int {
        passes.filter { !$0.isRunning || $0.shots(total: totalShots) > 0 }.count
    }

    /// `objectNotFlippable` arrived.
    public mutating func discourageFlip() {
        isFlipDiscouraged = true
    }

    /// The running pass ends: the dial is full (`complete`) or the person ended it early.
    public mutating func endCurrent(totalShots: Int, complete: Bool) {
        guard current.isRunning else { return }
        passes[passes.count - 1].endShots = max(totalShots, current.startShots)
        passes[passes.count - 1].isComplete = complete
    }

    /// The running pass reached a full dial without ending (the session asks what next).
    public mutating func markCurrentComplete() {
        passes[passes.count - 1].isComplete = true
    }

    /// Starts the next pass. Ends the running one first, as not complete.
    public mutating func begin(_ kind: CapturePassKind, totalShots: Int) {
        endCurrent(totalShots: totalShots, complete: current.isComplete)
        passes.append(CapturePass(number: passes.count + 1, kind: kind, startShots: totalShots))
    }

    /// The pass ended but the person goes on with the same one (S11 «Доснімати» before the dial
    /// was full): reopen it.
    public mutating func reopenCurrent() {
        passes[passes.count - 1].endShots = nil
    }

    /// What S10 offers after the current pass.
    public func betweenPasses(totalShots: Int) -> BetweenPassesPlan {
        let done = passes.filter(\.isComplete).count
        let remaining = mode == .object ? max(Self.plannedForObject - max(done, number), 0) : 0
        let canFlip = mode == .object && !isFlipDiscouraged
        let recommended: BetweenPassesPlan.Choice
        if mode != .object || remaining == 0 {
            recommended = .finish
        } else {
            recommended = canFlip ? .flip : .higher
        }
        return BetweenPassesPlan(
            finishedPass: number,
            shotsInPass: current.shots(total: totalShots),
            canFlip: canFlip,
            remaining: remaining,
            recommended: recommended)
    }
}

/// S10 «Між проходами».
public struct BetweenPassesPlan: Equatable, Sendable {
    public enum Choice: Sendable, Equatable {
        /// «Перевернути»: `beginNewScanPassAfterFlip()`.
        case flip
        /// «Не перевертається»: `beginNewScanPass()`, another lap from higher up.
        case higher
        /// «Завершити зйомку»: to the review (S11).
        case finish
    }

    public var finishedPass: Int
    public var shotsInPass: Int
    /// Flipping is offered without reservation (no `objectNotFlippable`).
    public var canFlip: Bool
    /// Passes left to the plan of three («ще 2 проходи»).
    public var remaining: Int
    public var recommended: Choice

    public init(finishedPass: Int, shotsInPass: Int, canFlip: Bool, remaining: Int, recommended: Choice) {
        self.finishedPass = finishedPass
        self.shotsInPass = shotsInPass
        self.canFlip = canFlip
        self.remaining = remaining
        self.recommended = recommended
    }
}

/// The HUD's progress ring. Object Capture does not publish how full its dial is, so for an object
/// this estimates the running pass from its shots against an even share of the device's shot
/// limit, held below 100 % until the session reports the pass complete. For an area it is the
/// share of the shot limit used. The dial in `ObjectCaptureView` stays the ground truth.
public enum CaptureProgress {
    /// Below this the estimate never claims a pass is done.
    public static let ceilingBeforeComplete = 0.95
    /// The fewest shots a pass is expected to take, whatever the limit.
    public static let minimumShotsPerPass = 20

    public static func estimate(passes: CapturePasses, totalShots: Int, maximumShots: Int) -> Double {
        guard maximumShots > 0 else { return 0 }
        switch passes.mode {
        case .object:
            if passes.current.isComplete { return 1 }
            let share = max(Double(maximumShots) / Double(CapturePasses.plannedForObject), Double(minimumShotsPerPass))
            return min(Double(passes.current.shots(total: totalShots)) / share, ceilingBeforeComplete)
        case .area, .quickLidar, .room:
            return min(max(Double(totalShots) / Double(maximumShots), 0), 1)
        }
    }

    /// VoiceOver reads progress every 25 % (brief §11): the quarter crossed going up, if any.
    public static func quarterCrossed(from old: Double, to new: Double) -> Int? {
        let before = Int((min(max(old, 0), 1) * 4).rounded(.down))
        let after = Int((min(max(new, 0), 1) * 4).rounded(.down))
        return after > before ? after * 25 : nil
    }
}
