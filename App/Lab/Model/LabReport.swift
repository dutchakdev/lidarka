import Foundation

/// The S1 lab's record of one run, `Documents/Lab/<run-id>/report.json`
/// (docs/spikes/s1-object-capture.md). Pure data: RealityKit stays out, so the report, its
/// summaries and its compact form are tested on the Simulator.
///
/// Times are offsets in seconds from `createdAt` (`t`, two decimals), so a duration read back
/// from the file is the one measured. Derived fields (durations, summaries, scale errors) are
/// filled by `finalized(at:)` before every save and copy.
struct LabReport: Codable, Equatable, Sendable {
    static let schemaName = "lidarka.lab.s1"
    static let currentSchemaVersion = 1
    static let fileName = "report.json"

    var schema = Self.schemaName
    var schemaVersion = Self.currentSchemaVersion
    var runID: String
    var createdAt: Date
    /// The owner's name for the object, e.g. "cup 10 cm".
    var label: String = ""
    var notes: String = ""
    var app: AppInfo
    var device: DeviceInfo
    var mode: LabCaptureMode
    var capture: CaptureRecord
    var reconstructions: [ReconstructionAttempt] = []
    /// The largest dimension of the object, measured with a ruler, in millimetres.
    var rulerMM: Double?
    var events: [LabEvent] = []
    var errors: [LabError] = []
    var resourceSamples: [ResourceSample] = []
    /// Derived: every sample of the run.
    var resources: ResourceSummary?

    init(runID: String, createdAt: Date, app: AppInfo, device: DeviceInfo, mode: LabCaptureMode,
         capture: CaptureRecord) {
        self.runID = runID
        self.createdAt = createdAt
        self.app = app
        self.device = device
        self.mode = mode
        self.capture = capture
    }
}

enum LabCaptureMode: String, Codable, Sendable, CaseIterable {
    /// Object-centric: detect the object, a bounding box, passes with flips.
    case object
    /// Freeform ("area"): no bounding box, `startCapturing()` straight from `.ready`.
    case area
}

/// Where a capture or a reconstruction attempt ended.
enum LabOutcome: String, Codable, Sendable {
    case pending
    case running
    case completed
    /// Failed while running (a `.failed` state, a `requestError`, a thrown output stream).
    case failed
    /// Refused before running: the session or `process(requests:)` threw.
    case rejected
    case cancelled
    /// Still running when the process ended (a crash, a jetsam kill, a swipe from the switcher).
    case interrupted

    var isFinished: Bool { self != .pending && self != .running }
}

struct AppInfo: Codable, Equatable, Sendable {
    var version: String
    var build: String
}

struct DeviceInfo: Codable, Equatable, Sendable {
    /// The hardware model identifier, e.g. `iPhone19,7`.
    var model: String
    var systemVersion: String
    var tier: String
    var objectCaptureSupported: Bool
    var photogrammetrySupported: Bool
    /// `ObjectCaptureSession.maximumNumberOfInputImages`, read from the live capture session.
    var captureMaximumImages: Int?
    /// `PhotogrammetrySession.limits`.
    var reconstructionMaximumImages: Int?
    var reconstructionMaximumImageDimension: Int?
    /// Every `PhotogrammetrySession.Request.Detail` the runtime builds from a raw value.
    var detailLevels: [String] = []
}

struct CaptureConfiguration: Codable, Equatable, Sendable {
    /// `ObjectCaptureSession.Configuration.checkpointDirectory` set to `Checkpoint/`.
    var checkpoint: Bool
    var overCapture: Bool
    var hideObjectReticle: Bool
}

struct CaptureRecord: Codable, Equatable, Sendable {
    var configuration: CaptureConfiguration
    var outcome: LabOutcome = .pending
    var startedT: Double?
    var finishedT: Double?
    /// `numberOfShotsTaken`, automatic and manual.
    var shotsTaken = 0
    var passes: [ScanPass] = []
    var imagesOnDisk = 0
    var imagesBytes: Int64 = 0
    var checkpointBytes: Int64 = 0
    var error: LabError?
    /// Derived: `finishedT - startedT`.
    var durationSeconds: Double?
    /// Derived: seconds in each `ObjectCaptureSession.CaptureState`.
    var stateSeconds: [String: Double] = [:]
    /// Derived: the capture window of the resource samples.
    var resources: ResourceSummary?

    init(configuration: CaptureConfiguration) {
        self.configuration = configuration
    }
}

struct ScanPass: Codable, Equatable, Sendable {
    /// 1-based.
    var index: Int
    /// Started with `beginNewScanPassAfterFlip()`.
    var flipped: Bool
    var startedT: Double
    var shotsAtStart: Int
    /// When `userCompletedScanPass` turned true.
    var completedT: Double?
    var shotsAtEnd: Int?
}

struct ReconstructionConfiguration: Codable, Equatable, Sendable {
    /// `PhotogrammetrySession.Configuration.checkpointDirectory` set to the capture's `Checkpoint/`.
    var checkpoint: Bool
    var objectMasking: Bool
}

