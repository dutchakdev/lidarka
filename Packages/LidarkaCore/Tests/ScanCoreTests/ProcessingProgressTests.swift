import Foundation
import Testing
@testable import ScanCore

@Suite("Processing progress, time left and announcements")
struct ProcessingProgressTests {
    static let start = Date(timeIntervalSince1970: 1_796_000_000)

    @Test func progressNeverGoesBackAndStopsShortOfDone() {
        var progress = ProcessingProgress()
        progress.advance(fraction: 0.4)
        progress.advance(fraction: 0.3)
        progress.advance(fraction: .nan)
        #expect(progress.fraction == 0.4)
        #expect(progress.percent == 40)
        progress.advance(fraction: 1)
        #expect(progress.percent == 99)

        let movedOn = progress.advance(to: .textures)
        let wentBack = progress.advance(to: .reconstruction)
        let stayed = progress.advance(to: .textures)
        #expect(movedOn)
        #expect(!wentBack)
        #expect(!stayed)
        #expect(progress.stage == .textures)
    }

    @Test func withoutTheSessionsStageTheFractionDecides() {
        #expect(ProcessingProgress.fallbackStage(fraction: 0.5, inputComplete: false) == .frames)
        #expect(ProcessingProgress.fallbackStage(fraction: 0, inputComplete: true) == .reconstruction)
        #expect(ProcessingProgress.fallbackStage(fraction: 0.8, inputComplete: true) == .textures)
        #expect(ProcessingProgress.fallbackStage(fraction: 0.95, inputComplete: true) == .saving)
    }

    @Test func theSessionsEstimateComesFirstThenThePace() {
        var eta = ETAEstimator(startedAt: Self.start)
        // Too early and too little progress for the pace.
        eta.observe(fraction: 0.01, systemEstimate: nil, at: Self.start.addingTimeInterval(5))
        #expect(eta.remaining(at: Self.start.addingTimeInterval(5)) == nil)

        // 20 % in 60 s: 240 s left.
        eta.observe(fraction: 0.2, systemEstimate: nil, at: Self.start.addingTimeInterval(60))
        #expect(eta.remaining(at: Self.start.addingTimeInterval(60)) == 240)
        // Counted down between samples, never below zero.
        #expect(eta.remaining(at: Self.start.addingTimeInterval(100)) == 200)
        #expect(eta.remaining(at: Self.start.addingTimeInterval(1_000)) == 0)

        // The session's own estimate is smoothed in, not jumped to.
        var smoothed = ETAEstimator(startedAt: Self.start)
        smoothed.observe(fraction: 0, systemEstimate: 300, at: Self.start)
        smoothed.observe(fraction: 0, systemEstimate: 100, at: Self.start)
        #expect(smoothed.remaining(at: Self.start) == 240)
    }

    @Test(arguments: [
        (nil, nil),
        (-1, nil),
        (0, 0),
        (29, 0),
        (30, 1),
        (61, 2),
        (600, 10),
        (601, 15),
        (1_380, 25),
        (3_600, 60),
    ] as [(TimeInterval?, Int?)])
    func timeLeftReadsInWholeMinutes(_ seconds: TimeInterval?, _ minutes: Int?) {
        #expect(ProcessingETA.displayMinutes(seconds) == minutes)
    }

    @Test func announcementsFollowStagesAndMilestonesNotEveryPercent() {
        var announcements = ProgressAnnouncements()
        var progress = ProcessingProgress(stage: .frames, fraction: 0.05)
        #expect(announcements.next(for: progress, at: Self.start) == nil)  // baseline

        progress.advance(fraction: 0.12)
        #expect(announcements.next(for: progress, at: Self.start.addingTimeInterval(5)) == nil)

        progress.advance(to: .reconstruction)
        #expect(announcements.next(for: progress, at: Self.start.addingTimeInterval(10)) == .stage(.reconstruction, percent: 12))

        // 25 % too soon after the stage: held back, then said once.
        progress.advance(fraction: 0.26)
        #expect(announcements.next(for: progress, at: Self.start.addingTimeInterval(15)) == nil)
        #expect(announcements.next(for: progress, at: Self.start.addingTimeInterval(30)) == .milestone(percent: 25))
        #expect(announcements.next(for: progress, at: Self.start.addingTimeInterval(60)) == nil)

        // A jump past two milestones says the last one.
        progress.advance(fraction: 0.8)
        #expect(announcements.next(for: progress, at: Self.start.addingTimeInterval(90)) == .milestone(percent: 75))
    }

    @Test func aRunResumedPastMilestonesStartsQuiet() {
        var announcements = ProgressAnnouncements()
        let progress = ProcessingProgress(stage: .textures, fraction: 0.6)
        #expect(announcements.next(for: progress, at: Self.start) == nil)
        #expect(announcements.next(for: progress, at: Self.start.addingTimeInterval(60)) == nil)
    }
}
