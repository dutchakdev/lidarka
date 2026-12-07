import Foundation
import ScanCore
import SwiftUI
import Testing
import UIKit
@testable import Lidarka

/// The lab's store, its runs and its screen, on whatever runs the tests (the Simulator in CI).
@MainActor
@Suite("Object Capture lab", .timeLimit(.minutes(1)))
struct ObjectCaptureLabTests {
    let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "lab-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    static let probe = DeviceProbe(
        model: "iPhone19,7", systemVersion: "27.3",
        capabilities: DeviceCapabilities(
            hasLiDAR: true, supportsObjectCapture: true, supportsRoomPlan: true, supportsNativeSplatRendering: true))

    static let reduced = LabReconstructionLevel(name: "reduced", rawValue: "1")

    /// A device that pretends to reconstruct: the Simulator's engine refuses every attempt.
    static let pretend = LabSupport(
        objectCapture: true, photogrammetry: true, reason: nil, levels: [reduced],
        reconstructionMaximumImages: 300, reconstructionMaximumImageDimension: 4032)

    #if targetEnvironment(simulator)
    @Test func theSimulatorIsUnsupported() {
        let support = LabSupport.current()
        #expect(support == .simulator)
        #expect(!support.canCapture)
        #expect(!support.canReconstruct)
        #expect(support.reason?.contains("Simulator") == true)
    }

    @Test func aReconstructionInTheSimulatorIsRefusedAndRecorded() async throws {
        let store = LabStore(root: root)
        let run = try store.newRun(mode: .object, support: Self.pretend, probe: Self.probe)
        run.reconstruct([Self.reduced], useCheckpoint: true)
        #expect(run.isReconstructing)
        for _ in 0..<200 where run.isReconstructing {
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(!run.isReconstructing)
        let attempt = try #require(run.report.reconstructions.first)
        #expect(attempt.outcome == .rejected)
        #expect(attempt.configuration == ReconstructionConfiguration(checkpoint: false, objectMasking: true))
        #expect(attempt.error?.description.contains("Simulator") == true)
        let saved = try LabReport.decode(from: Data(contentsOf: run.reportURL))
        #expect(saved.reconstructions.first?.outcome == .rejected)
        #expect(saved.errors.count == 1)
        #expect(!IdleTimerGuard.shared.holds(.labReconstruction))
    }
    #endif

    @Test func theLabScreenShowsTheUnsupportedStateWithoutCrashing() {
        let store = LabStore(root: root)
        let host = UIHostingController(rootView: NavigationStack {
            ObjectCaptureLabScreen(store: store, support: .simulator, probe: Self.probe)
        })
        host.view.frame = CGRect(x: 0, y: 0, width: 440, height: 956)
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        #expect(host.view.bounds.width == 440)
        // The menu's own entry point builds as well.
        _ = ObjectCaptureLabScreen()
    }

    @Test func aRunScreenRendersARecordedRun() throws {
        let store = LabStore(root: root)
        let run = try store.newRun(mode: .area, support: .simulator, probe: Self.probe)
        run.report = LabFixture.finishedRun()
        let host = UIHostingController(rootView: NavigationStack {
            LabRunScreen(run: run, store: store, support: .simulator)
        })
        host.view.frame = CGRect(x: 0, y: 0, width: 440, height: 956)
        host.view.layoutIfNeeded()
        #expect(host.view.bounds.height == 956)
    }

    @Test func aNewRunIsAFolderWithAReport() throws {
        let store = LabStore(root: root)
        let date = Date(timeIntervalSince1970: 1_796_486_400)
        let first = try store.newRun(mode: .object, support: Self.pretend, probe: Self.probe, now: date)
        let second = try store.newRun(mode: .object, support: Self.pretend, probe: Self.probe, now: date)
        #expect(first.id != second.id)
        #expect(second.id == "\(first.id)-2")
        #expect(store.runs.map(\.id) == [second.id, first.id])

        let report = try LabReport.decode(from: Data(contentsOf: first.reportURL))
        #expect(report.runID == first.id)
        #expect(report.mode == .object)
        #expect(report.device.model == "iPhone19,7")
        #expect(report.device.tier == "full")
        #expect(report.device.detailLevels == ["reduced"])
        #expect(report.device.reconstructionMaximumImages == 300)
        #expect(report.capture.outcome == .pending)
        #expect(FileManager.default.fileExists(atPath: first.directory.appending(path: "Models").path(percentEncoded: false)))
        // ObjectCaptureSession needs Images/ and Checkpoint/ empty or absent.
        #expect(!FileManager.default.fileExists(atPath: first.imagesDirectory.path(percentEncoded: false)))
        #expect(!FileManager.default.fileExists(atPath: first.checkpointDirectory.path(percentEncoded: false)))
    }

    @Test func aRunLeftRunningByAnotherProcessIsInterruptedOnLoad() throws {
        var report = LabFixture.report()
        report.startCapture(t: 1)
        report.recordCaptureState("capturing", t: 4)
        report.resourceSamples = [LabFixture.sample(9)]
        let directory = root.appending(path: report.runID, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try report.encoded().write(to: directory.appending(path: LabReport.fileName))
        let broken = root.appending(path: "broken", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: broken, withIntermediateDirectories: true)
        try Data("{".utf8).write(to: broken.appending(path: LabReport.fileName))

        let store = LabStore(root: root)
        store.reload()
        let run = try #require(store.runs.first)
        #expect(store.runs.count == 1)
        #expect(store.loadErrors.count == 1)
        #expect(run.report.capture.outcome == .interrupted)
        #expect(run.report.capture.finishedT == 9)
        let saved = try LabReport.decode(from: Data(contentsOf: run.reportURL))
        #expect(saved.capture.outcome == .interrupted)
    }

    @Test func deletingARunRemovesItsFolder() throws {
        let store = LabStore(root: root)
        let run = try store.newRun(mode: .area, support: Self.pretend, probe: Self.probe)
        store.delete(run)
        #expect(store.runs.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: run.directory.path(percentEncoded: false)))
    }

    @Test func modelFileNamesAreSafe() {
        #expect(LabRun.safeName("reduced") == "reduced")
        #expect(LabRun.safeName("Detail(rawValue: 3)") == "Detail_rawValue__3_")
        #expect(LabRun.safeName("") == "level")
    }

    @Test func theProcessFootprintIsReadable() throws {
        let footprint = try #require(LabSystem.physFootprintBytes())
        #expect(footprint > 1_000_000)
        // The send right task_self_trap() adds is released: reading many times stays fine.
        for _ in 0..<1_000 { _ = LabSystem.physFootprintBytes() }
        #expect(LabSystem.physFootprintBytes() != nil)
        #expect(["nominal", "fair", "serious", "critical"].contains(LabSystem.thermalStateName()))
    }

    @Test func aSampleReadsTheProcess() {
        let sample = LabSystem.sample(t: 1.234, phase: "capture")
        #expect(sample.t == 1.23)
        #expect(sample.phase == "capture")
        #expect((sample.footprintMB ?? 0) > 1)
    }
}
