import Foundation
import Observation
import ScanCore
import UIKit

/// What this device offers the lab. On the Simulator nothing: no camera, no LiDAR.
struct LabSupport: Equatable, Sendable {
    var objectCapture: Bool
    var photogrammetry: Bool
    /// Why the lab cannot capture here, for the unsupported state.
    var reason: String?
    var levels: [LabReconstructionLevel]
    var reconstructionMaximumImages: Int?
    var reconstructionMaximumImageDimension: Int?

    var canCapture: Bool { objectCapture }
    var canReconstruct: Bool { photogrammetry && !levels.isEmpty }

    static let simulator = LabSupport(
        objectCapture: false, photogrammetry: false,
        reason: "The Simulator has no camera or LiDAR: Object Capture runs on devices only.",
        levels: [])

    @MainActor
    static func current() -> LabSupport {
        #if targetEnvironment(simulator)
        return .simulator
        #else
        return LabReconstruction.support()
        #endif
    }
}

/// A `PhotogrammetrySession.Request.Detail` as the runtime names it, without RealityKit types.
struct LabReconstructionLevel: Hashable, Sendable, Identifiable {
    var name: String
    var rawValue: String
    var id: String { rawValue }
}

struct LabReconstructionJob: Sendable {
    var level: LabReconstructionLevel
    var images: URL
    var checkpoint: URL?
    var objectMasking: Bool
    var output: URL
    /// `output` relative to the run directory, e.g. `Models/reduced-1.usdz`.
    var relativeOutput: String
}

/// The lab's runs, `Documents/Lab/<run-id>/`, newest first.
@MainActor @Observable
final class LabStore {
    let root: URL
    private(set) var runs: [LabRun] = []
    private(set) var loadErrors: [String] = []

    static var defaultRoot: URL {
        URL.documentsDirectory.appending(path: "Lab", directoryHint: .isDirectory)
    }

    init(root: URL = LabStore.defaultRoot) {
        self.root = root
    }

