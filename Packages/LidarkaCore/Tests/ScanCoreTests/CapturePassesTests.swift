import Foundation
import Testing
@testable import ScanCore

@Suite("Capture passes: done now or another lap")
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

    @Test func anAreaIsOnePassWithNoLap() {
        let passes = CapturePasses(mode: .area)
        #expect(passes.planned == 1)
        let plan = passes.betweenPasses(totalShots: 40)
        #expect(plan.lap == nil)
        #expect(plan.otherLap == nil)
        #expect(!plan.canFlip)
        #expect(plan.remaining == 0)
        #expect(plan.isPlanDone)
        #expect(plan.gap == .nothing)
    }

    @Test func afterTheFirstPassAQuickModelLacksTheBottomAndTheLapIsAFlip() {
        var passes = CapturePasses(mode: .object)
        passes.markCurrentComplete()
        passes.endCurrent(totalShots: 92, complete: true)
        let plan = passes.betweenPasses(totalShots: 92)
        #expect(plan == BetweenPassesPlan(
            finishedPass: 1, shotsInPass: 92, canFlip: true, remaining: 2,
            lap: .flip, otherLap: .higher, gap: .openBottom))
        #expect(!plan.isPlanDone)
    }

    @Test func notFlippableMakesTheLapOneFromHigherUpAndFlipTheQuietOption() {
        var passes = CapturePasses(mode: .object)
        passes.discourageFlip()
        passes.endCurrent(totalShots: 80, complete: true)
        let plan = passes.betweenPasses(totalShots: 80)
        #expect(!plan.canFlip)
        #expect(plan.lap == .higher)
        #expect(plan.otherLap == .flip)
        #expect(plan.remaining == 2)
        #expect(plan.gap == .openBottom)
    }

    @Test func aFlippedPassWithShotsBringsTheBottom() {
        var passes = CapturePasses(mode: .object)
        passes.endCurrent(totalShots: 60, complete: true)
        passes.begin(.flipped, totalShots: 60)
        // A flipped pass with no shots yet gives no bottom.
        #expect(passes.betweenPasses(totalShots: 60).gap == .openBottom)
        passes.endCurrent(totalShots: 120, complete: true)
        let plan = passes.betweenPasses(totalShots: 120)
        #expect(plan.gap == .lessDetail)
        #expect(plan.lap == .flip)
        #expect(plan.remaining == 1)
    }

    @Test func lapsFromHigherUpNeverCloseTheBottom() {
        var passes = CapturePasses(mode: .object)
        passes.discourageFlip()
        passes.endCurrent(totalShots: 50, complete: true)
        passes.begin(.higher, totalShots: 50)
        passes.endCurrent(totalShots: 100, complete: true)
        passes.begin(.higher, totalShots: 100)
        passes.endCurrent(totalShots: 150, complete: true)
        let plan = passes.betweenPasses(totalShots: 150)
        #expect(plan.isPlanDone)
        #expect(plan.gap == .openBottom)
    }

    @Test func afterThreePassesThePlanIsDoneAndAnotherLapIsStillOffered() {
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
        #expect(plan.isPlanDone)
        #expect(plan.gap == .nothing)
        #expect(plan.lap == .flip)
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
    @Test func anObjectHasNoRingApplesDialIsTheProgress() {
        #expect(CaptureProgress.ring(mode: .object, totalShots: 0, maximumShots: 200) == nil)
        #expect(CaptureProgress.ring(mode: .object, totalShots: 150, maximumShots: 200) == nil)
    }

    @Test func anAreaIsTheShareOfTheLimit() {
        #expect(CaptureProgress.ring(mode: .area, totalShots: 50, maximumShots: 200) == 0.25)
        #expect(CaptureProgress.ring(mode: .area, totalShots: 250, maximumShots: 200) == 1)
        #expect(CaptureProgress.ring(mode: .area, totalShots: 10, maximumShots: 0) == 0)
    }

    @Test func quartersAreAnnouncedGoingUpOnly() {
        #expect(CaptureProgress.quarterCrossed(from: 0.2, to: 0.26) == 25)
        #expect(CaptureProgress.quarterCrossed(from: 0.26, to: 0.4) == nil)
        #expect(CaptureProgress.quarterCrossed(from: 0.49, to: 0.8) == 75)
        #expect(CaptureProgress.quarterCrossed(from: 0.9, to: 1) == 100)
        #expect(CaptureProgress.quarterCrossed(from: 0.8, to: 0.1) == nil)
    }
}

@Suite("Capture shot counter: the count, the limit only near it")
struct CaptureShotCounterTests {
    @Test func farFromTheLimitOnlyTheCount() {
        #expect(CaptureShotCounter(shots: 0, maximum: 200) == .count(0))
        #expect(CaptureShotCounter(shots: 16, maximum: 200) == .count(16))
        #expect(CaptureShotCounter(shots: 159, maximum: 200) == .count(159))
    }

    @Test func fromEightyPerCentWhatIsLeft() {
        #expect(CaptureShotCounter(shots: 160, maximum: 200) == .nearLimit(shots: 160, remaining: 40))
        #expect(CaptureShotCounter(shots: 170, maximum: 200) == .nearLimit(shots: 170, remaining: 30))
        #expect(CaptureShotCounter(shots: 199, maximum: 200) == .nearLimit(shots: 199, remaining: 1))
        // 80 % of 99 is 79.2: the next whole shot is the first near the limit.
        #expect(CaptureShotCounter(shots: 80, maximum: 99) == .nearLimit(shots: 80, remaining: 19))
        #expect(CaptureShotCounter(shots: 79, maximum: 99) == .count(79))
    }

    @Test func atTheLimitAClearState() {
        #expect(CaptureShotCounter(shots: 200, maximum: 200) == .atLimit(200))
        #expect(CaptureShotCounter(shots: 204, maximum: 200) == .atLimit(204))
    }

    @Test func anUnknownLimitShowsTheCount() {
        #expect(CaptureShotCounter(shots: 16, maximum: 0) == .count(16))
        #expect(CaptureShotCounter(shots: -3, maximum: 200) == .count(0))
    }
}
