import Foundation
import Testing
@testable import ScanCore

@Suite("Capture guidance: lasting problems and stalled shots, one hint at a time")
struct CaptureGuidanceTests {
    static let t0 = Date(timeIntervalSince1970: 1_796_486_400)

    /// Feeds the same issues at `seconds` after t0.
    @discardableResult
    static func feed(
        _ tracker: inout CaptureGuidanceTracker, _ issues: Set<CaptureIssue>, at seconds: TimeInterval,
        stage: CaptureStage? = .capturing, watchesShots: Bool = true
    ) -> CaptureGuidanceTracker.Change {
        tracker.update(issues: issues, stage: stage, watchesShots: watchesShots, at: t0 + seconds)
    }

    @Test func aProblemBecomesAHintOnlyOnceItLasts() {
        var tracker = CaptureGuidanceTracker()
        let first = Self.feed(&tracker, [.tooClose], at: 0)
        #expect(tracker.shown == nil)
        #expect(first.recheckAt == Self.t0 + CaptureGuidanceTracker.persistAfter)
        Self.feed(&tracker, [.tooClose], at: 2.9)
        #expect(tracker.shown == nil)
        let lasting = Self.feed(&tracker, [.tooClose], at: 3)
        #expect(lasting.changed)
        #expect(tracker.shown == CaptureGuidance(issue: .tooClose))
    }

    @Test func aBlinkingProblemStillLastsAndTheHintDoesNotFlicker() {
        var tracker = CaptureGuidanceTracker()
        var changes = 0
        // movingTooFast blinks: on 0.5 s, off 1 s, again and again.
        var time: TimeInterval = 0
        while time < 9 {
            if Self.feed(&tracker, [.movingTooFast], at: time).changed { changes += 1 }
            if Self.feed(&tracker, [], at: time + 0.5).changed { changes += 1 }
            time += 1.5
        }
        #expect(tracker.shown == CaptureGuidance(issue: .movingTooFast))
        #expect(changes == 1)
    }

    @Test func theHintLeavesOnceTheProblemIsGoneForAMoment() {
        var tracker = CaptureGuidanceTracker()
        Self.feed(&tracker, [.lowLight], at: 0)
        Self.feed(&tracker, [.lowLight], at: 3)
        #expect(tracker.shown?.issue == .lowLight)
        let gone = Self.feed(&tracker, [], at: 4)
        #expect(!gone.changed)
        #expect(gone.recheckAt == Self.t0 + 4 + CaptureGuidanceTracker.gapTolerance)
        #expect(tracker.shown?.issue == .lowLight)
        let resolved = Self.feed(&tracker, [], at: 5.5)
        #expect(resolved.changed)
        #expect(tracker.shown == nil)
    }

    @Test func theMostImportantLastingProblemWinsLightFirst() {
        var tracker = CaptureGuidanceTracker()
        Self.feed(&tracker, [.objectNotDetected, .movingTooFast, .tooClose, .lowLight], at: 0)
        Self.feed(&tracker, [.objectNotDetected, .movingTooFast, .tooClose, .lowLight], at: 3)
        #expect(tracker.shown?.issue == .lowLight)
        #expect(CaptureGuidanceTracker.priority.firstIndex(of: .lowLight)! < CaptureGuidanceTracker.priority.firstIndex(of: .tooClose)!)
        #expect(CaptureGuidanceTracker.priority.firstIndex(of: .tooClose)! < CaptureGuidanceTracker.priority.firstIndex(of: .movingTooFast)!)
        #expect(CaptureGuidanceTracker.priority.firstIndex(of: .movingTooFast)! < CaptureGuidanceTracker.priority.firstIndex(of: .objectNotDetected)!)
    }

    @Test func aMoreImportantProblemReplacesTheHintOnlyAfterTheHold() {
        var tracker = CaptureGuidanceTracker()
        Self.feed(&tracker, [.objectNotDetected], at: 0)
        Self.feed(&tracker, [.objectNotDetected], at: 3)
        #expect(tracker.shown?.issue == .objectNotDetected)
        // tooClose appears at 3.5 and lasts from 6.5; the hint has been up since 3, held until 7.
        Self.feed(&tracker, [.objectNotDetected, .tooClose], at: 3.5)
        let waiting = Self.feed(&tracker, [.objectNotDetected, .tooClose], at: 6.5)
        #expect(!waiting.changed)
        #expect(waiting.recheckAt == Self.t0 + 3 + CaptureGuidanceTracker.minimumDisplay)
        #expect(tracker.shown?.issue == .objectNotDetected)
        Self.feed(&tracker, [.objectNotDetected, .tooClose], at: 7)
        #expect(tracker.shown?.issue == .tooClose)
    }

    @Test func aLesserProblemNeverReplacesALastingOne() {
        var tracker = CaptureGuidanceTracker()
        Self.feed(&tracker, [.tooFar], at: 0)
        Self.feed(&tracker, [.tooFar, .outOfFrame], at: 3)
        Self.feed(&tracker, [.tooFar, .outOfFrame], at: 20)
        #expect(tracker.shown?.issue == .tooFar)
    }