    /// Reads every run's report. A run that was capturing or reconstructing in a process that is
    /// gone is marked interrupted (and saved) — unless it is active in this one.
    func reload() {
        let fileManager = FileManager.default
        let directories = (try? fileManager.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        var loaded: [LabRun] = []
        var errors: [String] = []
        for directory in directories {
            let id = directory.lastPathComponent
            if let existing = runs.first(where: { $0.id == id }) {
                loaded.append(existing)
                continue
            }
            let file = directory.appending(path: LabReport.fileName)
            guard let data = try? Data(contentsOf: file) else { continue }
            do {
                let report = try LabReport.decode(from: data)
                let run = LabRun(directory: directory, report: report)
                let interrupted = report.markingInterrupted()
                if interrupted != report {
                    run.report = interrupted
                    run.save()
                }
                loaded.append(run)
            } catch {
                errors.append("\(id): \(error)")
            }
        }
        runs = loaded.sorted { $0.report.createdAt > $1.report.createdAt }
        loadErrors = errors
    }

    /// A new run with its directory and first report on disk.
    func newRun(mode: LabCaptureMode, support: LabSupport, probe: DeviceProbe, now: Date = Date()) throws -> LabRun {
        let taken = Set(runs.map(\.id))
        let id = LabRunID.make(date: now, mode: mode, taken: taken)
        let directory = root.appending(path: id, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(
            at: directory.appending(path: LabRun.modelsFolder, directoryHint: .isDirectory),
            withIntermediateDirectories: true)
        let report = LabReport(
            runID: id, createdAt: now,
            app: AppInfo(version: Bundle.main.marketingVersion, build: Bundle.main.buildNumber),
            device: DeviceInfo(
                model: probe.model, systemVersion: probe.systemVersion, tier: probe.capabilities.tier.rawValue,
                objectCaptureSupported: support.objectCapture, photogrammetrySupported: support.photogrammetry,
                reconstructionMaximumImages: support.reconstructionMaximumImages,
                reconstructionMaximumImageDimension: support.reconstructionMaximumImageDimension,
                detailLevels: support.levels.map(\.name)),
            mode: mode,
            capture: CaptureRecord(configuration: CaptureConfiguration(
                checkpoint: true, overCapture: false, hideObjectReticle: mode == .area)))
        let run = LabRun(directory: directory, report: report)
        run.save()
        runs.insert(run, at: 0)
        return run
    }

    func delete(_ run: LabRun) {
        run.cancelReconstruction()
        run.stopMonitoring()
        try? FileManager.default.removeItem(at: run.directory)
        runs.removeAll { $0 === run }
    }
}

/// One run: its report, kept on disk as it changes, and the work in flight on it.
@MainActor @Observable
final class LabRun: Identifiable, Hashable {
    static let imagesFolder = "Images"
    static let checkpointFolder = "Checkpoint"
    static let modelsFolder = "Models"

    nonisolated let id: String
    let directory: URL
    var report: LabReport
    /// The last save's failure, shown on the run screen.
    private(set) var saveError: String?
    private(set) var isReconstructing = false

    @ObservationIgnored private var lastSave = Date.distantPast
    @ObservationIgnored private var monitor: Task<Void, Never>?
    @ObservationIgnored private var memoryWarnings: (any NSObjectProtocol)?
    @ObservationIgnored private var reconstruction: Task<Void, Never>?
    @ObservationIgnored private var phase = "idle"

    init(directory: URL, report: LabReport) {
        self.id = directory.lastPathComponent
        self.directory = directory
        self.report = report
    }

    nonisolated static func == (lhs: LabRun, rhs: LabRun) -> Bool { lhs === rhs }
    nonisolated func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }

    var imagesDirectory: URL { directory.appending(path: Self.imagesFolder, directoryHint: .isDirectory) }
    var checkpointDirectory: URL { directory.appending(path: Self.checkpointFolder, directoryHint: .isDirectory) }
    var reportURL: URL { directory.appending(path: LabReport.fileName) }

    /// Seconds since the run was created: the report's `t`.
    var now: Double { Date().timeIntervalSince(report.createdAt) }

    func log(_ kind: String, _ value: String) {
        report.log(kind, value, t: now)
        save(throttled: true)
    }

    /// Writes `report.json` (finalized, pretty). Throttled saves wait 5 s after the last one.
    func save(throttled: Bool = false) {
        let date = Date()
        if throttled, date.timeIntervalSince(lastSave) < 5 { return }
        lastSave = date
        do {
            let data = try report.finalized(at: now).encoded()
            try data.write(to: reportURL, options: .atomic)
            saveError = nil
        } catch {
            saveError = String(describing: error)
        }
    }

    func clipboardReport() -> String {
        (try? report.clipboardText(at: now)) ?? "{\"error\":\"the report could not be encoded\"}"
    }

    /// The models on disk, for Share and Quick Look.
    func modelURL(_ attempt: ReconstructionAttempt) -> URL? {
        guard let file = attempt.output?.file else { return nil }
        let url = directory.appending(path: file)
        return FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) ? url : nil
    }

    var shareItems: [URL] {
        [reportURL] + report.reconstructions.compactMap(modelURL)
    }

    // MARK: Capture

    func captureWillStart(maximumImages: Int) {
        report.device.captureMaximumImages = maximumImages
        report.startCapture(t: now)
        startMonitoring(phase: "capture")
        save()
    }

    func captureState(_ state: String) {
        report.recordCaptureState(state, t: now)
        save()
    }

    func captureFeedback(_ feedback: [String]) {
        log("feedback", feedback.isEmpty ? "none" : feedback.joined(separator: ","))
    }

    func captureTracking(_ tracking: String) {
        log("tracking", tracking)
    }

    func captureShots(_ shots: Int) {
        report.recordShots(shots)
        save(throttled: true)
    }

    func capturePassCompleted() {
        report.completePass(t: now)
        save()
    }

    func captureBeginPass(flipped: Bool) {
        report.beginPass(flipped: flipped, t: now)
        save()
    }

    func captureDidEnd(_ outcome: LabOutcome, error: LabError? = nil) {
        report.endCapture(outcome, error: error, t: now)
        refreshDiskUsage()
        stopMonitoring()
        save()
    }

