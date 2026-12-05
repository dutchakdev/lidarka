import Foundation

/// What «Видалити сирі дані старші за N днів» would delete (S24): computed first, shown in the
/// confirmation with its exact numbers, then executed.
public struct RawCleanupPlan: Equatable, Sendable {
    public struct Entry: Equatable, Sendable {
        public var id: UUID
        public var name: String
        public var bytes: Int64

        public init(id: UUID, name: String, bytes: Int64) {
            self.id = id
            self.name = name
            self.bytes = bytes
        }
    }

    public var olderThanDays: Int
    /// Scans created before this moment qualify.
    public var cutoff: Date
    /// Biggest first.
    public var entries: [Entry]

    public init(olderThanDays: Int, cutoff: Date, entries: [Entry]) {
        self.olderThanDays = olderThanDays
        self.cutoff = cutoff
        self.entries = entries
    }

    public var count: Int { entries.count }
    public var bytes: Int64 { entries.reduce(0) { $0 + $1.bytes } }
    public var isEmpty: Bool { entries.isEmpty }
}

/// What a raw-data cleanup did.
public struct RawCleanupResult: Equatable, Sendable {
    /// Bytes measured just before each deletion.
    public var freedBytes: Int64
    public var deleted: [UUID]
    /// In the plan but no longer eligible (changed since), gone, or failed to delete.
    public var skipped: [UUID]

    public init(freedBytes: Int64, deleted: [UUID], skipped: [UUID]) {
        self.freedBytes = freedBytes
        self.deleted = deleted
        self.skipped = skipped
    }
}

extension ScanLibrary {
    /// The dry run: scans older than `days` whose raw data can go (a model file stays, nothing is
    /// working on them), with the bytes each would free.
    public static func rawCleanupPlan(for items: [LibraryScan], olderThanDays days: Int, now: Date) -> RawCleanupPlan {
        let cutoff = now.addingTimeInterval(-Double(max(days, 0)) * 86_400)
        let entries = items
            .filter { $0.canDeleteRawData && $0.manifest.createdAt < cutoff }
            .map { RawCleanupPlan.Entry(id: $0.id, name: $0.manifest.name, bytes: $0.usage.raw) }
            .sorted { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.id.uuidString < $1.id.uuidString }
        return RawCleanupPlan(olderThanDays: days, cutoff: cutoff, entries: entries)
    }

    /// The dry run, from the disk.
    public func rawCleanupPlan(olderThanDays days: Int, now: Date = Date(), fileManager: FileManager = .default) throws -> RawCleanupPlan {
        Self.rawCleanupPlan(for: try load(fileManager: fileManager).items, olderThanDays: days, now: now)
    }

    /// Deletes the raw data of the plan's scans. Each scan is checked again first (still older
    /// than the cutoff, a model file still there, not busy); one that changed is skipped.
    public func deleteRawData(_ plan: RawCleanupPlan, fileManager: FileManager = .default) -> RawCleanupResult {
        var result = RawCleanupResult(freedBytes: 0, deleted: [], skipped: [])
        for entry in plan.entries {
            guard let item = try? item(entry.id, fileManager: fileManager),
                  item.canDeleteRawData, item.manifest.createdAt < plan.cutoff,
                  let freed = try? Self.removeRawData(of: item, fileManager: fileManager)
            else {
                result.skipped.append(entry.id)
                continue
            }
            result.freedBytes += freed
            result.deleted.append(entry.id)
        }
        return result
    }

    /// Deletes one scan's raw data (S05 «Видалити сирі дані»). Refused when it is the only copy
    /// (no model file) or the scan is busy. Returns the bytes freed.
    @discardableResult
    public func deleteRawData(of id: UUID, fileManager: FileManager = .default) throws -> Int64 {
        let item = try item(id, fileManager: fileManager)
        guard !item.isBusy else { throw ScanLibraryError.busy(item.manifest.status) }
        guard item.hasRawData else { throw ScanLibraryError.noRawData }
        guard item.availableModel != nil else { throw ScanLibraryError.noModel }
        return try Self.removeRawData(of: item, fileManager: fileManager)
    }

    static func removeRawData(of item: LibraryScan, fileManager: FileManager) throws -> Int64 {
        let bytes = ScanBundle.bytes(under: item.bundle.captureURL, fileManager: fileManager)
        try fileManager.removeItem(at: item.bundle.captureURL)
        return bytes
    }

    // MARK: Any folder (the app's cache)

    /// Bytes of the regular files under a folder; 0 when it does not exist.
    public static func bytes(under url: URL, fileManager: FileManager = .default) -> Int64 {
        ScanBundle.bytes(under: url, fileManager: fileManager)
    }

    /// Deletes everything inside a folder, keeping the folder. Items that cannot be deleted are
    /// left alone. Returns the bytes freed.
    @discardableResult
    public static func removeContents(of directory: URL, fileManager: FileManager = .default) -> Int64 {
        let children = (try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        var freed: Int64 = 0
        for child in children {
            let size = bytes(of: child, fileManager: fileManager)
            if (try? fileManager.removeItem(at: child)) != nil {
                freed += size
            }
        }
        return freed
    }

    static func bytes(of url: URL, fileManager: FileManager) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
        if values?.isDirectory == true { return ScanBundle.bytes(under: url, fileManager: fileManager) }
        return Int64(values?.fileSize ?? 0)
    }
}
