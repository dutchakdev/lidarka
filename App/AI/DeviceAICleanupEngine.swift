import Foundation
import FusionCore
import LidarkaAI
import MeshCore
import ScanCore

/// AI cleanup on this device: the scan's original model (it sits on the capture) through
/// `AICleanupRunner` (Vision on the Neural Engine, then the object or space cleanup), saved as a new
/// model version (`<pipeline>+ai-object` or `+ai-space`) that becomes the current one. The original
/// is never touched. Nothing leaves the device. docs/dev/ai-cleanup.md.
///
/// The journal gets `ai_run` (what it did, in numbers), `ai_cancelled` (info) or `ai_failed`
/// (docs/dev/diagnostics.md). Internal builds also keep the run for the developer, as the lab does
/// (`capture/ai-lab/<time>`, `ObjectCleanupLabRun`).
struct DeviceAICleanupEngine: AICleanupEngine {
    let library: ScanLibrary
    var options = AICleanupRunner.Options()

    func run(_ item: LibraryScan, progress: @escaping @Sendable (AICleanupStage) -> Void) async throws -> AICleanupResult {
        let library = library, options = options
        let work = Task.detached(priority: .userInitiated) {
            try Self.run(item, options: options, library: library, progress: progress)
        }
        return try await withTaskCancellationHandler {
            try await work.value
        } onCancel: {
            work.cancel()
        }
    }

    /// Synchronous and slow: off the main actor only.
    static func run(
        _ item: LibraryScan, options: AICleanupRunner.Options, library: ScanLibrary,
        progress: @escaping @Sendable (AICleanupStage) -> Void
    ) throws -> AICleanupResult {
        let clock = ContinuousClock()
        let started = clock.now
        let scan: DiagnosticsValue = .string(item.id.uuidString)
        func fail(_ stage: String, _ error: any Error, as failure: AICleanupFailure) -> any Error {
            if error is CancellationError {
                Log.ai.info("ai_cancelled", "", ["scan": scan, "stage": .string(stage), "total_s": .seconds(seconds(clock.now - started))])
                return error
            }
            var fields: Log.Fields = ["scan": scan, "stage": .string(stage)]
            if let runner = error as? ObjectCleanupRunner.Failure, case .misaligned(let median) = runner {
                fields["depth_agreement_mm"] = .double((Double(median) * 10_000).rounded() / 10)
            }
            Log.ai.error("ai_failed", error: error, fields)
            return failure
        }

        progress(.preparing)
        let exists = { (entry: ModelEntry) in FileManager.default.fileExists(atPath: item.bundle.url(of: entry).path) }
        guard let source = item.manifest.originalModel(exists: exists) else {
            throw fail("model", ModelVersionError.notFound("original"), as: .unavailable(.noOriginal))
        }
        let mesh: TriangleMesh
        do {
            mesh = try ModelIOLoader.load(item.bundle.url(of: source))
            try Task.checkCancellation()
        } catch {
            throw fail("model", error, as: .failed)
        }

        let outcome: AICleanupRunner.Outcome
        do {
            outcome = try AICleanupRunner.run(captureDirectory: item.bundle.captureURL, mesh: mesh, options: options) { stage in
                switch stage {
                case .looking(let done, let total): progress(.looking(done: done, total: total))
                case .cleaning(let kind): progress(.cleaning(kind))
                case .texture: progress(.saving)
                }
            }
            try Task.checkCancellation()
        } catch let failure as ObjectCleanupRunner.Failure where failure == .noCapture || failure == .noKeyframes {
            throw fail("cleanup", failure, as: .unavailable(.noRawData))
        } catch {
            throw fail("cleanup", error, as: .failed)
        }

        var saved: ModelEntry?
        if let cleaned = outcome.mesh {
            progress(.saving)
            let step: ModelStep = outcome.summary.route == .object ? .aiObject : .aiSpace
            do {
                saved = try save(
                    cleaned, of: item, source: source, step: step, textureSize: textureSide(outcome.texture, source: source),
                    library: library)
            } catch {
                throw fail("save", error, as: .saveFailed)
            }
        }
        let total = seconds(clock.now - started)
        logRun(outcome, scan: scan, source: source, totalSeconds: total, saved: saved)
        #if DEBUG || LIDARKA_INTERNAL
        keepForTheDeveloper(outcome, mesh: mesh, source: source, options: options, saved: saved, totalSeconds: total, item: item)
        #endif
        return AICleanupResult(summary: outcome.summary, saved: saved)
    }

