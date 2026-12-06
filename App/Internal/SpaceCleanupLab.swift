#if DEBUG || LIDARKA_INTERNAL
import Foundation
import FusionCore
import LidarkaAI
import MeshCore
import Observation
import ScanCore
import SwiftUI

/// Spike S-AI-3's lab (docs/spikes/s-ai-3-space-cleanup.md): the space branch of «AI-обробка» on a
/// Quick LiDAR scan of a room, on this device. The switch at the top makes the next Quick LiDAR
/// captures record ARKit's classified mesh (`QuickLidarSceneMeshRecording`); then Vision's person
/// segmentation runs on every keyframe and `SpaceCleanup` takes people, moving clutter and debris
/// out, flattens walls, floor and ceiling and fills their small holes. The result is saved as a new
/// model version (`<pipeline>+ai-space`); the original stays. Every run is saved into the scan's raw
/// data (`capture/ai-lab/<time>-space`, `SpaceCleanupLabRun`) for `lidarka-cleanup --lab-run` on
/// Linux, and `ai_space_run` goes to the journal. Internal: English, `Text(verbatim:)`.
@MainActor @Observable
final class SpaceCleanupLabModel {
    private(set) var running: UUID?
    private(set) var progress = (done: 0, total: 0)
    private(set) var reports: [UUID: String] = [:]
    var people = true
    var labels = true

    func start(_ item: LibraryScan, library: LibraryModel) async {
        guard running == nil else { return }
        running = item.id
        progress = (0, 0)
        let options = SpaceCleanupRunner.Options(people: people, useSceneMesh: labels)
        let store = library.library
        let model = self
        let report = await Task.detached(priority: .userInitiated) {
            SpaceCleanupLabScreen.run(item, options: options, library: store) { done, total in
                Task { @MainActor in model.progress = (done, total) }
            }
        }.value
        reports[item.id] = report
        running = nil
        await library.refresh()
    }
}

struct SpaceCleanupLabScreen: View {
    @Environment(LibraryModel.self) private var library
    @State private var model = SpaceCleanupLabModel()
    @AppStorage(QuickLidarSceneMeshRecording.key) private var recordSceneMesh = false

    /// Quick LiDAR scans that still have their raw data and a model.
    private var candidates: [LibraryScan] {
        library.items.filter { $0.manifest.mode == .quickLidar && $0.hasRawData && $0.availableModel != nil && !$0.isBusy }
    }

