#if DEBUG || LIDARKA_INTERNAL
import Foundation
import FusionCore
import LidarkaAI
import MeshCore
import Observation
import ScanCore
import SwiftUI

/// Spike S-AI-2's lab (docs/spikes/s-ai-2-object-cleanup.md): «Лише об'єкт» on a Quick LiDAR scan
/// from the library, on this device. Vision segments every keyframe, `ObjectCleanup` keeps the
/// object, and the result is saved as a new model version (`<pipeline>+ai-object`); the original
/// stays. The numbers go to the screen for the spike. Internal: English, `Text(verbatim:)`.
@MainActor @Observable
final class ObjectCleanupLabModel {
    private(set) var running: UUID?
    private(set) var progress = (done: 0, total: 0)
    private(set) var reports: [UUID: String] = [:]
    var people = true

    func start(_ item: LibraryScan, library: LibraryModel) async {
        guard running == nil else { return }
        running = item.id
        progress = (0, 0)
        let options = ObjectCleanupRunner.Options(segmenter: .init(people: people))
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
                Text(verbatim: "Vision's foreground instances (and person segmentation) on every keyframe, then the cleanup on the scan's own model. The target is the «Обмежити» box's centre, else where the keyframes look. Saved as a new model version; the original stays.")
                    .font(.footnote)
                Toggle(isOn: $model.people) { Text(verbatim: "Person segmentation") }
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
        let mesh: TriangleMesh
        do {
            mesh = try ModelIOLoader.load(item.bundle.url(of: source))
        } catch {
            return "Could not read \(source.path): \(error)"
        }
        let loaded = clock.now
        let outcome: ObjectCleanupRunner.Outcome
        do {
            outcome = try ObjectCleanupRunner.run(captureDirectory: item.bundle.captureURL, mesh: mesh, options: options, progress: progress)
        } catch {
            return "Failed: \(error)"
        }
        let report = outcome.result.report
        let frames = Double(max(outcome.keyframes, 1))
        func ms(_ seconds: Double) -> String { String(format: "%.0f ms", seconds * 1000) }
        var lines = [
            "\(source.path): \(mesh.triangleCount) triangles, read \(String(format: "%.1f s", seconds(loaded - started)))",
            "\(outcome.keyframes) keyframes (\(outcome.emptyKeyframes) without a salient object), Vision mask \(outcome.visionWidth)×\(outcome.visionHeight)",
            "per keyframe: decode \(ms(outcome.decodeSeconds / frames)), turn \(ms(outcome.vision.turn / frames)), foreground \(ms(outcome.vision.foreground / frames)), people \(ms(outcome.vision.people / frames))",
            "cleanup \(String(format: "%.2f s", outcome.cleanupSeconds)) (votes \(String(format: "%.2f s", report.votingSeconds))); model vs LiDAR \(outcome.depthAgreement.map { String(format: "%.1f mm", $0 * 1000) } ?? "—")",
            "views used \(report.viewsUsed), skipped \(report.viewsSkipped), person target \(report.personViews)",
            "kept \(report.keptTriangles) / \(report.triangles) triangles, \(String(format: "%.3f", report.keptArea)) m² of \(String(format: "%.3f", report.keptArea + report.removedArea)) m²",
            "support plane \(report.supportHeight.map { String(format: "%.3f m", $0) } ?? "none") (\(report.supportRemoved)), pieces −\(report.piecesRemoved), holes +\(report.holesFilled)",
        ]
        guard report.keptTriangles > 0 else {
            lines.append("Nothing kept: not saved.")
            return lines.joined(separator: "\n")
        }
        do {
            let saved = try save(outcome.result.mesh, of: item, source: source, library: library)
            lines.append("saved \(saved.path) in \(String(format: "%.1f s", seconds(clock.now - started))) in all")
        } catch {
            lines.append("Not saved: \(error)")
        }
        return lines.joined(separator: "\n")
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
