import Foundation

/// The well-known keys of the session header (`session_start`) and of `report.json`'s header.
public enum DiagnosticsHeader {
    public static let version = "app_version"
    public static let build = "build"
    public static let commit = "commit"
    public static let internalBuild = "internal"
    public static let system = "ios"
    public static let device = "device"
    public static let locale = "locale"
    public static let lowPower = "low_power"
    public static let thermal = "thermal"
    public static let freeDisk = "free_disk_bytes"
    public static let memory = "memory_bytes"
    public static let session = "session"
    public static let launch = "launch"

    /// The record that opens every session's journal.
    public static let sessionStartEvent = "session_start"
}

/// The well-known Quick LiDAR records the report summarises (written by the app's flight recorder).
public enum QuickLidarDiagnosticsEvent {
    /// Once a second while recording.
    public static let tick = "ql_tick"
    /// When recording ends (saved, discarded, failed): the capture in one record.
    public static let summary = "ql_summary"
    /// The finalize's stages and triangle counts.
    public static let finalize = "ql_finalize"
    public static let poseJump = "ql_pose_jump"
}

// MARK: - The ZIP's contents

/// What «Поділитися звітом» puts in the ZIP and in what order: `report.json`, the journal
/// (`journal/*.jsonl`), MetricKit's payloads (`metrickit/*.json`) and, only when the person turns it
/// on, one scan's raw capture (`scan/capture/…`) with its manifest, its name removed (`scan/scan.json`).
/// Caps keep the newest journal sessions and payloads; what does not fit is listed in `skipped`.
public struct DiagnosticsReportPlan: Equatable, Sendable {
    public enum Source: Equatable, Sendable {
        case file(URL)
        case data(Data)
    }

    public struct Entry: Equatable, Sendable {
        /// The path inside the ZIP.
        public var name: String
        public var source: Source
        public var bytes: Int64

        public init(name: String, source: Source, bytes: Int64) {
            self.name = name
            self.source = source
            self.bytes = bytes
        }
    }

    /// A file on disk and its size.
    public struct File: Equatable, Sendable {
        public var name: String
        public var url: URL
        public var bytes: Int64

        public init(name: String, url: URL, bytes: Int64) {
            self.name = name
            self.url = url
            self.bytes = bytes
        }
    }

    /// One scan's raw data, as `rawScan(of:)` reads it.
    public struct RawScan: Equatable, Sendable {
        public var id: UUID
        public var mode: CaptureMode
        /// Paths relative to `capture/`, lidar first.
        public var files: [File]
        /// The manifest without the scan's name.
        public var manifest: Data

        public init(id: UUID, mode: CaptureMode, files: [File], manifest: Data) {
            self.id = id
            self.mode = mode
            self.files = files
            self.manifest = manifest
        }

        public var bytes: Int64 { files.reduce(Int64(manifest.count)) { $0 + $1.bytes } }
    }

    public struct Limits: Equatable, Sendable {
        public var journalBytes: Int64
        public var metricKitBytes: Int64
        public var metricKitFiles: Int
        /// Below the ZIP's 4 GiB (no ZIP64).
        public var rawScanBytes: Int64

        public init(
            journalBytes: Int64 = 12_000_000, metricKitBytes: Int64 = 5_000_000, metricKitFiles: Int = 40,
            rawScanBytes: Int64 = 3_500_000_000
        ) {
            self.journalBytes = journalBytes
            self.metricKitBytes = metricKitBytes
            self.metricKitFiles = metricKitFiles
            self.rawScanBytes = rawScanBytes
        }
    }

    public static let reportName = "report.json"
    public static let journalFolder = "journal"
    public static let metricKitFolder = "metrickit"
    public static let scanFolder = "scan"

    /// The scan whose raw data is in the plan, and the bytes taken.
    public struct IncludedScan: Equatable, Sendable {
        public var id: UUID
        public var mode: CaptureMode
        public var bytes: Int64
    }

    public private(set) var entries: [Entry] = []
    /// Left out by a cap, by their names in the ZIP.
    public private(set) var skipped: [String] = []
    public private(set) var rawScan: IncludedScan?

    public var totalBytes: Int64 { entries.reduce(0) { $0 + $1.bytes } }
    public var names: [String] { entries.map(\.name) }

