import Foundation

/// The four stages a processing run shows (sheet 12; S15): Кадри · Реконструкція · Текстури · Збереження.
public enum ReconstructionStage: Int, CaseIterable, Comparable, Codable, Sendable {
    case frames, reconstruction, textures, saving

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

    /// Maps `PhotogrammetrySession.Output.ProcessingStage` (by its case name) onto the four
    /// stages: pre-processing reads the frames; alignment, point cloud and mesh are the
    /// reconstruction; texture mapping the textures; the final optimisation is saving.
    public init?(sessionStage name: String) {
        switch name {
        case "preProcessing": self = .frames
        case "imageAlignment", "pointCloudGeneration", "meshGeneration": self = .reconstruction
        case "textureMapping": self = .textures
        case "optimization": self = .saving
        default: return nil
        }
    }
}

/// A scan whose manifest says `processing`: waiting for (or in) the on-device queue.
public struct WaitingScan: Equatable, Sendable {
    public var id: UUID
    public var createdAt: Date

    public init(id: UUID, createdAt: Date) {
        self.id = id
        self.createdAt = createdAt
    }
}

/// The processing queue's memory between launches: the FIFO order and what each job's runs did.
/// Manifests stay the source of truth for *what* waits (`status == .processing`); the journal only
/// adds what they don't hold. Losing the journal loses nothing but the order and the counters.
///
/// Stored as JSON in the app's Application Support (`ProcessingJournal.Store`).
public struct ProcessingJournal: Codable, Equatable, Sendable {
    public static let currentVersion = 1
    /// The app died this many times during one job's runs while in the foreground: the job fails
    /// `interrupted` instead of crashing the app on every launch.
    public static let maxForegroundStops = 3
    /// … and this many of those deaths followed a memory warning: `out-of-memory`.
    public static let maxMemoryStops = 2

    public struct Entry: Codable, Equatable, Sendable {
        public var id: UUID
        /// When the queue first saw the scan waiting: the FIFO key.
        public var queuedAt: Date
        /// Runs started (a resume from the checkpoint is a new run).
        public var runs: Int
        /// A run was going when the journal was last written. Still true at the next launch means
        /// the app died during it.
        public var isRunning: Bool
        /// The app was in the foreground at the last write of the running run.
        public var isForeground: Bool
        /// A memory warning arrived during the current run.
        public var sawMemoryWarning: Bool
        /// Deaths during a run in the foreground (crash, jetsam, force quit).
        public var foregroundStops: Int
        /// … of which a memory warning came first.
        public var memoryStops: Int
        /// Runs that failed in the background without background GPU and were resumed instead
        /// (`ProcessingPolicy.isInterruption`).
        public var interruptions: Int
        /// The last stage and overall fraction a run reported (for «відновлено з 42 %»).
        public var lastStage: ReconstructionStage?
        public var lastFraction: Double?
        /// The last run ended with the app's death and this one resumes it.
        public var resumedAfterStop: Bool

        public init(id: UUID, queuedAt: Date) {
            self.id = id
            self.queuedAt = queuedAt
            runs = 0
            isRunning = false
            isForeground = true
            sawMemoryWarning = false
            foregroundStops = 0
            memoryStops = 0
            interruptions = 0
            lastStage = nil
            lastFraction = nil
            resumedAfterStop = false
        }
    }

    /// What the launch-time check decided for a job the app died in.
    public enum LaunchRecovery: Equatable, Sendable {
        /// Start again from the checkpoint; `from` is the last fraction reported.
        case resume(UUID, from: Double?)
        /// Too many deaths: fail the scan with this code (raw data stays).
        case fail(UUID, ProcessingFailureCode)
    }

    public var version: Int
    /// First in, first out; the running job (if any) is first.
    public private(set) var entries: [Entry]

    public init(entries: [Entry] = []) {
        version = Self.currentVersion
        self.entries = entries
    }

    public var order: [UUID] { entries.map(\.id) }
    public var isEmpty: Bool { entries.isEmpty }

    public func entry(_ id: UUID) -> Entry? {
        entries.first { $0.id == id }
    }

    /// 1-based place in the queue, the running job being 1.
    public func position(of id: UUID) -> Int? {
        entries.firstIndex { $0.id == id }.map { $0 + 1 }
    }

    // MARK: The queue

