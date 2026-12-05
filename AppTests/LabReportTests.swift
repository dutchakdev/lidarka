import Foundation
import Testing
@testable import Lidarka

/// A report with a capture, two attempts and a few samples, for the report tests.
enum LabFixture {
    static let created = Date(timeIntervalSince1970: 1_796_486_400)  // 2026-12-05T16:00:00Z

    static func report(mode: LabCaptureMode = .object) -> LabReport {
        LabReport(
            runID: "20261205-180000-\(mode.rawValue)", createdAt: created,
            app: AppInfo(version: "0.1.0", build: "1"),
            device: DeviceInfo(
                model: "iPhone19,7", systemVersion: "27.3", tier: "full", objectCaptureSupported: true,
                photogrammetrySupported: true, detailLevels: ["reduced", "raw"]),
            mode: mode,
            capture: CaptureRecord(configuration: CaptureConfiguration(
                checkpoint: true, overCapture: false, hideObjectReticle: mode == .area)))
    }

    static func sample(_ t: Double, mb: Double? = nil, available: Double? = nil, thermal: String = "nominal",
                       battery: Double? = nil, phase: String = "capture") -> ResourceSample {
        ResourceSample(t: t, footprintMB: mb, availableMB: available, thermal: thermal, batteryPercent: battery, phase: phase)
    }

    static func error(_ description: String = "sensorFailed", code: Int = 4004) -> LabError {
        LabError(t: 0, context: "capture", description: description, localizedDescription: "The operation couldn’t be completed.",
                 domain: "com.apple.RealityKit.ObjectCaptureSession.Error", code: code)
    }

    /// A capture from t = 2 to 62 (ready → detecting → capturing → finishing → completed) and a
    /// completed `.reduced` attempt from 70 to 190.
    static func finishedRun() -> LabReport {
        var report = report()
        report.startCapture(t: 2)
        report.recordCaptureState("initializing", t: 2)
        report.recordCaptureState("ready", t: 4)
        report.recordCaptureState("detecting", t: 10)
        report.recordCaptureState("capturing", t: 20)
        report.recordShots(120)
        report.recordCaptureState("finishing", t: 58)
        report.recordCaptureState("completed", t: 62)
        report.endCapture(.completed, t: 62)
        report.capture.imagesOnDisk = 120
        let id = report.beginAttempt(
            level: "reduced", rawValue: "1", configuration: ReconstructionConfiguration(checkpoint: true, objectMasking: true),
            t: 70)
        report.apply(.inputComplete, attempt: id, t: 80)
        report.apply(.progressInfo(stage: "imageAlignment", etaSeconds: 150), attempt: id, t: 81)
        report.apply(.progress(fraction: 0.5), attempt: id, t: 120)
        report.apply(.progressInfo(stage: "textureMapping", etaSeconds: 40), attempt: id, t: 150)
        report.apply(.modelReady(file: "Models/reduced-1.usdz"), attempt: id, t: 190)
        report.resourceSamples = [
            sample(3, mb: 300, available: 2_000, battery: 80),
            sample(30, mb: 900, available: 1_400, thermal: "fair", battery: 80),
            sample(61, mb: 500, available: 1_800, thermal: "fair", battery: 79),
            sample(100, mb: 1_500, available: 900, thermal: "serious", battery: 77, phase: "reconstruction#1"),
            sample(185, mb: 1_100, available: 1_200, thermal: "fair", battery: 75, phase: "reconstruction#1"),
        ]
        return report
    }
}

@Suite("Lab report")
struct LabReportTests {
    @Test func encodesAndDecodesTheSameReport() throws {
        let report = LabFixture.finishedRun().finalized(at: 200)
        let decoded = try LabReport.decode(from: report.encoded())
        #expect(decoded == report)
        #expect(decoded.schema == "lidarka.lab.s1")
        #expect(decoded.schemaVersion == 1)
    }

    @Test func refusesAnotherSchemaAndANewerVersion() throws {
        var report = LabFixture.report()
        report.schema = "something.else"
        #expect(throws: LabReportError.notALabReport("something.else")) { try LabReport.decode(from: report.encoded()) }
        report.schema = LabReport.schemaName
        report.schemaVersion = 2
        #expect(throws: LabReportError.unsupportedSchemaVersion(2)) { try LabReport.decode(from: report.encoded()) }
    }

