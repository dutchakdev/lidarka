import Foundation

/// The on-device journal: one JSONL file per app session (`session-<UTC start>-<id>.jsonl`) in one
/// folder, capped in total. Opening a session drops the oldest sessions until the rest leave room
/// for a full new one; a session that reaches its own cap writes one `journal_full` record and
/// keeps nothing after it. Records wait in memory until `flush()`.
///
/// Not thread-safe: the app drives it from one serial queue (docs/dev/diagnostics.md).
public final class DiagnosticsJournal {
    public struct Limits: Equatable, Sendable {
        /// All sessions together, the current one included.
        public var totalBytes: Int64
        /// One session at most.
        public var sessionBytes: Int64
        /// Sessions kept, the current one included.
        public var maxSessions: Int

        public init(totalBytes: Int64 = 10_000_000, sessionBytes: Int64 = 4_000_000, maxSessions: Int = 40) {
            self.totalBytes = totalBytes
            self.sessionBytes = min(sessionBytes, totalBytes)
            self.maxSessions = max(1, maxSessions)
        }
    }

    /// A session's file in the folder.
    public struct SessionFile: Equatable, Sendable {
        public var url: URL
        public var bytes: Int64
        public var name: String { url.lastPathComponent }
    }

    public static let fileExtension = "jsonl"
    public static let fullEvent = "journal_full"

    /// `session-20261206T143200Z-1a2b3c4d.jsonl`: sorts in start order; the id tells apart two
    /// sessions started in the same second.
    public static func fileName(startedAt: Date, id: UUID) -> String {
        "session-\(DiagnosticsTime.compact(startedAt))-\(id.uuidString.prefix(8).lowercased()).\(fileExtension)"
    }

    /// The sessions in `directory`, oldest first (by name; no file timestamps are read).
    public static func sessions(in directory: URL, fileManager: FileManager = .default) -> [SessionFile] {
        let urls = (try? fileManager.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles])) ?? []
        return urls
            .filter { $0.pathExtension == fileExtension && $0.lastPathComponent.hasPrefix("session-") }
            .map { SessionFile(url: $0, bytes: Int64((try? $0.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)) }
            .sorted { $0.name < $1.name }
    }

    /// Deletes the oldest sessions (never `keeping`) until the others fit in `budget` bytes and
    /// `maxSessions` files. Returns what was deleted.
    @discardableResult
    public static func prune(
        _ directory: URL, keeping: URL? = nil, budget: Int64, maxSessions: Int, fileManager: FileManager = .default
    ) -> [URL] {
        let kept = keeping?.standardizedFileURL.path
        var others = sessions(in: directory, fileManager: fileManager).filter { $0.url.standardizedFileURL.path != kept }
        var total = others.reduce(Int64(0)) { $0 + $1.bytes }
        var removed: [URL] = []
        while let oldest = others.first, total > budget || others.count > maxSessions {
            try? fileManager.removeItem(at: oldest.url)
            removed.append(oldest.url)
            total -= oldest.bytes
            others.removeFirst()
        }
        return removed
    }

    public let url: URL
    public let limits: Limits
    /// Bytes on disk plus bytes waiting.
    public private(set) var bytes: Int64 = 0
    /// The session reached `limits.sessionBytes`: nothing more is kept.
    public private(set) var isFull = false
    private var pending = Data()
    private var handle: FileHandle?
    private let fileManager: FileManager

    /// Opens a new session's file in `directory` (created if needed) after pruning the old ones.
    public init(
        directory: URL, startedAt: Date, id: UUID, limits: Limits = Limits(), fileManager: FileManager = .default
    ) throws {
        self.limits = limits
        self.fileManager = fileManager
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        url = directory.appendingPathComponent(Self.fileName(startedAt: startedAt, id: id))
        Self.prune(
            directory, keeping: url, budget: limits.totalBytes - limits.sessionBytes,
            maxSessions: limits.maxSessions - 1, fileManager: fileManager)
        if !fileManager.fileExists(atPath: url.path) {
            guard fileManager.createFile(atPath: url.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        }
        let handle = try FileHandle(forWritingTo: url)
        bytes = Int64(try handle.seekToEnd())
        self.handle = handle
    }

    public var hasPending: Bool { !pending.isEmpty }

    /// Adds a record to the buffer. Records below `info` are not kept. Past the session's cap one
    /// `journal_full` warning is kept and everything after it is dropped.
    public func append(_ record: DiagnosticsRecord) {
        guard record.level.isJournaled, !isFull else { return }
        var line = Data(record.jsonLine().utf8)
        line.append(0x0A)
        if bytes + Int64(line.count) > limits.sessionBytes {
            isFull = true
            let marker = DiagnosticsRecord(
                time: record.time, uptime: record.uptime, level: .warning, category: "app", event: Self.fullEvent,
                message: "the session's journal reached its cap; later records are dropped",
                fields: ["cap_bytes": .int(Int(limits.sessionBytes))])
            line = Data(marker.jsonLine().utf8)
            line.append(0x0A)
        }
        pending.append(line)
        bytes += Int64(line.count)
    }

    /// Writes the buffer to the file.
    public func flush() throws {
        guard !pending.isEmpty, let handle else { return }
        let data = pending
        pending.removeAll(keepingCapacity: true)
        try handle.write(contentsOf: data)
    }

    public func close() {
        try? flush()
        try? handle?.close()
        handle = nil
    }

    deinit { close() }
}
