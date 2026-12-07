import Foundation

/// The scans on disk: every `<UUID>.scan` folder under one root (`<Documents>/Scans` in the app).
/// Files are the source of truth, so the library holds no state of its own: each call reads the
/// folders again. Calls are synchronous and touch the disk; the app runs them off the main actor.
///
/// A folder that is not a `.scan` bundle is skipped; a bundle whose manifest cannot be read is
/// reported in `LibrarySnapshot.unreadable` and never stops the rest of the list from loading.
public struct ScanLibrary: Sendable {
    /// The longest name kept on rename; longer input is cut.
    public static let maxNameLength = 200

    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    /// The bundle folder of a scan id (it may not exist).
    public func bundle(for id: UUID) -> ScanBundle {
        ScanBundle(root: root.appendingPathComponent(ScanBundle.folderName(for: id), isDirectory: true))
    }

    // MARK: Reading

    /// Every readable scan, newest first, and the bundles that could not be read. Creates the root
    /// folder when it is missing (first launch).
    public func load(fileManager: FileManager = .default) throws -> LibrarySnapshot {
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        var items: [LibraryScan] = []
        var unreadable: [UnreadableScan] = []
        for folder in try bundleFolders(fileManager: fileManager) {
            let bundle = ScanBundle(root: folder)
            do {
                items.append(try Self.item(of: bundle, fileManager: fileManager))
            } catch {
                unreadable.append(UnreadableScan(folder: folder.lastPathComponent, reason: Self.unreadableReason(error)))
            }
        }
        items.sort(by: Self.newestFirst)
        unreadable.sort { $0.folder < $1.folder }
        return LibrarySnapshot(items: items, unreadable: unreadable)
    }

    /// One scan, read fresh from its folder.
    public func item(_ id: UUID, fileManager: FileManager = .default) throws -> LibraryScan {
        try Self.item(of: existingBundle(id, fileManager: fileManager), fileManager: fileManager)
    }

    /// The `.scan` folders directly under the root (hidden files and anything else skipped).
    func bundleFolders(fileManager: FileManager) throws -> [URL] {
        try fileManager.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
        ).filter { url in
            url.pathExtension == ScanBundle.pathExtension
                && (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        }
    }

    static func item(of bundle: ScanBundle, fileManager: FileManager) throws -> LibraryScan {
        let manifest = try bundle.readManifest()
        let onDisk = Set(manifest.models.map(\.path).filter { fileManager.fileExists(atPath: bundle.root.appendingPathComponent($0).path) })
        let exists = { (entry: ModelEntry) in onDisk.contains(entry.path) }
        return LibraryScan(
            bundle: bundle,
            manifest: manifest,
            usage: bundle.usage(fileManager: fileManager),
            frameCount: frameCount(in: bundle, fileManager: fileManager),
            availableModel: manifest.currentModel(exists: exists),
            hasThumbnail: fileManager.fileExists(atPath: bundle.thumbnailURL.path),
            versions: manifest.versions(exists: exists)
        )
    }

    /// A short diagnostic that is the same on every load. An `NSError`'s description is not: on
    /// Apple platforms it carries memory addresses (`NSUnderlyingError=0x…`).
    static func unreadableReason(_ error: any Error) -> String {
        switch error {
        case let error as ScanManifestError: return String(describing: error)
        case let error as ScanBundleError: return String(describing: error)
        case is DecodingError: return "scan.json does not decode"
        case let error as CocoaError where error.code == .fileReadNoSuchFile: return "no scan.json"
        default:
            let error = error as NSError
            return "\(error.domain) \(error.code)"
        }
    }

    /// The frames in `capture/images` (regular, non-hidden files).
    static func frameCount(in bundle: ScanBundle, fileManager: FileManager) -> Int {
        let files = (try? fileManager.contentsOfDirectory(
            at: bundle.imagesURL, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]
        )) ?? []
        return files.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }.count
    }

    static func newestFirst(_ lhs: LibraryScan, _ rhs: LibraryScan) -> Bool {
        if lhs.manifest.createdAt != rhs.manifest.createdAt { return lhs.manifest.createdAt > rhs.manifest.createdAt }
        if lhs.manifest.name != rhs.manifest.name { return lhs.manifest.name < rhs.manifest.name }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    func existingBundle(_ id: UUID, fileManager: FileManager) throws -> ScanBundle {
        let bundle = bundle(for: id)
        guard fileManager.fileExists(atPath: bundle.manifestURL.path) else { throw ScanLibraryError.notFound(id) }
        return bundle
    }

    // MARK: Queries (pure)

    /// The items of one mode (or all) whose name contains `search`, ignoring case and diacritics.
    /// Blank search matches everything. Order is kept.
    public static func filter(_ items: [LibraryScan], by filter: LibraryFilter, search: String) -> [LibraryScan] {
        let query = fold(search.trimmingCharacters(in: .whitespacesAndNewlines))
        return items.filter { item in
            if case .mode(let mode) = filter, item.manifest.mode != mode { return false }
            return query.isEmpty || fold(item.manifest.name).contains(query)
        }
    }

    /// How many scans each mode has; modes without scans are absent.
    public static func counts(_ items: [LibraryScan]) -> [CaptureMode: Int] {
        items.reduce(into: [:]) { $0[$1.manifest.mode, default: 0] += 1 }
    }

    /// Bytes on disk by part, summed over the items.
    public static func totalUsage(_ items: [LibraryScan]) -> ScanUsage {
        items.reduce(.zero) { $0 + $1.usage }
    }

    /// The biggest scans first (ties: newest first).
    public static func largest(_ items: [LibraryScan], limit: Int) -> [LibraryScan] {
        Array(items.sorted { lhs, rhs in
            lhs.usage.total != rhs.usage.total ? lhs.usage.total > rhs.usage.total : newestFirst(lhs, rhs)
        }.prefix(max(limit, 0)))
    }

    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    // MARK: Changes

    /// Renames a scan (the manifest's `name`; the folder keeps its id). Whitespace is trimmed and
    /// line breaks become spaces; a blank name is refused.
    @discardableResult
    public func rename(_ id: UUID, to newName: String, fileManager: FileManager = .default) throws -> ScanManifest {
        let name = newName
            .components(separatedBy: .newlines).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { throw ScanLibraryError.emptyName }
        let bundle = try existingBundle(id, fileManager: fileManager)
        var manifest = try bundle.readManifest()
        manifest.name = String(name.prefix(Self.maxNameLength))
        try bundle.write(manifest)
        return manifest
    }

    /// Deletes a scan: its whole folder, models and raw data included.
    public func delete(_ id: UUID, fileManager: FileManager = .default) throws {
        try fileManager.removeItem(at: existingBundle(id, fileManager: fileManager).root)
    }

    /// Queues a scan for reconstruction again (`status = .processing`; the processing queue picks
    /// it up). Needs the frames, and a scan that is not being captured or processed.
    @discardableResult
    public func markForReprocessing(_ id: UUID, fileManager: FileManager = .default) throws -> ScanManifest {
        let item = try item(id, fileManager: fileManager)
        guard !item.isBusy else { throw ScanLibraryError.busy(item.manifest.status) }
        guard item.frameCount > 0 else { throw ScanLibraryError.noRawData }
        var manifest = item.manifest
        manifest.status = .processing
        manifest.failure = nil
        try item.bundle.write(manifest)
        return manifest
    }
}