struct ReconstructionAttempt: Codable, Equatable, Sendable, Identifiable {
    /// 1-based, in the order of the attempts.
    var id: Int
    /// The detail level's name as the runtime prints it, e.g. `reduced`.
    var level: String
    /// Its raw value, as the runtime prints it.
    var levelRawValue: String
    var configuration: ReconstructionConfiguration
    var imagesOnDisk: Int
    var outcome: LabOutcome = .running
    var requestedT: Double
    var inputCompleteT: Double?
    var finishedT: Double?
    /// The latest progress (0…1) and ETA the session reported: where an interrupted attempt got to.
    var fraction: Double = 0
    var etaSeconds: Double?
    var stages: [StageMark] = []
    /// Throttled: on every new stage, ETA and 5 % of progress.
    var progress: [ProgressMark] = []
    var warnings = ReconstructionWarnings()
    var error: LabError?
    var output: ModelMetrics?
    /// Derived: `finishedT - requestedT`.
    var durationSeconds: Double?
    /// Derived: `inputCompleteT - requestedT`, the ingestion of the images.
    var ingestSeconds: Double?
    /// Derived: the first ETA the session gave, and when (seconds after the request).
    var firstEstimateSeconds: Double?
    var firstEstimateAtSeconds: Double?
    /// Derived: seconds in each processing stage.
    var stageSeconds: [String: Double] = [:]
    /// Derived: the attempt's window of the resource samples.
    var resources: ResourceSummary?
    /// Derived: the model's largest dimension against `LabReport.rulerMM`.
    var scale: ScaleCheck?

    init(id: Int, level: String, levelRawValue: String, configuration: ReconstructionConfiguration,
         imagesOnDisk: Int, requestedT: Double) {
        self.id = id
        self.level = level
        self.levelRawValue = levelRawValue
        self.configuration = configuration
        self.imagesOnDisk = imagesOnDisk
        self.requestedT = requestedT
    }
}

struct StageMark: Codable, Equatable, Sendable {
    var t: Double
    var stage: String
}

struct ProgressMark: Codable, Equatable, Sendable {
    var t: Double
    var fraction: Double
    var etaSeconds: Double?
}

struct ReconstructionWarnings: Codable, Equatable, Sendable {
    var invalidSamples = 0
    var skippedSamples = 0
    var automaticDownsampling = false
    var stitchingIncomplete = false
    /// The first distinct `invalidSample` reasons, verbatim.
    var invalidReasons: [String] = []
}

struct ModelMetrics: Codable, Equatable, Sendable {
    /// Relative to the run directory, e.g. `Models/reduced-1.usdz`.
    var file: String
    var fileBytes: Int64
    var triangles: Int?
    var meshParts: Int?
    /// The bounding box in millimetres (x, y, z), as RealityKit loads the model.
    var extentsMM: [Double]?
    var textures: [TextureInfo] = []
    /// The USD layers inside the archive, e.g. `baked_mesh.usdc`.
    var layers: [String] = []
    /// What could not be measured, verbatim.
    var inspectionErrors: [String] = []

    var largestMM: Double? { extentsMM?.max() }
}

struct TextureInfo: Codable, Equatable, Sendable {
    var name: String
    var format: String
    var bytes: Int64
    var width: Int?
    var height: Int?
}

/// One entry of the run's timeline.
struct LabEvent: Codable, Equatable, Sendable {
    var t: Double
    /// `state`, `feedback`, `tracking`, `pass`, `action`, `scene`, `thermal`, `reconstruction`.
    var kind: String
    var value: String
}

/// An error, verbatim: what `String(describing:)` and `NSError` say about it.
struct LabError: Codable, Equatable, Sendable {
    var t: Double
    /// Where it came from, e.g. `capture`, `reconstruction#2 process`.
    var context: String
    var description: String
    var localizedDescription: String
    var domain: String
    var code: Int

    init(t: Double, context: String, description: String, localizedDescription: String, domain: String,
         code: Int) {
        self.t = t
        self.context = context
        self.description = description
        self.localizedDescription = localizedDescription
        self.domain = domain
        self.code = code
    }

    init(_ error: any Error, t: Double, context: String) {
        let ns = error as NSError
        self.init(
            t: t, context: context, description: String(describing: error),
            localizedDescription: ns.localizedDescription, domain: ns.domain, code: ns.code)
    }
}

// MARK: - Lifecycle

extension LabReport {
    /// The newest offset on the timeline.
    var lastT: Double {
        var latest = capture.finishedT ?? capture.startedT ?? 0
        for attempt in reconstructions {
            latest = max(latest, attempt.finishedT ?? attempt.progress.last?.t ?? attempt.requestedT)
        }
        latest = max(latest, events.last?.t ?? 0, resourceSamples.last?.t ?? 0)
        return latest
    }