    /// Brings the queue in line with the scans waiting on disk: new ones join the back (among
    /// themselves, the oldest capture first), ones no longer waiting leave. Returns the ids that left.
    @discardableResult
    public mutating func sync(waiting: [WaitingScan], now: Date) -> [UUID] {
        let waitingIDs = Set(waiting.map(\.id))
        let left = entries.filter { !waitingIDs.contains($0.id) }.map(\.id)
        entries.removeAll { !waitingIDs.contains($0.id) }
        let known = Set(entries.map(\.id))
        let newcomers = waiting
            .filter { !known.contains($0.id) }
            .sorted { $0.createdAt != $1.createdAt ? $0.createdAt < $1.createdAt : $0.id.uuidString < $1.id.uuidString }
        entries.append(contentsOf: newcomers.map { Entry(id: $0.id, queuedAt: now) })
        return left
    }

    /// Takes a job out (finished, failed, cancelled or gone).
    public mutating func remove(_ id: UUID) {
        entries.removeAll { $0.id == id }
    }

    // MARK: Runs

    /// A run of `id` starts. Marked running until `runStopped` or `remove`, so a death in between
    /// is seen at the next launch.
    public mutating func runStarted(_ id: UUID, foreground: Bool) {
        update(id) { entry in
            entry.runs += 1
            entry.isRunning = true
            entry.isForeground = foreground
            entry.sawMemoryWarning = false
        }
    }

    /// The run ended without finishing the job (paused, expired, interrupted): it stays queued.
    /// `interrupted`: it failed in the background and counts towards `maxInterruptions`.
    public mutating func runStopped(_ id: UUID, interrupted: Bool = false) {
        update(id) { entry in
            entry.isRunning = false
            entry.resumedAfterStop = false
            if interrupted { entry.interruptions += 1 }
        }
    }

    /// Progress worth keeping across a death.
    public mutating func noteProgress(_ id: UUID, stage: ReconstructionStage, fraction: Double) {
        update(id) { entry in
            entry.lastStage = stage
            entry.lastFraction = min(max(fraction, 0), 1)
        }
    }

    /// The system warned about memory: noted on the running job.
    public mutating func noteMemoryWarning() {
        for index in entries.indices where entries[index].isRunning {
            entries[index].sawMemoryWarning = true
        }
    }

    /// The app moved to the foreground or the background: noted on the running job.
    public mutating func noteForeground(_ foreground: Bool) {
        for index in entries.indices where entries[index].isRunning {
            entries[index].isForeground = foreground
        }
    }

    /// Run once per launch, before any job starts: a job still marked running died with the app.
    /// A death in the foreground counts towards `maxForegroundStops` (and `maxMemoryStops` after a
    /// memory warning); a death in the background does not (the system ends suspended apps).
    /// Failed jobs leave the queue; the caller writes their manifests.
    public mutating func recoverAfterLaunch() -> [LaunchRecovery] {
        var verdicts: [LaunchRecovery] = []
        for index in entries.indices where entries[index].isRunning {
            var entry = entries[index]
            entry.isRunning = false
            entry.resumedAfterStop = true
            if entry.isForeground {
                entry.foregroundStops += 1
                if entry.sawMemoryWarning { entry.memoryStops += 1 }
            }
            entry.sawMemoryWarning = false
            entries[index] = entry
            if entry.memoryStops >= Self.maxMemoryStops {
                verdicts.append(.fail(entry.id, .outOfMemory))
            } else if entry.foregroundStops >= Self.maxForegroundStops {
                verdicts.append(.fail(entry.id, .interrupted))
            } else {
                verdicts.append(.resume(entry.id, from: entry.lastFraction))
            }
        }
        for case .fail(let id, _) in verdicts {
            remove(id)
        }
        return verdicts
    }

    private mutating func update(_ id: UUID, _ change: (inout Entry) -> Void) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        change(&entries[index])
    }
}

// MARK: - Storage

extension ProcessingJournal {
    /// The journal's file. Reads never throw: a missing, damaged or newer journal reads as empty
    /// (the queue rebuilds from the manifests). Writes are atomic.
    public struct Store: Sendable {
        public static let fileName = "journal.json"

        public let url: URL

        public init(url: URL) {
            self.url = url
        }

        /// `<directory>/journal.json`.
        public init(directory: URL) {
            url = directory.appendingPathComponent(Self.fileName)
        }

        public func load() -> ProcessingJournal {
            guard let data = try? Data(contentsOf: url) else { return ProcessingJournal() }
            return ProcessingJournal.decode(data) ?? ProcessingJournal()
        }

        public func save(_ journal: ProcessingJournal, fileManager: FileManager = .default) throws {
            try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try journal.encoded().write(to: url, options: .atomic)
        }
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }

    /// Nil for damaged JSON or a version this build does not know.
    public static func decode(_ data: Data) -> ProcessingJournal? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let journal = try? decoder.decode(ProcessingJournal.self, from: data),
              journal.version >= 1, journal.version <= currentVersion
        else { return nil }
        return journal
    }
}