    @Test func noShotsForTenSecondsSaysWhy() {
        var tracker = CaptureGuidanceTracker()
        let start = Self.feed(&tracker, [], at: 0)
        #expect(start.recheckAt == Self.t0 + CaptureGuidanceTracker.stallAfter)
        Self.feed(&tracker, [], at: 9.9)
        #expect(tracker.shown == nil)
        // No reported cause: «Кадри не знімаються», walk around.
        Self.feed(&tracker, [], at: 10)
        #expect(tracker.shown == CaptureGuidance(issue: nil, isStalled: true))
        // A shot: the stall is over.
        tracker.shotTaken(at: Self.t0 + 11)
        Self.feed(&tracker, [], at: 11)
        #expect(tracker.shown == nil)
        Self.feed(&tracker, [], at: 20.9)
        #expect(tracker.shown == nil)
        Self.feed(&tracker, [], at: 21)
        #expect(tracker.shown?.isStalled == true)
    }

    @Test func aStallNamesWhatIsReportedEvenIfItHasNotLastedYet() {
        var tracker = CaptureGuidanceTracker()
        Self.feed(&tracker, [], at: 0)
        Self.feed(&tracker, [.tooFar], at: 9)
        Self.feed(&tracker, [.tooFar], at: 10)
        #expect(tracker.shown == CaptureGuidance(issue: .tooFar, isStalled: true))
    }

    @Test func noStallWithoutAutomaticShotsOrOutsideCapturing() {
        var manual = CaptureGuidanceTracker()
        Self.feed(&manual, [], at: 0, watchesShots: false)
        Self.feed(&manual, [], at: 30, watchesShots: false)
        #expect(manual.shown == nil)

        var box = CaptureGuidanceTracker()
        Self.feed(&box, [], at: 0, stage: .detecting)
        Self.feed(&box, [], at: 30, stage: .detecting)
        #expect(box.shown == nil)

        // Switching automatic shots back on starts the clock over.
        Self.feed(&manual, [], at: 31)
        Self.feed(&manual, [], at: 40)
        #expect(manual.shown == nil)
        Self.feed(&manual, [], at: 41)
        #expect(manual.shown?.isStalled == true)
    }

    @Test func objectNotDetectedGuidesWhileCapturingButNotWhileAiming() {
        #expect(CaptureGuidanceTracker.guides(.objectNotDetected, in: .capturing))
        #expect(CaptureGuidanceTracker.guides(.objectNotDetected, in: .detecting))
        #expect(!CaptureGuidanceTracker.guides(.objectNotDetected, in: .aiming))
        #expect(!CaptureGuidanceTracker.guides(.shotLimitReached, in: .capturing))
        #expect(!CaptureGuidanceTracker.guides(.trackingLost, in: .detecting))

        var tracker = CaptureGuidanceTracker()
        Self.feed(&tracker, [.lowLight], at: 0, stage: .aiming)
        Self.feed(&tracker, [.lowLight], at: 5, stage: .aiming)
        #expect(tracker.shown == nil)
    }

    @Test func aPauseForgetsTheHintAndTheClock() {
        var tracker = CaptureGuidanceTracker()
        Self.feed(&tracker, [.tooDark], at: 0)
        Self.feed(&tracker, [.tooDark], at: 3)
        #expect(tracker.shown?.issue == .tooDark)
        let paused = Self.feed(&tracker, [.tooDark], at: 4, stage: nil)
        #expect(paused.changed)
        #expect(paused.recheckAt == nil)
        #expect(tracker.shown == nil)
        // Back: the problem has to last again; the stall clock starts again.
        Self.feed(&tracker, [.tooDark], at: 60)
        #expect(tracker.shown == nil)
        Self.feed(&tracker, [.tooDark], at: 63)
        #expect(tracker.shown?.issue == .tooDark)
        #expect(tracker.shown?.isStalled == false)
    }

    /// The journal's session: a minute in Object mode with `objectNotDetected` throughout, low
    /// light, too close and too fast blinking over it, 16 shots in the first seconds.
    @Test func theJournalsMinuteGetsOneSteadyHint() {
        var tracker = CaptureGuidanceTracker()
        var shown: [CaptureGuidance?] = []
        var time: TimeInterval = 0
        var step = 0
        while time < 60 {
            if time < 8, step % 2 == 0 { tracker.shotTaken(at: Self.t0 + time) }
            var issues: Set<CaptureIssue> = [.objectNotDetected]
            switch step % 4 {
            case 0: issues.insert(.lowLight)
            case 1: issues.formUnion([.tooClose, .lowLight])
            case 2: issues.insert(.movingTooFast)
            default: break
            }
            if Self.feed(&tracker, issues, at: time).changed { shown.append(tracker.shown) }
            time += 0.7
            step += 1
        }
        // Low light lasts (its gaps are shorter than the tolerance): it is the hint, then the reason shots stall.
        #expect(shown.first == CaptureGuidance(issue: .lowLight))
        #expect(shown.last == CaptureGuidance(issue: .lowLight, isStalled: true))
        #expect(shown.count == 2)
    }
}
