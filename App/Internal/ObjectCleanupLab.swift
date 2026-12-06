#if DEBUG || LIDARKA_INTERNAL
import Foundation
import FusionCore
import LidarkaAI
import MeshCore
import Observation
import ScanCore
import SwiftUI

/// Spike S-AI-2's lab (docs/spikes/s-ai-2-object-cleanup.md): «Вирізати предмет» on a Quick LiDAR scan
/// from the library, on this device. Vision segments every keyframe, `ObjectCleanup` keeps the
/// object, and the result is saved as a new model version (`<pipeline>+ai-object`); the original
/// stays. The numbers go to the screen for the spike, every run is saved into the scan's raw data
/// (`capture/ai-lab/<time>`, `ObjectCleanupLabRun`) for `lidarka-cleanup --lab-run` on Linux, and
/// `ai_lab_run` goes to the journal. Internal: English, `Text(verbatim:)`.
///
/// Spike S-AI-2b: every run also says what the single «AI-обробка» would do with the scan
/// (`AIProcessingKind`: object or space, and why); the route can be forced by hand. Only an
/// object route saves a model; the space cleanup (S-AI-3) is not in this lab.
@MainActor @Observable
final class ObjectCleanupLabModel {
    private(set) var running: UUID?
    private(set) var progress = (done: 0, total: 0)
    private(set) var reports: [UUID: String] = [:]
    var people = true
    /// nil: the rules decide.
    var route: AIProcessingKind?

    func start(_ item: LibraryScan, library: LibraryModel) async {
        guard running == nil else { return }
        running = item.id
        progress = (0, 0)
        let options = ObjectCleanupRunner.Options(segmenter: .init(people: people), route: route)
        let store = library.library
        let model = self
        let report = await Task.detached(priority: .userInitiated) {
            await ObjectCleanupLabScreen.run(item, options: options, library: store) { done, total in
                Task { @MainActor in model.progress = (done, total) }
            }
        }.value
        reports[item.id] = report
        running = nil
        await library.refresh()
    }
}

struct ObjectCleanupLabScreen: View {
    @Environment(LibraryModel.self) private var library
    @State private var model = ObjectCleanupLabModel()

    /// Quick LiDAR scans that still have their raw data and a model.
    private var candidates: [LibraryScan] {
        library.items.filter { $0.manifest.mode == .quickLidar && $0.hasRawData && $0.availableModel != nil && !$0.isBusy }
    }

