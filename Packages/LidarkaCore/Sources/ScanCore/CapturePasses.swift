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
/// one upright and two flipped (the spike's protocol) for the full model; after any pass the person
/// may stop with a quicker one. An area is one freeform pass.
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


    /// What S10 offers after the current pass: done now with the model so far, or another lap for a
    /// more accurate one. The two are equals: a quick model is a fine test, so neither is pushed.
    public func betweenPasses(totalShots: Int) -> BetweenPassesPlan {
        let done = passes.filter(\.isComplete).count
        let remaining = mode == .object ? max(Self.plannedForObject - max(done, number), 0) : 0
        let canFlip = mode == .object && !isFlipDiscouraged
        let hasBottom = passes.contains { $0.kind == .flipped && $0.shots(total: totalShots) > 0 }
        let gap: BetweenPassesPlan.Gap
        if mode != .object {
            gap = .nothing
        } else if !hasBottom {
            gap = .openBottom
        } else {
            gap = remaining > 0 ? .lessDetail : .nothing
        }
        return BetweenPassesPlan(
            finishedPass: number,
            shotsInPass: current.shots(total: totalShots),
            canFlip: canFlip,
            remaining: remaining,
            lap: mode == .object ? (canFlip ? .flip : .higher) : nil,
            otherLap: mode == .object ? (canFlip ? .higher : .flip) : nil,
            gap: gap)
    }
}

/// S10 «Між проходами»: «Готово — швидка модель» and «Ще коло — точніша модель», as equals.
public struct BetweenPassesPlan: Equatable, Sendable {
    public enum Choice: Sendable, Equatable {
        /// «Перевернути»: `beginNewScanPassAfterFlip()`.
        case flip
        /// «Коло вище»: `beginNewScanPass()`, another lap from higher up.
        case higher
        /// «Готово»: to the review (S11).
        case finish
    }

    /// What a model from the passes so far lacks: the honest line under «Готово».
    public enum Gap: Sendable, Equatable {
        /// No flipped pass with shots yet: the bottom stays open.
        case openBottom
        /// The bottom is in, but the plan of three is not: less detail.
        case lessDetail
        /// Nothing the plan would add (an area; three passes with a bottom).
        case nothing
    }

    public var finishedPass: Int
    public var shotsInPass: Int
    /// Flipping is offered without reservation (no `objectNotFlippable`).
    public var canFlip: Bool
    /// Passes left to the plan of three.
    public var remaining: Int
    /// The lap «Ще коло» starts: a flip while flipping works, else one from higher up. Nil for an area.
    public var lap: Choice?
    /// The other kind of lap, offered as a quiet link («Не перевертається?», «Все одно перевернути»).
    public var otherLap: Choice?
    public var gap: Gap

    public init(
        finishedPass: Int, shotsInPass: Int, canFlip: Bool, remaining: Int,
        lap: Choice?, otherLap: Choice?, gap: Gap
    ) {
        self.finishedPass = finishedPass
        self.shotsInPass = shotsInPass
        self.canFlip = canFlip
        self.remaining = remaining
        self.lap = lap
        self.otherLap = otherLap
        self.gap = gap
    }

    /// The plan of three passes is done: «Готово — повна модель» rather than «швидка».
    public var isPlanDone: Bool { remaining == 0 }
}

/// The HUD's progress ring. For an object there is none: Object Capture's dial in `ObjectCaptureView`
/// fills by the angles covered, not by a number of shots, and the session publishes only that the
/// pass is complete. A ring from the shot count disagreed with the dial and read as a shot target.
/// For an area the ring is the share of the device's shot limit: the limit is all an area has.
public enum CaptureProgress {
    /// The ring's fill from 0 to 1, or nil when the HUD shows no ring.
    public static func ring(mode: CaptureMode, totalShots: Int, maximumShots: Int) -> Double? {
        switch mode {
        case .object:
            return nil
        case .area, .quickLidar, .room, .photos:
            guard maximumShots > 0 else { return 0 }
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

/// The HUD's shot counter (S09). The device's maximum (`maximumNumberOfInputImages`) is a ceiling,
/// not a target, so the counter shows the shots alone and brings the limit up only near it.
public enum CaptureShotCounter: Equatable, Sendable {
    /// «16 кадрів».
    case count(Int)
    /// From `nearLimitPercent` of the limit: «ще 30 до ліміту».
    case nearLimit(shots: Int, remaining: Int)
    /// The limit is reached: «200 кадрів — ліміт».
    case atLimit(Int)

    /// The share of the limit, in per cent, from which the counter shows what is left.
    public static let nearLimitPercent = 80

    /// - Parameter maximum: the device's limit; 0 while the session has not reported it.
    public init(shots: Int, maximum: Int) {
        let shots = max(shots, 0)
        if maximum <= 0 {
            self = .count(shots)
        } else if shots >= maximum {
            self = .atLimit(shots)
        } else if shots * 100 >= maximum * Self.nearLimitPercent {
            self = .nearLimit(shots: shots, remaining: maximum - shots)
        } else {
            self = .count(shots)
        }
    }
}
