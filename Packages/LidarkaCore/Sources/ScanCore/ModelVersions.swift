import Foundation

/// A step a model version took after the reconstruction (or import) that made it, appended to its
/// `pipelineVersion`: `on-device-1+edit`, `quick-lidar-3+ai-object`, `quick-lidar-3+ai-object+edit`.
/// Edits (S17) and AI cleanup («AI-обробка»: an object cut out, a space cleaned) each save a new
/// version; the one they started from stays.
public enum ModelStep: String, CaseIterable, Sendable {
    /// Cropped, cut or scaled in the editor (S17).
    case edit = "+edit"
    /// AI cleanup cut the object out («Вирізати предмет»).
    case aiObject = "+ai-object"
    /// AI cleanup cleaned the space («Очистити простір»).
    case aiSpace = "+ai-space"
}

extension ModelEntry {
    /// Made by the capture, a reconstruction or an import, with no step after it: the scan's own model.
    public var isOriginal: Bool { !pipelineVersion.contains("+") }

    public func has(_ step: ModelStep) -> Bool { pipelineVersion.contains(step.rawValue) }

    /// The pipeline version of a model made from this one by `step`. An edit of an edit stays one
    /// `+edit` (the editor saves the whole chain as one).
    public func pipelineVersion(after step: ModelStep) -> String {
        step == .edit && pipelineVersion.hasSuffix(step.rawValue) ? pipelineVersion : pipelineVersion + step.rawValue
    }
}

/// One model version of a scan, as «Деталі» › «Версії моделі» lists it.
public struct ModelVersion: Equatable, Sendable, Identifiable {
    public enum Kind: Equatable, Sendable {
        /// The capture's, a reconstruction's or an import's.
        case original
        /// Edited in the editor.
        case edited
        /// AI cleanup: the object cut out, or the space cleaned.
        case aiObject
        case aiSpace
    }

    public var entry: ModelEntry
    public var kind: Kind
    /// An AI version edited afterwards.
    public var isEdited: Bool
    public var isCurrent: Bool

    public var id: String { entry.path }

    /// Originals stay: the person deletes the whole scan instead. Every other version can go.
    public var canDelete: Bool { kind != .original }

    public init(entry: ModelEntry, isCurrent: Bool) {
        self.entry = entry
        self.isCurrent = isCurrent
        if entry.has(.aiObject) {
            kind = .aiObject
        } else if entry.has(.aiSpace) {
            kind = .aiSpace
        } else if entry.isOriginal {
            kind = .original
        } else {
            // `+edit`, or a step a newer build added: something changed it after the reconstruction.
            kind = .edited
        }
        isEdited = (kind == .aiObject || kind == .aiSpace) && entry.has(.edit)
    }
}

extension ScanManifest {
    /// The model shown, edited and exported: the one the person chose while its file is there, else
    /// the newest of the best quality on disk (`max` over `on-device` over `preview`).
    public func currentModel(exists: (ModelEntry) -> Bool) -> ModelEntry? {
        if let path = currentModelPath, let chosen = models.first(where: { $0.path == path }), exists(chosen) {
            return chosen
        }
        return models.enumerated()
            .filter { exists($0.element) }
            .max { ($0.element.quality.rank, $0.offset) < ($1.element.quality.rank, $1.offset) }?
            .element
    }

    /// «Повернути оригінал» goes back to this one, and AI cleanup starts from it (its axes are the
    /// capture's): the newest original on disk, since a reprocess makes a newer one.
    public func originalModel(exists: (ModelEntry) -> Bool) -> ModelEntry? {
        models.last { $0.isOriginal && exists($0) }
    }

    /// Every version on disk, oldest first, the current one marked.
    public func versions(exists: (ModelEntry) -> Bool) -> [ModelVersion] {
        let current = currentModel(exists: exists)?.path
        return models.filter(exists).map { ModelVersion(entry: $0, isCurrent: $0.path == current) }
    }
}

/// Why a version change was refused.
public enum ModelVersionError: Error, Equatable, Sendable {
    /// No such model in the scan, or its file is gone.
    case notFound(String)
    /// The scan's own model is not deleted on its own: delete the scan instead.
    case original
}

extension ScanLibrary {
    /// Makes `path` the scan's current model («Зробити поточною»). Refused while the scan is being
    /// captured or processed.
    @discardableResult
    public func setCurrentModel(_ id: UUID, path: String, fileManager: FileManager = .default) throws -> ScanManifest {
        let item = try item(id, fileManager: fileManager)
        guard !item.isBusy else { throw ScanLibraryError.busy(item.manifest.status) }
        guard let entry = item.manifest.models.first(where: { $0.path == path }),
              fileManager.fileExists(atPath: item.bundle.url(of: entry).path)
        else { throw ModelVersionError.notFound(path) }
        var manifest = item.manifest
        manifest.currentModelPath = path
        try item.bundle.write(manifest)
        return manifest
    }

    /// «Повернути оригінал»: the newest original becomes current again. The other versions stay.
    @discardableResult
    public func restoreOriginal(_ id: UUID, fileManager: FileManager = .default) throws -> ModelEntry {
        let item = try item(id, fileManager: fileManager)
        let exists = { (entry: ModelEntry) in fileManager.fileExists(atPath: item.bundle.url(of: entry).path) }
        guard let original = item.manifest.originalModel(exists: exists) else { throw ModelVersionError.notFound("original") }
        try setCurrentModel(id, path: original.path, fileManager: fileManager)
        return original
    }

    /// Deletes one version that is not an original: its file and its entry. When it was the current
    /// one, the choice goes and the newest of the best quality is current again. Returns the bytes freed.
    @discardableResult
    public func deleteModel(_ id: UUID, path: String, fileManager: FileManager = .default) throws -> Int64 {
        let item = try item(id, fileManager: fileManager)
        guard !item.isBusy else { throw ScanLibraryError.busy(item.manifest.status) }
        guard let index = item.manifest.models.firstIndex(where: { $0.path == path }) else { throw ModelVersionError.notFound(path) }
        let entry = item.manifest.models[index]
        guard !entry.isOriginal else { throw ModelVersionError.original }
        let file = item.bundle.url(of: entry)
        // The size alone, through a resource value: `attributesOfItem` also reads timestamps, a
        // required-reason API for the privacy manifest (App/PrivacyInfo.xcprivacy).
        let bytes = Int64((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        var manifest = item.manifest
        manifest.models.remove(at: index)
        if manifest.currentModelPath == path { manifest.currentModelPath = nil }
        // The manifest first: a crash in between leaves an orphan file (`addModel` steps around it),
        // never an entry without its file.
        try item.bundle.write(manifest)
        if fileManager.fileExists(atPath: file.path) { try fileManager.removeItem(at: file) }
        return bytes
    }
}