    var body: some View {
        @Bindable var model = model
        List {
            Section {
                Text(verbatim: "Vision's foreground instances (and person segmentation) on every keyframe, then the cleanup on the scan's own model. The target is the «Обмежити» box's centre, else where the keyframes look; when that is found in fewer than half of the keyframes, the masks' consensus; else nothing (no single subject). Saved as a new model version; the original stays. Every run is saved for the developer in the scan's raw data (capture/ai-lab): send «Звіт для розробника» with «Додати сирі дані скану» for this scan.")
                    .font(.footnote)
                Toggle(isOn: $model.people) { Text(verbatim: "Person segmentation") }
                Picker(selection: $model.route) {
                    Text(verbatim: "Automatic").tag(AIProcessingKind?.none)
                    Text(verbatim: "Object").tag(AIProcessingKind?.some(.object))
                    Text(verbatim: "Space").tag(AIProcessingKind?.some(.space))
                } label: {
                    Text(verbatim: "Route")
                }
                Text(verbatim: "Route: object when one subject is in at least half of the keyframes, in the picture's middle in at least half, seen from directions at least 30° apart, and the camera was outside it; else space (not saved here).")
                    .font(.footnote)
            }
            Section {
                if candidates.isEmpty {
                    Text(verbatim: "No Quick LiDAR scan with raw data.")
                }
                ForEach(candidates, id: \.id) { item in
                    Button {
                        Task { await model.start(item, library: library) }
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: item.manifest.name)
                            if model.running == item.id {
                                ProgressView(value: Double(model.progress.done), total: Double(max(model.progress.total, 1)))
                            }
                            if let report = model.reports[item.id] {
                                Text(verbatim: report).font(.caption.monospacedDigit()).textSelection(.enabled)
                            }
                        }
                    }
                    .disabled(model.running != nil)
                }
            } header: {
                Text(verbatim: "Quick LiDAR scans")
            }
        }
        .navigationTitle(Text(verbatim: "AI cleanup lab"))
        .task { await library.refresh() }
    }

    /// The scan's original model (the first on-device version that is not an edit), else the current one.
    nonisolated static func sourceModel(of item: LibraryScan) -> ModelEntry? {
        let exists = { (entry: ModelEntry) in FileManager.default.fileExists(atPath: item.bundle.url(of: entry).path) }
        return item.manifest.models.first { !$0.pipelineVersion.contains("+") && exists($0) } ?? item.availableModel
    }

    nonisolated static func run(
        _ item: LibraryScan, options: ObjectCleanupRunner.Options, library: ScanLibrary,
        progress: @escaping @Sendable (Int, Int) -> Void
    ) async -> String {
        guard let source = sourceModel(of: item) else { return "No model." }
        let clock = ContinuousClock()
        let started = clock.now
        let scan: DiagnosticsValue = .string(item.id.uuidString)
        let mesh: TriangleMesh
        do {
            mesh = try ModelIOLoader.load(item.bundle.url(of: source))
        } catch {
            Log.ai.error("ai_lab_failed", error: error, ["scan": scan, "stage": "model"])
            return "Could not read \(source.path): \(error)"
        }
        let readSeconds = seconds(clock.now - started)
        let outcome: ObjectCleanupRunner.Outcome
        do {
            outcome = try ObjectCleanupRunner.run(captureDirectory: item.bundle.captureURL, mesh: mesh, options: options, progress: progress)
        } catch {
            var fields: Log.Fields = ["scan": scan, "stage": "cleanup"]
            if let failure = error as? ObjectCleanupRunner.Failure, case .misaligned(let median) = failure {
                fields["depth_agreement_mm"] = .double((Double(median) * 10_000).rounded() / 10)
            }
            Log.ai.error("ai_lab_failed", error: error, fields)
            return "Failed: \(error)"
        }
        let report = outcome.result.report
        let frames = Double(max(outcome.keyframes, 1))
        func ms(_ seconds: Double) -> String { String(format: "%.0f ms", seconds * 1000) }
        let visionMask = outcome.visionWidth > 0 ? "\(outcome.visionWidth)×\(outcome.visionHeight)" : "none"
        var lines = [
            "\(source.path): \(mesh.triangleCount) triangles, read \(String(format: "%.1f s", readSeconds))",
            "\(outcome.keyframes) of \(outcome.captureKeyframes) keyframes (\(outcome.emptyKeyframes) without a salient object), Vision mask \(visionMask), masks \(options.maskWidth)×\(options.maskHeight)",
            "per keyframe: decode \(ms(outcome.decodeSeconds / frames)), turn \(ms(outcome.vision.turn / frames)), foreground \(ms(outcome.vision.foreground / frames)), people \(ms(outcome.vision.people / frames))",
            "cleanup \(String(format: "%.2f s", outcome.cleanupSeconds)) (votes \(String(format: "%.2f s", report.votingSeconds))); model vs LiDAR \(outcome.depthAgreement.map { String(format: "%.1f mm", $0 * 1000) } ?? "—")",
        ] + report.summaryLines + outcome.route.lines
        var saved: ModelEntry?
        if outcome.route.kind == .space {
            lines.append("Route space: the space cleanup (S-AI-3) is not in this lab; not saved.")
        } else if report.keptTriangles > 0 {
            do {
                saved = try save(outcome.result.mesh, of: item, source: source, library: library)
                lines.append("saved \(saved?.path ?? "?") in \(String(format: "%.1f s", seconds(clock.now - started))) in all")
            } catch {
                lines.append("Not saved: \(error)")
            }
        } else {
            lines.append("Nothing kept: not saved.")
        }

        // The run bundle, kept or not (nothing kept is the case to diagnose): into the scan's raw
        // data, so «Звіт для розробника» with this scan's raw data carries it.
        let total = seconds(clock.now - started)
        var bundle: String?
        do {
            let folder = try writeRun(
                outcome, mesh: mesh, source: source, options: options, lines: lines, saved: saved,
                readSeconds: readSeconds, totalSeconds: total, capture: item.bundle.captureURL)
            bundle = folder.lastPathComponent
            lines.append("run saved: capture/\(ObjectCleanupLabRun.folder)/\(folder.lastPathComponent) (goes with «Звіт для розробника» › «Додати сирі дані скану»)")
        } catch {
            Log.ai.error("ai_lab_bundle_failed", error: error, ["scan": scan])
            lines.append("Run not saved: \(error)")
        }
        logRun(outcome, scan: scan, people: options.segmenter.people, totalSeconds: total, bundle: bundle, saved: saved != nil)
        return lines.joined(separator: "\n")
    }

    /// `capture/ai-lab/<UTC time>/`: run.json, the masks, the mesh (`ObjectCleanupLabRun`).
    nonisolated static func writeRun(
        _ outcome: ObjectCleanupRunner.Outcome, mesh: TriangleMesh, source: ModelEntry, options: ObjectCleanupRunner.Options,
        lines: [String], saved: ModelEntry?, readSeconds: Double, totalSeconds: Double, capture: URL
    ) throws -> URL {
        let system = ProcessInfo.processInfo.operatingSystemVersion
        let diagnoses = outcome.result.views
        let views = outcome.segmented.enumerated().map { index, keyframe in
            ObjectCleanupLabRun.View(
                index: index, keyframe: keyframe.image, orientation: keyframe.orientation.rawValue,
                visionInstances: keyframe.instances, people: keyframe.mask.people != nil,
                diagnosis: index < diagnoses.count ? diagnoses[index] : nil)
        }
        let now = Date()
        let run = ObjectCleanupLabRun(
            created: now,
            build: .init(
                version: BuildInfo.version, build: BuildInfo.build, commit: BuildInfo.commit,
                device: DeviceProbe.modelIdentifier(), system: "\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)"),
            model: .init(
                path: source.path, pipeline: source.pipelineVersion, triangles: mesh.triangleCount, vertices: mesh.vertexCount,
                readSeconds: readSeconds),
            target: outcome.target, cleanup: options.cleanup,
            segmenter: .init(rotation: options.segmenter.rotation.rawValue, people: options.segmenter.people, maxSide: options.segmenter.maxSide),
            maskWidth: options.maskWidth, maskHeight: options.maskHeight, maxDisagreement: options.maxDisagreement,
            keyframes: outcome.captureKeyframes,
            vision: .init(
                width: outcome.visionWidth, height: outcome.visionHeight, emptyKeyframes: outcome.emptyKeyframes,
                decodeSeconds: outcome.decodeSeconds, turnSeconds: outcome.vision.turn, foregroundSeconds: outcome.vision.foreground,
                peopleSeconds: outcome.vision.people),
            depthAgreement: outcome.depthAgreement, cleanupSeconds: outcome.cleanupSeconds, totalSeconds: totalSeconds,
            report: outcome.result.report, views: views, lines: lines, saved: saved?.path, route: outcome.route)
        return try ObjectCleanupLabRun.write(
            run, masks: outcome.segmented.map(\.mask), mesh: mesh, captureDirectory: capture, date: now)
    }

    /// `ai_lab_run` in the journal: the run's key numbers (docs/dev/diagnostics.md).
    nonisolated static func logRun(
        _ outcome: ObjectCleanupRunner.Outcome, scan: DiagnosticsValue, people: Bool, totalSeconds: Double, bundle: String?, saved: Bool
    ) {
        let report = outcome.result.report
        var fields: Log.Fields = [
            "scan": scan,
            "outcome": .string(report.outcome.rawValue),
            "keyframes": .int(outcome.keyframes),
            "empty_keyframes": .int(outcome.emptyKeyframes),
            "with_instance": .int(report.viewsWithInstances),
            "focus_source": .string(report.focusSource.rawValue),
            "target_source": .string(report.targetSource.rawValue),
            "focus_used": .int(report.focusViewsUsed),
            "needed": .int(report.subjectViewsNeeded),
            "views_used": .int(report.viewsUsed),
            "views_skipped": .int(report.viewsSkipped),
            "tri": .int(report.triangles),
            "kept_tri": .int(report.keptTriangles),
            "kept_m2": .double((Double(report.keptArea) * 1000).rounded() / 1000),
            "area_m2": .double((Double(report.keptArea + report.removedArea) * 1000).rounded() / 1000),
            "people": .bool(people),
            "vision_s": .seconds(outcome.vision.turn + outcome.vision.foreground + outcome.vision.people + outcome.decodeSeconds),
            "cleanup_s": .seconds(outcome.cleanupSeconds),
            "total_s": .seconds(totalSeconds),
            "saved": .bool(saved),
        ]
        for reason in ObjectCleanup.SkipReason.allCases where report.focusSkips[reason] > 0 {
            fields["focus_skip_" + reason.rawValue] = .int(report.focusSkips[reason])
        }
        for reason in ObjectCleanup.SkipReason.allCases where report.skips[reason] > 0 {
            fields["skip_" + reason.rawValue] = .int(report.skips[reason])
        }
        if let consensus = report.consensus {
            fields["consensus_seeds"] = .int(consensus.seedTriangles)
            fields["consensus_coverage"] = .double((Double(consensus.coverage) * 1000).rounded() / 1000)
            fields["consensus_accepted"] = .bool(consensus.accepted)
        }
        if let agreement = outcome.depthAgreement { fields["depth_agreement_mm"] = .double((Double(agreement) * 10_000).rounded() / 10) }
        if let bundle { fields["bundle"] = .string(bundle) }
        // S-AI-2b: the «AI-обробка» route and its evidence.
        let route = outcome.route, evidence = route.evidence
        fields["route"] = .string(route.kind.rawValue)
        fields["route_auto"] = .string(route.automatic.rawValue)
        fields["route_manual"] = .bool(route.manual)
        fields["subject_share"] = .double((Double(evidence.subjectShare) * 1000).rounded() / 1000)
        if evidence.subjectFound {
            fields["looked_at"] = .double((Double(evidence.lookedAtShare) * 1000).rounded() / 1000)
            fields["view_spread_deg"] = .int(Int(evidence.viewSpread.rounded()))
            fields["inside"] = .double((Double(evidence.insideShare) * 1000).rounded() / 1000)
        }
        if let size = evidence.subjectSize { fields["subject_m"] = .double((Double(size) * 1000).rounded() / 1000) }
        fields["route_s"] = .seconds(outcome.routeSeconds)
        Log.ai.info("ai_lab_run", "", fields)
    }

    /// Appended to the source model's pipeline version.
    nonisolated static let pipelineSuffix = "+ai-object"

    nonisolated static func save(_ mesh: TriangleMesh, of item: LibraryScan, source: ModelEntry, library: ScanLibrary) throws -> ModelEntry {
        let title = item.manifest.name
        let data = try USDZWriter.archive(mesh, name: title, baseName: ExportFileName.make(from: title))
        let file = FileManager.default.temporaryDirectory.appending(path: "ai-object-\(UUID().uuidString).usdz")
        try data.write(to: file, options: .atomic)
        let size = mesh.bounds?.size ?? .zero
        let entry = ModelEntry(
            path: "", quality: source.quality, pipelineVersion: source.pipelineVersion + pipelineSuffix, createdAt: Date(),
            triangles: mesh.triangleCount,
            dimensionsMillimetres: Dimensions(x: Double(size.x) * 1_000, y: Double(size.y) * 1_000, z: Double(size.z) * 1_000),
            accuracyMillimetres: source.accuracyMillimetres, textureSize: source.textureSize)
        do {
            return try library.addModel(to: item.id, moving: file, entry: entry)
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
    }

    nonisolated static func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) * 1e-18
    }
}
#endif