    /// A run that was still capturing or reconstructing when its process ended: whatever was
    /// running becomes `interrupted` at the last moment the report knew of. Idempotent.
    func markingInterrupted() -> LabReport {
        var report = self
        let end = lastT
        var changed = false
        if report.capture.outcome == .running {
            report.capture.outcome = .interrupted
            report.capture.finishedT = end
            changed = true
        }
        for index in report.reconstructions.indices where report.reconstructions[index].outcome == .running {
            report.reconstructions[index].outcome = .interrupted
            report.reconstructions[index].finishedT = end
            changed = true
        }
        if changed {
            report.events.append(LabEvent(t: end, kind: "action", value: "interrupted: the process ended"))
        }
        return report
    }

    /// Fills every derived field from the recorded ones; `t` is now, the end of anything running.
    func finalized(at t: Double) -> LabReport {
        var report = self
        let captureEnd = capture.finishedT ?? t
        if let start = capture.startedT {
            report.capture.durationSeconds = capture.finishedT.map { LabMath.round($0 - start) }
            let states = events.filter { $0.kind == "state" }.map { (t: $0.t, value: $0.value) }
            report.capture.stateSeconds = LabMath.durations(of: states, until: captureEnd)
            report.capture.resources = ResourceSummary(samples: resourceSamples, from: start, to: captureEnd)
        }
        for index in report.reconstructions.indices {
            var attempt = report.reconstructions[index]
            let end = attempt.finishedT ?? t
            attempt.durationSeconds = attempt.finishedT.map { LabMath.round($0 - attempt.requestedT) }
            attempt.ingestSeconds = attempt.inputCompleteT.map { LabMath.round($0 - attempt.requestedT) }
            if let first = attempt.progress.first(where: { $0.etaSeconds != nil }) {
                attempt.firstEstimateSeconds = first.etaSeconds
                attempt.firstEstimateAtSeconds = LabMath.round(first.t - attempt.requestedT)
            } else {
                attempt.firstEstimateSeconds = nil
                attempt.firstEstimateAtSeconds = nil
            }
            attempt.stageSeconds = LabMath.durations(
                of: attempt.stages.map { (t: $0.t, value: $0.stage) }, until: end)
            attempt.resources = ResourceSummary(samples: resourceSamples, from: attempt.requestedT, to: end)
            if let ruler = rulerMM, let largest = attempt.output?.largestMM {
                attempt.scale = ScaleCheck(rulerMM: ruler, modelMM: largest)
            } else {
                attempt.scale = nil
            }
            report.reconstructions[index] = attempt
        }
        report.resources = ResourceSummary(samples: resourceSamples, from: 0, to: max(t, lastT))
        return report
    }

    /// The report for a chat: no timeline, resource samples or progress marks; the errors,
    /// summaries, stages and outputs stay.
    func compacted() -> LabReport {
        var report = self
        report.events = []
        report.resourceSamples = []
        for index in report.reconstructions.indices {
            report.reconstructions[index].progress = []
        }
        return report
    }
}

// MARK: - Encoding

extension LabReport {
    /// Stable JSON (sorted keys, ISO 8601 dates); pretty for the file, one line for the clipboard.
    func encoded(pretty: Bool = true) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = pretty
            ? [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            : [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }

    /// The one-line, compact JSON that "Copy report" puts on the clipboard.
    func clipboardText(at t: Double) throws -> String {
        let data = try finalized(at: t).compacted().encoded(pretty: false)
        return String(decoding: data, as: UTF8.self)
    }

    static func decode(from data: Data) throws -> LabReport {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let probe = try decoder.decode(SchemaProbe.self, from: data)
        guard probe.schema == schemaName else { throw LabReportError.notALabReport(probe.schema) }
        guard probe.schemaVersion <= currentSchemaVersion else {
            throw LabReportError.unsupportedSchemaVersion(probe.schemaVersion)
        }
        return try decoder.decode(LabReport.self, from: data)
    }

    private struct SchemaProbe: Decodable {
        let schema: String
        let schemaVersion: Int
    }
}

enum LabReportError: Error, Equatable {
    case notALabReport(String)
    case unsupportedSchemaVersion(Int)
}

// MARK: - Run ids

/// A run's directory name: the local time it started and its mode, `20261205-153012-object`;
/// `-2`, `-3`… when that second is taken. Sorts by time in Files.
enum LabRunID {
    static func make(date: Date, mode: LabCaptureMode, timeZone: TimeZone = .current,
                     taken: Set<String> = []) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        func pad(_ value: Int?, _ width: Int) -> String {
            let digits = String(value ?? 0)
            return String(repeating: "0", count: max(0, width - digits.count)) + digits
        }
        let stamp = pad(c.year, 4) + pad(c.month, 2) + pad(c.day, 2) + "-"
            + pad(c.hour, 2) + pad(c.minute, 2) + pad(c.second, 2)
        let base = "\(stamp)-\(mode.rawValue)"
        guard taken.contains(base) else { return base }
        var suffix = 2
        while taken.contains("\(base)-\(suffix)") { suffix += 1 }
        return "\(base)-\(suffix)"
    }
}