    /// Writes `mesh` as the scan's new current version, made from `source` by `step`. The internal
    /// labs save through it too.
    static func save(
        _ mesh: TriangleMesh, of item: LibraryScan, source: ModelEntry, step: ModelStep, textureSize: Int?, library: ScanLibrary
    ) throws -> ModelEntry {
        let title = item.manifest.name
        let data = try USDZWriter.archive(mesh, name: title, baseName: ExportFileName.make(from: title))
        let file = FileManager.default.temporaryDirectory.appending(path: "ai-\(UUID().uuidString).usdz")
        try data.write(to: file, options: .atomic)
        let size = mesh.bounds?.size ?? .zero
        let entry = ModelEntry(
            path: "", quality: source.quality, pipelineVersion: source.pipelineVersion(after: step), createdAt: Date(),
            triangles: mesh.triangleCount,
            dimensionsMillimetres: Dimensions(x: Double(size.x) * 1_000, y: Double(size.y) * 1_000, z: Double(size.z) * 1_000),
            accuracyMillimetres: source.accuracyMillimetres, textureSize: textureSize)
        do {
            return try library.addModel(to: item.id, moving: file, entry: entry)
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
    }

    /// Quick LiDAR's raw data is there (`capture/lidar/session.json`): what AI cleanup reads.
    static func hasLidarCapture(_ item: LibraryScan, fileManager: FileManager = .default) -> Bool {
        let session = item.bundle.captureURL
            .appending(path: LidarCaptureFormat.folder, directoryHint: .isDirectory)
            .appending(path: LidarCaptureFormat.sessionFile)
        return fileManager.fileExists(atPath: session.path)
    }

    /// The new version's largest texture side.
    static func textureSide(_ texture: AICleanupRunner.Texture, source: ModelEntry) -> Int? {
        switch texture {
        case .rebuilt(_, let side, _, _): side
        case .dropped: nil
        case .untextured: source.textureSize
        }
    }

    /// `ai_run` in the journal (docs/dev/diagnostics.md): the route and why, what it did, how long.
    static func logRun(
        _ outcome: AICleanupRunner.Outcome, scan: DiagnosticsValue, source: ModelEntry, totalSeconds: Double, saved: ModelEntry?
    ) {
        let object = outcome.object, report = object.result.report
        let route = object.route, evidence = route.evidence
        var fields: Log.Fields = [
            "scan": scan,
            "source": .string(source.pipelineVersion),
            "route": .string(route.kind.rawValue),
            "outcome": .string(outcome.summary.outcome.rawValue),
            "keyframes": .int(object.keyframes),
            "empty_keyframes": .int(object.emptyKeyframes),
            "subject_share": .double((Double(evidence.subjectShare) * 1000).rounded() / 1000),
            "tri": .int(report.triangles),
            "vision_s": .seconds(object.vision.turn + object.vision.foreground + object.vision.people + object.decodeSeconds),
            "cleanup_s": .seconds(object.cleanupSeconds + outcome.spaceSeconds),
            "texture_s": .seconds(outcome.textureSeconds),
            "total_s": .seconds(totalSeconds),
            "saved": .bool(saved != nil),
        ]
        if evidence.subjectFound {
            fields["looked_at"] = .double((Double(evidence.lookedAtShare) * 1000).rounded() / 1000)
            fields["view_spread_deg"] = .int(Int(evidence.viewSpread.rounded()))
            fields["inside"] = .double((Double(evidence.insideShare) * 1000).rounded() / 1000)
        }
        if let agreement = object.depthAgreement { fields["depth_agreement_mm"] = .double((Double(agreement) * 10_000).rounded() / 10) }
        let summary = outcome.summary
        switch summary.route {
        case .object:
            fields["kept_tri"] = .int(report.keptTriangles)
            fields["removed_share"] = .double((Double(summary.removedShare) * 1000).rounded() / 1000)
        case .space:
            if let space = outcome.space?.result.report {
                fields["space_outcome"] = .string(space.outcome.rawValue)
                fields["person_tri"] = .int(space.personTriangles)
                fields["transient_tri"] = .int(space.transientTriangles)
                fields["snapped"] = .int(space.snappedVertices)
                fields["holes"] = .int(space.holesFilled)
                fields["floaters"] = .int(space.floaters)
                fields["with_people"] = .int(outcome.space?.keyframesWithPeople ?? 0)
            }
        }
        switch outcome.texture {
        case .rebuilt(let from, let to, let kept, let blanked):
            fields["texture"] = .string("rebuilt")
            fields["texture_px"] = .string("\(from)→\(to)")
            fields["texels_kept"] = .int(kept)
            fields["texels_blanked"] = .int(blanked)
        case .dropped:
            fields["texture"] = .string("dropped")
        case .untextured:
            fields["texture"] = .string("none")
        }
        Log.ai.info("ai_run", "", fields)
    }

    static func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) * 1e-18
    }

    #if DEBUG || LIDARKA_INTERNAL
    /// Internal builds: the run's masks, mesh and numbers into the scan's raw data, as the lab saves
    /// them (`capture/ai-lab/<time>`), so «Звіт для розробника» with the raw data carries it.
    static func keepForTheDeveloper(
        _ outcome: AICleanupRunner.Outcome, mesh: TriangleMesh, source: ModelEntry, options: AICleanupRunner.Options,
        saved: ModelEntry?, totalSeconds: Double, item: LibraryScan
    ) {
        let lines = outcome.object.result.report.summaryLines + outcome.object.route.lines
            + ["ai cleanup: \(outcome.summary.outcome.rawValue)", saved.map { "saved \($0.path)" } ?? "not saved"]
        do {
            _ = try ObjectCleanupLabScreen.writeRun(
                outcome.object, mesh: mesh, source: source, options: options.object, lines: lines, saved: saved,
                readSeconds: 0, totalSeconds: totalSeconds, capture: item.bundle.captureURL)
        } catch {
            Log.ai.error("ai_bundle_failed", error: error, ["scan": .string(item.id.uuidString)])
        }
    }
    #endif
}

extension AICleanupAvailability {
    /// The viewer's action for this scan, for this person: their purchase and their switch in «Для
    /// підтримувачів» (on unless they turned it off).
    init(_ item: LibraryScan, isSupporter: Bool, isOn: Bool, scope: ReleaseScope = .current) {
        self.init(
            scope: scope, isSupporter: isSupporter, isOn: isOn,
            scan: Scan(item, hasLidarCapture: DeviceAICleanupEngine.hasLidarCapture(item)))
    }
}
