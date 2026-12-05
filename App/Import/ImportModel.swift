import Foundation
import MeshCore
import Observation
import ScanCore

/// The library's import state (S28): the file being imported with its progress, or what went
/// wrong. One import at a time; the viewer opens when it is done.
@MainActor @Observable
final class ImportModel {
    struct Progress: Equatable {
        var fileName: String
        var summary: ModelImporter.Summary?
        var fraction: Double
    }

    enum Failure: Equatable {
        /// Not a format Lidarka reads (FBX, DAE…).
        case unsupported
        /// A ZIP without a model.
        case noModelInArchive
        /// A valid file with a feature not read yet (Draco compression…).
        case unsupportedFeature(String)
        /// Damaged or empty.
        case unreadable
        /// Copying or saving failed (no space…).
        case failed
    }

    struct Problem: Equatable, Identifiable {
        let id = UUID()
        var fileName: String
        var failure: Failure
    }

    private(set) var progress: Progress?
    var problem: Problem?

    var isBusy: Bool { progress != nil }

    /// Imports `url` (from the document picker or «Відкрити в Lidarka») and returns the new
    /// scan's id, or nil after showing a problem.
    func start(_ url: URL, library: ScanLibrary, device: CaptureDevice) async -> UUID? {
        guard !isBusy else { return nil }
        let fileName = url.lastPathComponent
        problem = nil
        progress = Progress(fileName: fileName, summary: nil, fraction: 0.02)
        defer { progress = nil }
        // The extension only (never the name): which reader ran.
        let ext = String(url.pathExtension.lowercased().filter { $0.isLetter || $0.isNumber }.prefix(8))
        let started = ContinuousClock.now
        Log.importing.info("import_start", "", ["ext": .string(ext)])

        let inbox = FileManager.default.temporaryDirectory.appending(path: "inbox-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: inbox) }
        let local: URL
        do {
            local = try await Task.detached(priority: .userInitiated) { try Self.copy(url, into: inbox) }.value
        } catch {
            Log.importing.error("import_failed", error: error, ["ext": .string(ext), "stage": "copy", "failure": "failed"])
            problem = Problem(fileName: fileName, failure: .failed)
            return nil
        }
        guard ModelFileFormat.detect(local) != nil else {
            Log.importing.warning("import_failed", "", ["ext": .string(ext), "stage": "detect", "failure": "unsupported"])
            problem = Problem(fileName: fileName, failure: .unsupported)
            return nil
        }

        let model = self
        do {
            let id = try await ModelImporter.importModel(
                at: local, displayName: (fileName as NSString).deletingPathExtension, library: library, device: device,
                onStage: { stage in Task { @MainActor in model.progress?.fraction = stage.progress } },
                onSummary: { summary in Task { @MainActor in model.progress?.summary = summary } })
            progress?.fraction = 1
            Log.importing.info("import_done", "", [
                "ext": .string(ext), "scan": .string(id.uuidString),
                "seconds": .seconds(AppUptime.seconds(started.duration(to: .now))),
            ])
            return id
        } catch {
            let failure = Self.failure(for: error)
            Log.importing.error("import_failed", error: error, [
                "ext": .string(ext), "stage": "read", "failure": .string(Self.name(failure)),
            ])
            problem = Problem(fileName: fileName, failure: failure)
            return nil
        }
    }

    /// «Спробуй переглядач»: adds the demo vase.
    func addDemo(name: String, library: ScanLibrary, device: CaptureDevice) async -> UUID? {
        guard !isBusy else { return nil }
        progress = Progress(fileName: name, summary: nil, fraction: 0.3)
        defer { progress = nil }
        do {
            return try await ModelImporter.addDemo(name: name, library: library, device: device)
        } catch {
            Log.importing.error("import_demo_failed", error: error)
            problem = Problem(fileName: name, failure: .failed)
            return nil
        }
    }

    /// The failure's name in the journal.
    nonisolated static func name(_ failure: Failure) -> String {
        switch failure {
        case .unsupported: "unsupported"
        case .noModelInArchive: "no_model_in_archive"
        case .unsupportedFeature(let feature): "unsupported_feature " + String(Log.redact(feature).prefix(60))
        case .unreadable: "unreadable"
        case .failed: "failed"
        }
    }

    nonisolated static func failure(for error: any Error) -> Failure {
        switch error as? ModelLoadError {
        case .unsupportedFormat: .unsupported
        case .noModelInArchive: .noModelInArchive
        case .unsupportedFeature(let feature): .unsupportedFeature(feature)
        case .unreadable, .empty: .unreadable
        case nil: error is ModelReadError ? .unreadable : .failed
        }
    }

    /// A readable local copy: the picked file may be security-scoped (Files, «Відкрити в…») or in
    /// iCloud, so the read is coordinated.
    nonisolated private static func copy(_ url: URL, into folder: URL) throws -> URL {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appending(path: url.lastPathComponent)
        var coordinationError: NSError?
        var copyError: (any Error)?
        NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &coordinationError) { readable in
            do {
                try FileManager.default.copyItem(at: readable, to: destination)
            } catch {
                copyError = error
            }
        }
        if let coordinationError { throw coordinationError }
        if let copyError { throw copyError }
        return destination
    }
}