    /// The plan without `report.json` (`withReport(_:)` adds it once the contents are known).
    /// `journal` and `metricKit` are taken newest first (their names sort by time) up to the caps;
    /// `rawScan` is nil unless the person added a scan.
    public static func make(journal: [File], metricKit: [File], rawScan: RawScan?, limits: Limits = Limits()) -> Self {
        var plan = Self()
        plan.add(journal, folder: journalFolder, maxBytes: limits.journalBytes, maxFiles: .max)
        plan.add(metricKit, folder: metricKitFolder, maxBytes: limits.metricKitBytes, maxFiles: limits.metricKitFiles)
        if let rawScan {
            var used = Int64(rawScan.manifest.count)
            plan.entries.append(Entry(
                name: "\(scanFolder)/\(ScanManifest.fileName)", source: .data(rawScan.manifest), bytes: Int64(rawScan.manifest.count)))
            for file in rawScan.files {
                let name = "\(scanFolder)/capture/\(file.name)"
                if used + file.bytes > limits.rawScanBytes {
                    plan.skipped.append(name)
                    continue
                }
                used += file.bytes
                plan.entries.append(Entry(name: name, source: .file(file.url), bytes: file.bytes))
            }
            plan.rawScan = IncludedScan(id: rawScan.id, mode: rawScan.mode, bytes: used)
        }
        return plan
    }

    /// `report.json` first, then the rest.
    public func withReport(_ data: Data) -> Self {
        var plan = self
        plan.entries.removeAll { $0.name == Self.reportName }
        plan.entries.insert(Entry(name: Self.reportName, source: .data(data), bytes: Int64(data.count)), at: 0)
        return plan
    }

    private mutating func add(_ files: [File], folder: String, maxBytes: Int64, maxFiles: Int) {
        var used: Int64 = 0
        var chosen: [Entry] = []
        for file in files.sorted(by: { $0.name > $1.name }) {
            let name = "\(folder)/\(file.name)"
            if chosen.count >= maxFiles || used + file.bytes > maxBytes {
                skipped.append(name)
                continue
            }
            used += file.bytes
            chosen.append(Entry(name: name, source: .file(file.url), bytes: file.bytes))
        }
        entries += chosen.reversed()
    }

    /// The regular files of a folder (not recursive), oldest name first.
    public static func files(in directory: URL, pathExtension: String, fileManager: FileManager = .default) -> [File] {
        let urls = (try? fileManager.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey], options: [.skipsHiddenFiles])) ?? []
        return urls.compactMap { url -> File? in
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard url.pathExtension == pathExtension, values?.isRegularFile == true else { return nil }
            return File(name: url.lastPathComponent, url: url, bytes: Int64(values?.fileSize ?? 0))
        }
        .sorted { $0.name < $1.name }
    }

    /// The AI cleanup lab's runs inside `capture/` (`ObjectCleanupLabRun.folder` in FusionCore).
    public static let aiLabFolder = "ai-lab"

    /// A scan's raw data for the report: everything under `capture/` but Object Capture's checkpoint
    /// (its working state, not data), lidar first, then the AI cleanup lab's runs (`ai-lab/`); the manifest with the name replaced and failure
    /// messages redacted. Nil when the scan has no raw data.
    public static func rawScan(of bundle: ScanBundle, fileManager: FileManager = .default) throws -> RawScan? {
        var manifest = try bundle.readManifest()
        manifest.name = "Scan"
        if var failure = manifest.failure, let message = failure.message {
            failure.message = LogRedaction.redact(message)
            manifest.failure = failure
        }
        let capture = bundle.captureURL.standardizedFileURL
        let checkpoint = bundle.checkpointURL.standardizedFileURL.path
        guard let walker = fileManager.enumerator(
            at: capture, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey], options: [.skipsHiddenFiles])
        else { return nil }
        var files: [File] = []
        let prefix = capture.path.hasSuffix("/") ? capture.path : capture.path + "/"
        for case let url as URL in walker {
            let path = url.standardizedFileURL.path
            if path == checkpoint {
                walker.skipDescendants()
                continue
            }
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard values?.isRegularFile == true, path.hasPrefix(prefix) else { continue }
            files.append(File(name: String(path.dropFirst(prefix.count)), url: url, bytes: Int64(values?.fileSize ?? 0)))
        }
        guard !files.isEmpty else { return nil }
        // The LiDAR first, then the AI cleanup lab's runs (small, and what a lab report is about),
        // then the pictures: under the size cap, the replayable part goes in first.
        func rank(_ name: String) -> Int { name.hasPrefix("lidar/") ? 0 : name.hasPrefix(aiLabFolder + "/") ? 1 : 2 }
        files.sort { lhs, rhs in
            let left = rank(lhs.name), right = rank(rhs.name)
            return left != right ? left < right : lhs.name < rhs.name
        }
        return RawScan(id: manifest.id, mode: manifest.mode, files: files, manifest: try manifest.encoded())
    }
}