/// A scan as the library lists it: its manifest plus what is on disk.
public struct LibraryScan: Identifiable, Equatable, Sendable {
    public var bundle: ScanBundle
    public var manifest: ScanManifest
    public var usage: ScanUsage
    /// Frames in `capture/images`: reprocessing needs them.
    public var frameCount: Int
    /// The current model whose file is on disk: the one the person chose, else the best (`max` over
    /// `on-device` over `preview`, newest wins). `ScanManifest.currentModel(exists:)`.
    public var availableModel: ModelEntry?
    public var hasThumbnail: Bool
    /// Every model version on disk, oldest first, the current one marked (`ModelVersions`).
    public var versions: [ModelVersion]

    public init(
        bundle: ScanBundle, manifest: ScanManifest, usage: ScanUsage, frameCount: Int,
        availableModel: ModelEntry?, hasThumbnail: Bool, versions: [ModelVersion] = []
    ) {
        self.bundle = bundle
        self.manifest = manifest
        self.usage = usage
        self.frameCount = frameCount
        self.availableModel = availableModel
        self.hasThumbnail = hasThumbnail
        self.versions = versions
    }

    public var id: UUID { manifest.id }

    /// Raw capture data is on disk (frames, checkpoint…).
    public var hasRawData: Bool { usage.raw > 0 }

    /// Being captured or processed: not to be changed under the worker's feet.
    public var isBusy: Bool { manifest.status == .capturing || manifest.status == .processing }

    /// The capture was interrupted (the app died) and its frames were kept at the next launch.
    public var wasRecovered: Bool {
        manifest.status == .captured && manifest.failure?.code == ScanFailure.captureInterrupted
    }

    public var canReprocess: Bool { frameCount > 0 && !isBusy }

    /// Raw data can go when a model file stays behind and nothing is working on the scan.
    public var canDeleteRawData: Bool { hasRawData && availableModel != nil && !isBusy }

    /// The file of `availableModel`.
    public var modelURL: URL? { availableModel.map { bundle.url(of: $0) } }
}

/// A `.scan` folder whose manifest could not be read (damaged, newer schema, id mismatch).
public struct UnreadableScan: Equatable, Sendable {
    public var folder: String
    public var reason: String

    public init(folder: String, reason: String) {
        self.folder = folder
        self.reason = reason
    }
}

public struct LibrarySnapshot: Equatable, Sendable {
    /// Newest first.
    public var items: [LibraryScan]
    public var unreadable: [UnreadableScan]

    public init(items: [LibraryScan], unreadable: [UnreadableScan]) {
        self.items = items
        self.unreadable = unreadable
    }
}

/// The library's mode filter (S04 chips: Усі · Об'єкти · Великі · Ділянки · Приміщення).
public enum LibraryFilter: Hashable, Sendable {
    case all
    case mode(CaptureMode)
}

public enum ScanLibraryError: Error, Equatable, Sendable {
    case notFound(UUID)
    case emptyName
    /// The scan is being captured or processed.
    case busy(ScanStatus)
    /// No frames (reprocess) or no raw data (delete raw data).
    case noRawData
    /// No model file on disk: raw data is the only copy and is kept.
    case noModel
}

extension ScanUsage {
    public static let zero = ScanUsage(models: 0, raw: 0, other: 0)

    public static func + (lhs: ScanUsage, rhs: ScanUsage) -> ScanUsage {
        ScanUsage(models: lhs.models + rhs.models, raw: lhs.raw + rhs.raw, other: lhs.other + rhs.other)
    }
}

extension ScanFailure {
    /// The app died during the capture; the frames were kept at the next launch.
    public static let captureInterrupted = "capture-interrupted"
}