    var body: some View {
        @Bindable var model = model
        List {
            Section {
                Toggle(isOn: $recordSceneMesh) { Text(verbatim: "Record ARKit's classified mesh") }
                Text(verbatim: "From the next Quick LiDAR scan on, ARKit's scene reconstruction (.meshWithClassification) runs during the capture and its mesh is saved with the raw data (lidar/scene-mesh.*): walls, floor, ceiling, tables, seats, windows, doors. Its cost goes to the journal: ar_hz, skipped and mesh_* in ql_tick and ql_summary, ql_scene_mesh at «Стоп». Off: captures run exactly as for users.")
                    .font(.footnote)
            } header: {
                Text(verbatim: "Capture")
            }
            Section {
                Text(verbatim: "Vision's person segmentation on every keyframe, ARKit's labels when the scan has them, then the cleanup on the scan's own model: people and things that moved go, walls, floor and ceiling are flattened (1 cm), their small holes filled, loose debris dropped. Saved as a new model version; the original stays. Every run is saved for the developer in the scan's raw data (capture/ai-lab): send «Звіт для розробника» with «Додати сирі дані скану» for this scan.")
                    .font(.footnote)
                Toggle(isOn: $model.people) { Text(verbatim: "Person segmentation") }
                Toggle(isOn: $model.labels) { Text(verbatim: "ARKit's labels (when the scan has them)") }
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
                            Text(verbatim: SceneMeshFormat.exists(captureDirectory: item.bundle.captureURL) ? "ARKit mesh recorded" : "no ARKit mesh")
                                .font(.caption)
                                .foregroundStyle(.secondary)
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
        .navigationTitle(Text(verbatim: "AI space lab"))
        .task { await library.refresh() }
    }

    nonisolated static func run(
        _ item: LibraryScan, options: SpaceCleanupRunner.Options, library: ScanLibrary, progress: @escaping @Sendable (Int, Int) -> Void
    ) -> String {
        guard let source = ObjectCleanupLabScreen.sourceModel(of: item) else { return "No model." }
        let clock = ContinuousClock()
        let started = clock.now
        let scan: DiagnosticsValue = .string(item.id.uuidString)
        let mesh: TriangleMesh
        do {
            mesh = try ModelIOLoader.load(item.bundle.url(of: source))
        } catch {
            Log.ai.error("ai_space_failed", error: error, ["scan": scan, "stage": "model"])
            return "Could not read \(source.path): \(error)"
        }
        let readSeconds = seconds(clock.now - started)
        let outcome: SpaceCleanupRunner.Outcome
        do {
            outcome = try SpaceCleanupRunner.run(captureDirectory: item.bundle.captureURL, mesh: mesh, options: options, progress: progress)
        } catch {
            var fields: Log.Fields = ["scan": scan, "stage": "cleanup"]
            if let failure = error as? SpaceCleanupRunner.Failure, case .misaligned(let median) = failure {
                fields["depth_agreement_mm"] = .double((Double(median) * 10_000).rounded() / 10)
            }
            Log.ai.error("ai_space_failed", error: error, fields)
            return "Failed: \(error)"
        }
        let report = outcome.result.report
        let frames = Double(max(outcome.keyframes, 1))
        func ms(_ seconds: Double) -> String { String(format: "%.0f ms", seconds * 1000) }
        let arkit: String
        if let sceneMesh = outcome.sceneMesh {
            arkit = "ARKit mesh: \(sceneMesh.anchors.count) anchors (\(sceneMesh.anchors.filter(\.retired).count) removed by ARKit), \(sceneMesh.faceCount) faces, read \(ms(outcome.sceneMeshSeconds))"
        } else if outcome.captureHasSceneMesh {
            arkit = "ARKit mesh: in the capture, not used (switched off)"
        } else {
            arkit = "ARKit mesh: none in this capture (switch «Record ARKit's classified mesh» on, then scan again)"
        }
        var lines = [
            "\(source.path): \(mesh.triangleCount) triangles, read \(String(format: "%.1f s", readSeconds))",
            arkit,
            "\(outcome.keyframes) of \(outcome.captureKeyframes) keyframes, \(outcome.keyframesWithPeople) with people, \(outcome.failedKeyframes) failed; masks \(options.maskWidth)×\(options.maskHeight)",
            "per keyframe: decode \(ms(outcome.decodeSeconds / frames)), turn \(ms(outcome.turnSeconds / frames)), people \(ms(outcome.peopleSeconds / frames))",
            "cleanup \(String(format: "%.2f s", outcome.cleanupSeconds)); model vs LiDAR \(outcome.depthAgreement.map { String(format: "%.1f mm", $0 * 1000) } ?? "—")",
        ]
        if let error = outcome.visionError { lines.append("Vision did not run: \(error)") }
        lines += report.summaryLines
        var saved: ModelEntry?
        if report.outcome == .cleaned {
            do {
                saved = try save(outcome.result.mesh, of: item, source: source, library: library)
                lines.append("saved \(saved?.path ?? "?") in \(String(format: "%.1f s", seconds(clock.now - started))) in all")
            } catch {
                lines.append("Not saved: \(error)")
            }
        } else {
            lines.append("Nothing changed (\(report.outcome.rawValue)): not saved.")
        }

        // The run bundle, saved or not: into the scan's raw data, so «Звіт для розробника» with this
        // scan's raw data carries it.
        let total = seconds(clock.now - started)
        var bundle: String?
        do {
            let folder = try writeRun(
                outcome, mesh: mesh, source: source, options: options, lines: lines, saved: saved, readSeconds: readSeconds,
                totalSeconds: total, capture: item.bundle.captureURL)
            bundle = folder.lastPathComponent
            lines.append("run saved: capture/\(ObjectCleanupLabRun.folder)/\(folder.lastPathComponent) (goes with «Звіт для розробника» › «Додати сирі дані скану»)")
        } catch {
            Log.ai.error("ai_space_bundle_failed", error: error, ["scan": scan])
            lines.append("Run not saved: \(error)")
        }
        logRun(outcome, scan: scan, people: options.people, totalSeconds: total, bundle: bundle, saved: saved != nil)
        return lines.joined(separator: "\n")
    }

    /// `capture/ai-lab/<UTC time>-space/`: run.json, the person masks, the mesh (`SpaceCleanupLabRun`).
    nonisolated static func writeRun(
        _ outcome: SpaceCleanupRunner.Outcome, mesh: TriangleMesh, source: ModelEntry, options: SpaceCleanupRunner.Options,
        lines: [String], saved: ModelEntry?, readSeconds: Double, totalSeconds: Double, capture: URL
    ) throws -> URL {
        let system = ProcessInfo.processInfo.operatingSystemVersion
        let views = outcome.segmented.enumerated().map { index, keyframe in
            SpaceCleanupLabRun.View(
                index: index, keyframe: keyframe.image, orientation: keyframe.orientation.rawValue, people: keyframe.mask != nil,
                personPixels: keyframe.personPixels)
        }
        let now = Date()
        let report = outcome.result.report
        let run = SpaceCleanupLabRun(
            created: now,
            build: .init(
                version: BuildInfo.version, build: BuildInfo.build, commit: BuildInfo.commit,
                device: DeviceProbe.modelIdentifier(), system: "\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)"),
            model: .init(
                path: source.path, pipeline: source.pipelineVersion, triangles: mesh.triangleCount, vertices: mesh.vertexCount,
                readSeconds: readSeconds),
            cleanup: outcome.cleanup,
            labels: .init(source: report.labelSource, sceneMesh: outcome.sceneMesh, readSeconds: outcome.sceneMeshSeconds),
            vision: .init(
                request: options.people ? options.segmenter.name : "off", keyframesWithPeople: outcome.keyframesWithPeople,
                failedKeyframes: outcome.failedKeyframes, decodeSeconds: outcome.decodeSeconds, peopleSeconds: outcome.peopleSeconds),
            maskWidth: options.maskWidth, maskHeight: options.maskHeight, keyframes: outcome.captureKeyframes,
            depthAgreement: outcome.depthAgreement, cleanupSeconds: outcome.cleanupSeconds, totalSeconds: totalSeconds,
            report: report, views: views, lines: lines, saved: saved?.path)
        // A view without a segmentation: zeros in people.bin (`people: false` in its view).
        let none = ObjectMask(width: 1, height: 1, instances: [0])!
        return try SpaceCleanupLabRun.write(
            run, masks: outcome.segmented.map { $0.mask ?? none }, mesh: mesh, captureDirectory: capture, date: now)
    }

    /// `ai_space_run` in the journal: the run's key numbers (docs/dev/diagnostics.md).
    nonisolated static func logRun(
        _ outcome: SpaceCleanupRunner.Outcome, scan: DiagnosticsValue, people: Bool, totalSeconds: Double, bundle: String?, saved: Bool
    ) {
        let report = outcome.result.report
        func rounded(_ value: Float, _ scale: Double = 1000) -> DiagnosticsValue { .double((Double(value) * scale).rounded() / scale) }
        var fields: Log.Fields = [
            "scan": scan,
            "outcome": .string(report.outcome.rawValue),
            "labels": .string(report.labelSource.rawValue),
            "scene_mesh": .bool(outcome.captureHasSceneMesh),
            "keyframes": .int(outcome.keyframes),
            "with_people": .int(outcome.keyframesWithPeople),
            "failed_keyframes": .int(outcome.failedKeyframes),
            "tri": .int(report.triangles),
            "planes": .int(report.planes.count),
            "snapped": .int(report.snappedVertices),
            "person_tri": .int(report.personTriangles),
            "transient_tri": .int(report.transientTriangles),
            "grown_tri": .int(report.grownTriangles),
            "protected_tri": .int(report.protectedTriangles),
            "holes_filled": .int(report.holesFilled),
            "hole_m2": rounded(report.holeArea),
            "floaters": .int(report.floaters),
            "removed_tri": .int(report.removedTriangles),
            "removed_m2": rounded(report.removedArea),
            "kept_tri": .int(report.keptTriangles),
            "added_tri": .int(report.addedTriangles),
            "people": .bool(people),
            "vision_s": .seconds(outcome.decodeSeconds + outcome.turnSeconds + outcome.peopleSeconds),
            "cleanup_s": .seconds(outcome.cleanupSeconds),
            "total_s": .seconds(totalSeconds),
            "saved": .bool(saved),
        ]
        if let labels = report.labels { fields["label_coverage"] = rounded(labels.coverage) }
        // Flatness on the planes: area-weighted RMS before → after, millimetres.
        let area = report.planes.reduce(Float(0)) { $0 + $1.area }
        if area > 0 {
            let before = report.planes.reduce(Float(0)) { $0 + $1.area * $1.rmsBefore * $1.rmsBefore } / area
            let after = report.planes.reduce(Float(0)) { $0 + $1.area * $1.rmsAfter * $1.rmsAfter } / area
            fields["rms_before_mm"] = rounded(before.squareRoot() * 1000, 10)
            fields["rms_after_mm"] = rounded(after.squareRoot() * 1000, 10)
        }
        for (reason, count) in report.holeSkips where count > 0 { fields["hole_skip_" + reason] = .int(count) }
        if let agreement = outcome.depthAgreement { fields["depth_agreement_mm"] = rounded(agreement * 1000, 10) }
        if let error = outcome.visionError { fields["vision_error"] = .string(Log.redact(error)) }
        if let bundle { fields["bundle"] = .string(bundle) }
        Log.ai.info("ai_space_run", "", fields)
    }

    /// Appended to the source model's pipeline version.
    nonisolated static let pipelineSuffix = "+ai-space"

    nonisolated static func save(_ mesh: TriangleMesh, of item: LibraryScan, source: ModelEntry, library: ScanLibrary) throws -> ModelEntry {
        let title = item.manifest.name
        let data = try USDZWriter.archive(mesh, name: title, baseName: ExportFileName.make(from: title))
        let file = FileManager.default.temporaryDirectory.appending(path: "ai-space-\(UUID().uuidString).usdz")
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
