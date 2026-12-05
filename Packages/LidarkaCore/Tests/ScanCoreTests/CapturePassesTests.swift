import Foundation
import Testing
@testable import ScanCore

@Suite("Capture passes: flip, higher, finish")
struct CapturePassesTests {
    @Test func anObjectPlansThreePassesAndCountsBeyond() {
        var passes = CapturePasses(mode: .object)
        #expect(passes.number == 1)
        #expect(passes.planned == 3)
        #expect(passes.current.kind == .first)
        passes.begin(.flipped, totalShots: 60)
        passes.begin(.flipped, totalShots: 120)
        passes.begin(.higher, totalShots: 170)
        #expect(passes.number == 4)
        #expect(passes.planned == 4)
        #expect(passes.passes.map(\.kind) == [.first, .flipped, .flipped, .higher])
        #expect(passes.passes[0].endShots == 60)
        #expect(passes.passes[1].shots(total: 999) == 60)
        #expect(passes.current.shots(total: 180) == 10)
    }

    @Test func anAreaIsOnePass() {
        let passes = CapturePasses(mode: .area)
        #expect(passes.planned == 1)
        let plan = passes.betweenPasses(totalShots: 40)
        #expect(plan.recommended == .finish)
        #expect(!plan.canFlip)
        #expect(plan.remaining == 0)
    }

    @Test func afterTheFirstCompletePassFlipIsRecommendedWithTwoToGo() {
        var passes = CapturePasses(mode: .object)
        passes.markCurrentComplete()
        passes.endCurrent(totalShots: 92, complete: true)
        let plan = passes.betweenPasses(totalShots: 92)
        #expect(plan == BetweenPassesPlan(finishedPass: 1, shotsInPass: 92, canFlip: true, remaining: 2, recommended: .flip))
    }

    @Test func notFlippableRecommendsAnotherLapFromHigherUp() {
        var passes = CapturePasses(mode: .object)
        passes.discourageFlip()
        passes.endCurrent(totalShots: 80, complete: true)
        let plan = passes.betweenPasses(totalShots: 80)
        #expect(!plan.canFlip)
        #expect(plan.recommended == .higher)
        #expect(plan.remaining == 2)
    }

    @Test func afterThreePassesFinishIsRecommended() {
        var passes = CapturePasses(mode: .object)
        passes.endCurrent(totalShots: 60, complete: true)
        passes.begin(.flipped, totalShots: 60)
        passes.endCurrent(totalShots: 120, complete: true)
        passes.begin(.flipped, totalShots: 120)
        passes.endCurrent(totalShots: 175, complete: true)
        let plan = passes.betweenPasses(totalShots: 175)
        #expect(plan.finishedPass == 3)
        #expect(plan.shotsInPass == 55)
        #expect(plan.remaining == 0)
        #expect(plan.recommended == .finish)
    }

    @Test func aPassEndedEarlyStillCountsTowardsThePlan() {
        var passes = CapturePasses(mode: .object)
        passes.endCurrent(totalShots: 30, complete: false)
        #expect(!passes.current.isComplete)
        #expect(passes.betweenPasses(totalShots: 30).remaining == 2)
        passes.reopenCurrent()
        #expect(passes.current.isRunning)
    }

    @Test func statsCountPassesWithShots() {
        var passes = CapturePasses(mode: .object)
        #expect(passes.countForStats(totalShots: 0) == 0)
        #expect(passes.countForStats(totalShots: 3) == 1)
        passes.begin(.flipped, totalShots: 60)
        #expect(passes.countForStats(totalShots: 60) == 1)
        #expect(passes.countForStats(totalShots: 61) == 2)
    }

    @Test func endingTwiceKeepsTheFirstEnd() {
        var passes = CapturePasses(mode: .object, startShots: 0)
        passes.endCurrent(totalShots: 50, complete: true)
        passes.endCurrent(totalShots: 70, complete: false)
        #expect(passes.current.endShots == 50)
        #expect(passes.current.isComplete)
    }
}

@Suite("Capture progress ring and VoiceOver quarters")
struct CaptureProgressTests {
    @Test func anObjectPassIsEstimatedFromItsShareOfTheLimit() {
        var passes = CapturePasses(mode: .object)
        // 200 shots / 3 passes ≈ 66.7 per pass.
        #expect(abs(CaptureProgress.estimate(passes: passes, totalShots: 33, maximumShots: 200) - 0.495) < 0.001)
        // Never 100 % before the session says the dial is full.
        #expect(CaptureProgress.estimate(passes: passes, totalShots: 150, maximumShots: 200) == CaptureProgress.ceilingBeforeComplete)
        passes.markCurrentComplete()
        #expect(CaptureProgress.estimate(passes: passes, totalShots: 70, maximumShots: 200) == 1)
        // The next pass starts from zero.
        passes.begin(.flipped, totalShots: 70)
        #expect(CaptureProgress.estimate(passes: passes, totalShots: 70, maximumShots: 200) == 0)
    }

    @Test func aSmallLimitStillExpectsTwentyShotsPerPass() {
        let passes = CapturePasses(mode: .object)
        #expect(CaptureProgress.estimate(passes: passes, totalShots: 10, maximumShots: 30) == 0.5)
        #expect(CaptureProgress.estimate(passes: passes, totalShots: 10, maximumShots: 0) == 0)
    }

    @Test func anAreaIsTheShareOfTheLimit() {
        let passes = CapturePasses(mode: .area)
        #expect(CaptureProgress.estimate(passes: passes, totalShots: 50, maximumShots: 200) == 0.25)
        #expect(CaptureProgress.estimate(passes: passes, totalShots: 250, maximumShots: 200) == 1)
    }

    @Test func quartersAreAnnouncedGoingUpOnly() {
        #expect(CaptureProgress.quarterCrossed(from: 0.2, to: 0.26) == 25)
        #expect(CaptureProgress.quarterCrossed(from: 0.26, to: 0.4) == nil)
        #expect(CaptureProgress.quarterCrossed(from: 0.49, to: 0.8) == 75)
        #expect(CaptureProgress.quarterCrossed(from: 0.9, to: 1) == 100)
        #expect(CaptureProgress.quarterCrossed(from: 0.8, to: 0.1) == nil)
    }
}
