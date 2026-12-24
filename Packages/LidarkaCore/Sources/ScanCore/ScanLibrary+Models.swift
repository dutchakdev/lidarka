import Foundation

/// A file to place inside a new or existing scan bundle.
public struct BundleFile: Equatable, Sendable {
    /// Where the file is now. It is moved, not copied: pass a temporary file.
    public var source: URL
    /// Its path inside the bundle, relative (validated like a model path).
    public var path: String

    public init(source: URL, path: String) {
        self.source = source
        self.path = path
    }
}

public enum BundleFileError: Error, Equatable, Sendable {
    /// The manifest names a model file that is not among the files given.
    case missing(String)
}

extension ScanLibrary {
    /// The hidden folder under the root where new scans are assembled before they appear.
    /// Hidden folders are skipped by `load()`, so a half-built scan is never listed.
    var stagingFolder: URL {
        root.appendingPathComponent(".staging", isDirectory: true)
    }

    /// This launch's own part of it: whatever is outside was left by a launch that has ended.
    var stagingRoot: URL {
        stagingFolder.appendingPathComponent(Self.launch, isDirectory: true)
    }

    private static let launch = UUID().uuidString

    /// Adds a finished scan that did not come from a capture (S28 import, the demo): the bundle is
    /// built in a hidden staging folder, files moved in, the manifest written, then the folder is
    /// renamed into place in one step, so a crash never leaves half a scan in the library.
    /// If it fails, what was moved goes back, so it can be tried again.
    /// `files` are moved; their paths must be safe relative paths (e.g. `models/imported.usdz`,
    /// `thumbnail.jpg`). Every model path in the manifest must be among them.
    @discardableResult
    public func addScan(
        _ manifest: ScanManifest, files: [BundleFile], fileManager: FileManager = .default
    ) throws -> ScanBundle {
        try manifest.validate()
        for file in files where !ScanManifest.isSafeRelativePath(file.path) {
            throw ScanManifestError.invalidModelPath(file.path)
        }
        let paths = Set(files.map(\.path))
        if let missing = manifest.models.first(where: { !paths.contains($0.path) }) {
            throw BundleFileError.missing(missing.path)
        }
        let destination = bundle(for: manifest.id)
        guard !fileManager.fileExists(atPath: destination.root.path) else {
            throw ScanBundleError.alreadyExists(destination.root.lastPathComponent)
        }

        try fileManager.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
        let staged = try ScanBundle.create(in: stagingRoot, manifest: manifest, fileManager: fileManager)
        do {
            for file in files {
                let target = staged.root.appendingPathComponent(file.path)
                try fileManager.createDirectory(
                    at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                if fileManager.fileExists(atPath: target.path) { try fileManager.removeItem(at: target) }
                try fileManager.moveItem(at: file.source, to: target)
            }
            try fileManager.moveItem(at: staged.root, to: destination.root)
        } catch {
            for file in files {
                let target = staged.root.appendingPathComponent(file.path)
                if fileManager.fileExists(atPath: target.path) { try? fileManager.moveItem(at: target, to: file.source) }
            }
            try? fileManager.removeItem(at: staged.root)
            throw error
        }
        return destination
    }

    /// Adds a model to an existing scan (S17 «Зберегти як нову версію», AI cleanup): `file` is moved
    /// into `models/` under a free name (`models/<quality>-2.<ext>`…), the entry is appended with that
    /// path (the entry's own `path` is ignored), it becomes the current model and the scan becomes
    /// `ready`. Older models stay. Refused while the scan is being captured or processed.
    @discardableResult
    public func addModel(
        to id: UUID, moving file: URL, entry: ModelEntry, fileManager: FileManager = .default
    ) throws -> ModelEntry {
        let item = try item(id, fileManager: fileManager)
        guard !item.isBusy else { throw ScanLibraryError.busy(item.manifest.status) }
        var manifest = item.manifest
        let bundle = item.bundle

        // A free path: not in the manifest and not on disk (an orphan file from an earlier crash).
        var existing = manifest.models
        var path = bundle.newModelPath(quality: entry.quality, fileExtension: file.pathExtension, existing: existing)
        while fileManager.fileExists(atPath: bundle.root.appendingPathComponent(path).path) {
            existing.append(ModelEntry(path: path, quality: entry.quality, pipelineVersion: "", createdAt: entry.createdAt))
            path = bundle.newModelPath(quality: entry.quality, fileExtension: file.pathExtension, existing: existing)
        }

        var added = entry
        added.path = path
        let target = bundle.root.appendingPathComponent(path)
        try fileManager.createDirectory(at: bundle.modelsURL, withIntermediateDirectories: true)
        try fileManager.moveItem(at: file, to: target)
        manifest.models.append(added)
        manifest.currentModelPath = path
        manifest.status = .ready
        manifest.failure = nil
        do {
            try bundle.write(manifest)
        } catch {
            try? fileManager.removeItem(at: target)
            throw error
        }
        return added
    }
}