    func refreshDiskUsage() {
        let images = LabSystem.imageCount(imagesDirectory)
        report.capture.imagesOnDisk = images.files
        report.capture.imagesBytes = images.bytes
        report.capture.checkpointBytes = LabSystem.directorySize(checkpointDirectory).bytes
    }

    // MARK: Reconstruction

    /// Runs the levels one after another (each its own attempt) until done or cancelled.
    func reconstruct(_ levels: [LabReconstructionLevel], useCheckpoint: Bool) {
        guard !isReconstructing, !levels.isEmpty else { return }
        isReconstructing = true
        refreshDiskUsage()
        IdleTimerGuard.shared.hold(.labReconstruction)
        reconstruction = Task { [weak self] in
            for level in levels {
                guard let self, !Task.isCancelled else { break }
                await self.attempt(level, useCheckpoint: useCheckpoint)
            }
            self?.reconstructionDidEnd()
        }
    }

    func cancelReconstruction() {
        reconstruction?.cancel()
    }

    private func reconstructionDidEnd() {
        reconstruction = nil
        isReconstructing = false
        IdleTimerGuard.shared.release(.labReconstruction)
        stopMonitoring()
        save()
    }

    private func attempt(_ level: LabReconstructionLevel, useCheckpoint: Bool) async {
        let checkpoint = useCheckpoint && FileManager.default.fileExists(
            atPath: checkpointDirectory.path(percentEncoded: false))
        let configuration = ReconstructionConfiguration(checkpoint: checkpoint, objectMasking: report.mode == .object)
        let id = report.beginAttempt(level: level.name, rawValue: level.rawValue, configuration: configuration, t: now)
        startMonitoring(phase: "reconstruction#\(id)")
        save()

        let file = "\(Self.modelsFolder)/\(Self.safeName(level.name))-\(id).usdz"
        let job = LabReconstructionJob(
            level: level, images: imagesDirectory, checkpoint: checkpoint ? checkpointDirectory : nil,
            objectMasking: configuration.objectMasking, output: directory.appending(path: file),
            relativeOutput: file)
        let sink: @MainActor @Sendable (ReconstructionEvent) -> Void = { [weak self] event in
            guard let self else { return }
            self.report.apply(event, attempt: id, t: self.now)
            switch event {
            case .progress, .progressInfo, .invalidSample, .skippedSample: self.save(throttled: true)
            default: self.save()
            }
        }
        let worker = Task.detached { await LabReconstruction.run(job, sink: sink) }
        await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }

        if let index = report.reconstructions.firstIndex(where: { $0.id == id }) {
            if report.reconstructions[index].outcome == .running {
                // The worker ended without a verdict (cancelled before the session answered).
                report.apply(.cancelled, attempt: id, t: now)
            }
            if report.reconstructions[index].outcome == .completed, let url = modelURL(report.reconstructions[index]) {
                let metrics = await LabReconstruction.metrics(of: url, file: file)
                report.reconstructions[index].output = metrics
            }
        }
        save()
    }

    static func safeName(_ name: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let cleaned = String(name.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
        return cleaned.isEmpty ? "level" : cleaned
    }

    // MARK: Resources

    /// Samples the process about once a second under `phase` until stopped, logs thermal
    /// changes and memory warnings, and saves every few seconds.
    func startMonitoring(phase: String) {
        self.phase = phase
        guard monitor == nil else { return }
        if memoryWarnings == nil {
            memoryWarnings = NotificationCenter.default.addObserver(
                forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.log("memory", "memory warning") }
            }
        }
        monitor = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let sample = LabSystem.sample(t: self.now, phase: self.phase)
                if let previous = self.report.resourceSamples.last, previous.thermal != sample.thermal {
                    self.report.log("thermal", sample.thermal, t: sample.t)
                }
                self.report.resourceSamples.append(sample)
                self.save(throttled: true)
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    func stopMonitoring() {
        monitor?.cancel()
        monitor = nil
        phase = "idle"
        if let memoryWarnings {
            NotificationCenter.default.removeObserver(memoryWarnings)
            self.memoryWarnings = nil
        }
    }
}