// MARK: - report.json

/// `report.json`: the device and build now, the journal's sessions summarised, the last Quick LiDAR
/// capture, MetricKit's counts and the ZIP's contents. `scripts/diag/report.cjs` reads it.
public struct DiagnosticsReportDocument: Codable, Equatable, Sendable {
    public struct Session: Codable, Equatable, Sendable {
        public var file: String
        public var started: String?
        public var records: Int
        public var warnings: Int
        public var errors: Int
        public var faults: Int
        /// The session's own header (`session_start`): the build it ran.
        public var header: [String: DiagnosticsValue]?
    }

    public struct Content: Codable, Equatable, Sendable {
        public var name: String
        public var bytes: Int64
    }

    public struct RawScan: Codable, Equatable, Sendable {
        public var id: String
        public var mode: String
        public var bytes: Int64
    }

    public struct MetricKit: Codable, Equatable, Sendable {
        public var diagnostics: Int
        public var metrics: Int
    }

    public static let formatVersion = 1

    public var format = Self.formatVersion
    public var created: String
    public var header: [String: DiagnosticsValue]
    public var sessions: [Session]
    /// The last capture's `ql_summary` and `ql_finalize` fields.
    public var quickLidar: [String: DiagnosticsValue]?
    public var quickLidarFinalize: [String: DiagnosticsValue]?
    public var metricKit: MetricKit
    public var contents: [Content]
    public var skipped: [String]
    public var rawScan: RawScan?

    /// `journal` holds each session's file name and records, oldest first.
    public init(
        created: Date, header: [String: DiagnosticsValue], journal: [(name: String, records: [DiagnosticsRecord])],
        plan: DiagnosticsReportPlan
    ) {
        self.created = DiagnosticsTime.iso8601(created)
        self.header = header
        sessions = journal.map { session in
            let start = session.records.first { $0.event == DiagnosticsHeader.sessionStartEvent }
            return Session(
                file: session.name,
                started: (start ?? session.records.first).map { DiagnosticsTime.iso8601($0.time) },
                records: session.records.count,
                warnings: session.records.filter { $0.level == .warning }.count,
                errors: session.records.filter { $0.level == .error }.count,
                faults: session.records.filter { $0.level == .fault }.count,
                header: start?.fields)
        }
        let all = journal.flatMap(\.records)
        quickLidar = all.last { $0.event == QuickLidarDiagnosticsEvent.summary }?.fields
        quickLidarFinalize = all.last { $0.event == QuickLidarDiagnosticsEvent.finalize }?.fields
        let names = plan.names
        metricKit = MetricKit(
            diagnostics: names.filter { $0.hasPrefix("\(DiagnosticsReportPlan.metricKitFolder)/diagnostic-") }.count,
            metrics: names.filter { $0.hasPrefix("\(DiagnosticsReportPlan.metricKitFolder)/metric-") }.count)
        contents = plan.entries.map { Content(name: $0.name, bytes: $0.bytes) }
        skipped = plan.skipped
        rawScan = plan.rawScan.map { RawScan(id: $0.id.uuidString, mode: $0.mode.rawValue, bytes: $0.bytes) }
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }
}

// MARK: - The short report

/// «Скопіювати короткий звіт»: plain text for a chat, at most `limit` bytes of UTF-8. The header
/// first, then the last Quick LiDAR capture's summary, then the warnings and errors of the newest
/// sessions, newest session first, as many as fit; a cut is marked.
public enum DiagnosticsShortReport {
    public static let limit = 16_384

