import Foundation
import Testing
@testable import Lidarka

@Suite("Lab journal")
struct LabJournalTests {
    // MARK: Capture

    @Test func passesFollowTheCapture() throws {
        var report = LabFixture.report()
        report.startCapture(t: 1)
        report.recordCaptureState("capturing", t: 10)
        report.recordShots(40)
        report.completePass(t: 50)
        report.completePass(t: 55)  // once
        report.beginPass(flipped: true, t: 60)
        report.recordShots(75)
        report.completePass(t: 90)
        report.beginPass(flipped: false, t: 95)
        report.recordShots(100)
        report.endCapture(.completed, t: 120)

        let passes = report.capture.passes
        #expect(passes.count == 3)
        #expect(passes[0] == ScanPass(index: 1, flipped: false, startedT: 10, shotsAtStart: 0, completedT: 50, shotsAtEnd: 40))
        #expect(passes[1] == ScanPass(index: 2, flipped: true, startedT: 60, shotsAtStart: 40, completedT: 90, shotsAtEnd: 75))
        #expect(passes[2] == ScanPass(index: 3, flipped: false, startedT: 95, shotsAtStart: 75, completedT: nil, shotsAtEnd: 100))
        #expect(report.capture.outcome == .completed)
        #expect(report.capture.finishedT == 120)
        #expect(report.events.filter { $0.kind == "pass" }.map(\.value) == [
            "pass 1 complete, 40 shots", "pass 2 started, flipped", "pass 2 complete, 75 shots", "pass 3 started",
        ])
    }

    @Test func aFailedCaptureKeepsItsErrorVerbatim() {
        var report = LabFixture.report()
        report.startCapture(t: 1)
        report.endCapture(.failed, error: LabFixture.error(), t: 7.257)
        report.endCapture(.completed, t: 9)  // already over
        #expect(report.capture.outcome == .failed)
        #expect(report.capture.error?.description == "sensorFailed")
        #expect(report.capture.error?.code == 4004)
        #expect(report.capture.error?.t == 7.26)
        #expect(report.errors == [report.capture.error!])
    }

    // MARK: Reconstruction

    private func attempt(_ report: inout LabReport, t: Double = 100) -> Int {
        report.beginAttempt(
            level: "reduced", rawValue: "1",
            configuration: ReconstructionConfiguration(checkpoint: true, objectMasking: true), t: t)
    }

    @Test func attemptsAreNumberedAndOpenRunning() {
        var report = LabFixture.report()
        report.capture.imagesOnDisk = 88
        let first = attempt(&report)
        let second = attempt(&report, t: 200)
        #expect(first == 1)
        #expect(second == 2)
        #expect(report.reconstructions.map(\.outcome) == [.running, .running])
        #expect(report.reconstructions[0].imagesOnDisk == 88)
        #expect(report.runningAttempt?.id == 2)
    }

    @Test func progressIsThrottled() {
        var report = LabFixture.report()
        let id = attempt(&report)
        for step in 0...100 {
            report.apply(.progress(fraction: Double(step) / 100), attempt: id, t: 100 + Double(step) * 0.1)
        }
        let marks = report.reconstructions[0].progress
        #expect(marks.count == 21)  // 0, 5 %, … 100 %
        #expect(marks.last?.fraction == 1)
        #expect(report.reconstructions[0].fraction == 1)
        report.apply(.progress(fraction: 1), attempt: id, t: 125)  // 10 s later: kept
        #expect(report.reconstructions[0].progress.count == 22)
    }

    @Test func stagesAndTheFirstEstimateAreMarked() {
        var report = LabFixture.report()
        let id = attempt(&report)
        report.apply(.progressInfo(stage: "preProcessing", etaSeconds: nil), attempt: id, t: 101)
        report.apply(.progressInfo(stage: "preProcessing", etaSeconds: 300.4), attempt: id, t: 102)
        report.apply(.progressInfo(stage: "preProcessing", etaSeconds: 290), attempt: id, t: 103)
        report.apply(.progressInfo(stage: "meshGeneration", etaSeconds: 120), attempt: id, t: 150)
        let attempt = report.reconstructions[0]
        #expect(attempt.stages.map(\.stage) == ["preProcessing", "meshGeneration"])
        #expect(attempt.progress.map(\.etaSeconds) == [nil, 300, 120])
        #expect(attempt.etaSeconds == 120)
    }

    @Test func warningsAreCounted() {
        var report = LabFixture.report()
        let id = attempt(&report)
        for sample in 0..<12 {
            report.apply(.invalidSample(id: sample, reason: "reason \(sample % 11)"), attempt: id, t: 101)
        }
        report.apply(.invalidSample(id: 99, reason: "reason 0"), attempt: id, t: 101)
        report.apply(.skippedSample(id: 3), attempt: id, t: 102)
        report.apply(.automaticDownsampling, attempt: id, t: 103)
        report.apply(.stitchingIncomplete, attempt: id, t: 104)
        let warnings = report.reconstructions[0].warnings
        #expect(warnings.invalidSamples == 13)
        #expect(warnings.invalidReasons.count == 10)
        #expect(warnings.skippedSamples == 1)
        #expect(warnings.automaticDownsampling)
        #expect(warnings.stitchingIncomplete)
    }

    @Test func aModelCompletesTheAttemptAndLaterNewsIsIgnored() {
        var report = LabFixture.report()
        let id = attempt(&report)
        report.apply(.modelReady(file: "Models/reduced-1.usdz"), attempt: id, t: 300)
        report.apply(.processingComplete, attempt: id, t: 301)
        report.apply(.cancelled, attempt: id, t: 302)
        report.apply(.progress(fraction: 0.2), attempt: id, t: 303)
        let attempt = report.reconstructions[0]
        #expect(attempt.outcome == .completed)
        #expect(attempt.finishedT == 300)
        #expect(attempt.fraction == 1)
        #expect(attempt.output?.file == "Models/reduced-1.usdz")
        #expect(report.errors.isEmpty)
    }

    @Test func eachFailureIsRecorded() {
        let cases: [(ReconstructionEvent, LabOutcome)] = [
            (.requestFailed(LabFixture.error("invalidRequest")), .failed),
            (.rejected(LabFixture.error("unsupported detail")), .rejected),
            (.streamFailed(LabFixture.error("stream")), .failed),
            (.cancelled, .cancelled),
            (.processingComplete, .failed),
        ]
        for (event, outcome) in cases {
            var report = LabFixture.report()
            let id = attempt(&report)
            report.apply(event, attempt: id, t: 110)
            #expect(report.reconstructions[0].outcome == outcome, "\(event)")
            #expect(report.reconstructions[0].finishedT == 110)
            let expectsError = outcome != .cancelled
            #expect((report.reconstructions[0].error != nil) == expectsError, "\(event)")
            #expect(report.errors.count == (expectsError ? 1 : 0), "\(event)")
            #expect(report.errors.first?.t ?? 110 == 110)
        }
    }

    @Test func anUnknownAttemptIsIgnored() {
        var report = LabFixture.report()
        report.apply(.inputComplete, attempt: 7, t: 1)
        #expect(report.reconstructions.isEmpty)
        #expect(report.events.isEmpty)
    }
}