    @Test func finalizedDerivesDurations() throws {
        let report = LabFixture.finishedRun().finalized(at: 200)
        #expect(report.capture.durationSeconds == 60)
        #expect(report.capture.stateSeconds == [
            "initializing": 2, "ready": 6, "detecting": 10, "capturing": 38, "finishing": 4, "completed": 0,
        ])
        let attempt = try #require(report.reconstructions.first)
        #expect(attempt.outcome == .completed)
        #expect(attempt.durationSeconds == 120)
        #expect(attempt.ingestSeconds == 10)
        #expect(attempt.firstEstimateSeconds == 150)
        #expect(attempt.firstEstimateAtSeconds == 11)
        #expect(attempt.stageSeconds == ["imageAlignment": 69, "textureMapping": 40])
        #expect(attempt.resources?.peakFootprintMB == 1_500)
        #expect(report.capture.resources?.peakFootprintMB == 900)
        #expect(report.resources?.samples == 5)
    }

    @Test func finalizedChecksTheScaleOfEveryModel() throws {
        var report = LabFixture.finishedRun()
        report.reconstructions[0].output?.extentsMM = [101.2, 95, 60]
        #expect(report.finalized(at: 200).reconstructions[0].scale == nil)
        report.rulerMM = 100
        let scale = try #require(report.finalized(at: 200).reconstructions[0].scale)
        #expect(scale.modelMM == 101.2)
        #expect(scale.errorMM == 1.2)
        #expect(scale.errorPercent == 1.2)
        #expect(!scale.withinOnePercent)
        #expect(scale.withinTwoMM)
    }

    @Test func aRunningRunIsMarkedInterruptedOnce() {
        var report = LabFixture.report()
        report.startCapture(t: 1)
        report.recordCaptureState("capturing", t: 5)
        report.resourceSamples = [LabFixture.sample(42)]
        let interrupted = report.markingInterrupted()
        #expect(interrupted.capture.outcome == .interrupted)
        #expect(interrupted.capture.finishedT == 42)
        #expect(interrupted.events.last?.value == "interrupted: the process ended")
        #expect(interrupted.markingInterrupted() == interrupted)
    }

    @Test func anInterruptedAttemptKeepsHowFarItGot() {
        var report = LabFixture.finishedRun()
        let id = report.beginAttempt(
            level: "raw", rawValue: "4", configuration: ReconstructionConfiguration(checkpoint: true, objectMasking: true),
            t: 200)
        report.apply(.progress(fraction: 0.3), attempt: id, t: 260)
        let interrupted = report.markingInterrupted()
        let attempt = interrupted.reconstructions[1]
        #expect(attempt.outcome == .interrupted)
        #expect(attempt.finishedT == 260)
        #expect(attempt.fraction == 0.3)
        #expect(interrupted.reconstructions[0].outcome == .completed)
    }

    @Test func aFinishedRunIsNotInterrupted() {
        let report = LabFixture.finishedRun()
        #expect(report.markingInterrupted() == report)
    }

    @Test func theClipboardReportIsOneLineWithoutTheTimeline() throws {
        var report = LabFixture.finishedRun()
        report.record(LabFixture.error(), t: 30)
        let text = try report.clipboardText(at: 200)
        #expect(!text.contains("\n"))
        let compact = try LabReport.decode(from: Data(text.utf8))
        #expect(compact.events.isEmpty)
        #expect(compact.resourceSamples.isEmpty)
        #expect(compact.reconstructions[0].progress.isEmpty)
        #expect(compact.reconstructions[0].stages.count == 2)
        #expect(compact.errors.count == 1)
        #expect(compact.resources?.peakFootprintMB == 1_500)
        #expect(text.utf8.count < (try report.finalized(at: 200).encoded()).count)
    }

    @Test func errorsAreKeptVerbatim() {
        struct Failure: Error, CustomStringConvertible { var description: String { "sensorFailed" } }
        let error = LabError(Failure(), t: 3, context: "capture")
        #expect(error.description == "sensorFailed")
        #expect(!error.domain.isEmpty)
        let ns = LabError(NSError(domain: "com.apple.arkit.error", code: 102), t: 3, context: "capture")
        #expect(ns.domain == "com.apple.arkit.error")
        #expect(ns.code == 102)
    }

    @Test func runIDsSortByTimeAndNeverCollide() {
        let utc = TimeZone(identifier: "UTC")!
        let id = LabRunID.make(date: LabFixture.created, mode: .object, timeZone: utc)
        #expect(id == "20261205-160000-object")
        #expect(LabRunID.make(date: LabFixture.created, mode: .area, timeZone: utc, taken: [id]) == "20261205-160000-area")
        #expect(LabRunID.make(date: LabFixture.created, mode: .object, timeZone: utc, taken: [id]) == "\(id)-2")
        #expect(LabRunID.make(date: LabFixture.created, mode: .object, timeZone: utc, taken: [id, "\(id)-2"]) == "\(id)-3")
    }
}