    public static func make(
        header: [String: DiagnosticsValue], journal: [(name: String, records: [DiagnosticsRecord])],
        created: Date, limit: Int = DiagnosticsShortReport.limit
    ) -> String {
        var head: [String] = []
        head.append("Lidarka report · \(DiagnosticsTime.iso8601(created))")
        head.append(line(header, keys: [
            (DiagnosticsHeader.version, "app"), (DiagnosticsHeader.build, "build"), (DiagnosticsHeader.commit, "commit"),
            (DiagnosticsHeader.internalBuild, "internal"),
        ]))
        head.append(line(header, keys: [
            (DiagnosticsHeader.device, "device"), (DiagnosticsHeader.system, "iOS"), (DiagnosticsHeader.locale, "locale"),
            (DiagnosticsHeader.thermal, "thermal"), (DiagnosticsHeader.lowPower, "low power"),
        ]))
        var resources: [String] = []
        if let free = header[DiagnosticsHeader.freeDisk]?.doubleValue { resources.append("free \(gigabytes(free))") }
        if let memory = header[DiagnosticsHeader.memory]?.doubleValue { resources.append("memory \(gigabytes(memory))") }
        if !resources.isEmpty { head.append(resources.joined(separator: " · ")) }

        let all = journal.flatMap(\.records)
        if let summary = all.last(where: { $0.event == QuickLidarDiagnosticsEvent.summary }) {
            head.append("")
            head.append("Last Quick LiDAR capture (\(DiagnosticsTime.iso8601(summary.time))):")
            head.append(fieldsLine(summary.fields))
            if let finalize = all.last(where: { $0.event == QuickLidarDiagnosticsEvent.finalize }), finalize.time >= summary.time.addingTimeInterval(-600) {
                head.append("finalize: " + fieldsLine(finalize.fields))
            }
        }

        var text = clip(head.joined(separator: "\n"), to: limit)
        let marker = "\n… (cut: the full journal is in the shared report)"
        let budget = limit - marker.utf8.count
        var cut = false
        var sections: [String] = []
        for session in journal.reversed() {
            let problems = session.records.filter { $0.level.isProblem }
            guard !problems.isEmpty else { continue }
            var section = "\n\nWarnings and errors · \(session.name) (\(problems.count)):"
            var lines: [String] = []
            for record in problems.reversed() {
                let candidate = recordLine(record)
                let size = (text + sections.joined() + section + lines.joined()).utf8.count + candidate.utf8.count + 1
                if size > budget {
                    cut = true
                    break
                }
                lines.append("\n" + candidate)
            }
            if !lines.isEmpty {
                section += lines.reversed().joined()
                sections.append(section)
            }
            if cut { break }
        }
        if sections.isEmpty, !cut, !journal.isEmpty {
            sections.append("\n\nNo warnings or errors in the journal.")
        }
        text += sections.joined()
        if cut { text += marker }
        return clip(text, to: limit)
    }

    /// `+12.345 warning quickLidar ql_pose_jump: message · key=value …`
    static func recordLine(_ record: DiagnosticsRecord) -> String {
        var line = "+\(DiagnosticsJSON.number(record.uptime)) \(record.level.rawValue) \(record.category) \(record.event)"
        if !record.message.isEmpty { line += ": " + record.message }
        if !record.fields.isEmpty { line += " · " + fieldsLine(record.fields) }
        return line
    }

    static func fieldsLine(_ fields: [String: DiagnosticsValue]) -> String {
        fields.keys.sorted().map { "\($0)=\(fields[$0]!.text)" }.joined(separator: " ")
    }

    private static func line(_ header: [String: DiagnosticsValue], keys: [(String, String)]) -> String {
        keys.compactMap { key, label in header[key].map { "\(label) \($0.text)" } }.joined(separator: " · ")
    }

    private static func gigabytes(_ bytes: Double) -> String {
        "\(DiagnosticsJSON.number((bytes / 1e8).rounded() / 10)) GB"
    }

    /// At most `limit` bytes of UTF-8, cut on a character boundary.
    static func clip(_ text: String, to limit: Int) -> String {
        guard text.utf8.count > limit else { return text }
        var result = ""
        var used = 0
        for character in text {
            let size = String(character).utf8.count
            if used + size > limit { break }
            result.append(character)
            used += size
        }
        return result
    }
}
