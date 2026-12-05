import Foundation
import MeshCore
import ScanCore

/// The developer report's files (docs/dev/diagnostics.md): `Lidarka-report-<yyyyMMdd-HHmm>.zip` with
/// `report.json`, `journal/*.jsonl`, `metrickit/*.json` and, only when the person adds one, a scan's
/// `scan/scan.json` (no name) and `scan/capture/…`; and the short text report for a chat. Pure file
/// work, any thread; the journal is flushed by the caller first.
enum DeveloperReport {
    struct Sources: Sendable {
        var journal: URL
        var metricKit: URL
        var limits = DiagnosticsReportPlan.Limits()

        static var device: Sources {
            Sources(journal: DiagnosticsLocation.journal, metricKit: DiagnosticsLocation.metricKit)
        }
    }

    /// What the screen shows before anything is made.
    struct Summary: Equatable, Sendable {
        var journalBytes: Int64 = 0
        var sessions = 0
        var metricKitFiles = 0
    }

    struct Archive: Sendable {
        var url: URL
        var bytes: Int
        var plan: DiagnosticsReportPlan
    }

    /// Sessions the short report reads, newest last.
    static let shortReportSessions = 6

    static func summary(of sources: Sources, fileManager: FileManager = .default) -> Summary {
        let journal = DiagnosticsReportPlan.files(in: sources.journal, pathExtension: "jsonl", fileManager: fileManager)
        let metricKit = DiagnosticsReportPlan.files(in: sources.metricKit, pathExtension: "json", fileManager: fileManager)
        return Summary(
            journalBytes: journal.reduce(0) { $0 + $1.bytes }, sessions: journal.count, metricKitFiles: metricKit.count)
    }

    /// `Lidarka-report-20261206-1412.zip`, in local time.
    static func archiveName(for date: Date, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let day = String(format: "%04d%02d%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        let time = String(format: "%02d%02d", parts.hour ?? 0, parts.minute ?? 0)
        return "Lidarka-report-\(day)-\(time).zip"
    }

    /// Writes the ZIP into `folder` (created). `rawScan` adds that scan's raw data; nil leaves every
    /// scan out. `progress` gets the fraction of bytes zipped.
    static func write(
        sources: Sources, header: [String: DiagnosticsValue], rawScan: ScanBundle?, created: Date, to folder: URL,
        timeZone: TimeZone = .current, fileManager: FileManager = .default, progress: ((Double) -> Void)? = nil
    ) throws -> Archive {
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let journal = DiagnosticsReportPlan.files(in: sources.journal, pathExtension: "jsonl", fileManager: fileManager)
        let metricKit = DiagnosticsReportPlan.files(in: sources.metricKit, pathExtension: "json", fileManager: fileManager)
        let raw = try rawScan.flatMap { try DiagnosticsReportPlan.rawScan(of: $0, fileManager: fileManager) }
        let plan = DiagnosticsReportPlan.make(journal: journal, metricKit: metricKit, rawScan: raw, limits: sources.limits)

        let included = Set(plan.names)
        let sessions = journal
            .filter { included.contains("\(DiagnosticsReportPlan.journalFolder)/\($0.name)") }
            .map { (name: $0.name, records: records(at: $0.url)) }
        let document = DiagnosticsReportDocument(created: created, header: header, journal: sessions, plan: plan)
        let final = plan.withReport(try document.encoded())

        // `ZipFileWriter` copies from files: the in-memory entries (report.json, the scan's manifest)
        // go through a staging folder first.
        let staging = folder.appending(path: "staging-\(UUID().uuidString)", directoryHint: .isDirectory)
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: staging) }
        var entries: [ZipFileWriter.Entry] = []
        for (index, entry) in final.entries.enumerated() {
            switch entry.source {
            case .file(let url):
                entries.append(ZipFileWriter.Entry(name: entry.name, source: url))
            case .data(let data):
                let url = staging.appending(path: "\(index).bin")
                try data.write(to: url)
                entries.append(ZipFileWriter.Entry(name: entry.name, source: url))
            }
        }
        let destination = folder.appending(path: archiveName(for: created, timeZone: timeZone))
        let bytes = try ZipFileWriter.write(entries, to: destination, fileManager: fileManager, progress: progress)
        return Archive(url: destination, bytes: bytes, plan: final)
    }

    /// «Скопіювати короткий звіт»: at most `DiagnosticsShortReport.limit` bytes.
    static func shortReport(
        sources: Sources, header: [String: DiagnosticsValue], created: Date, fileManager: FileManager = .default
    ) -> String {
        let files = DiagnosticsReportPlan.files(in: sources.journal, pathExtension: "jsonl", fileManager: fileManager)
            .suffix(shortReportSessions)
        let journal = files.map { (name: $0.name, records: records(at: $0.url)) }
        return DiagnosticsShortReport.make(header: header, journal: journal, created: created)
    }

    static func records(at url: URL) -> [DiagnosticsRecord] {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return [] }
        return DiagnosticsRecord.records(in: data)
    }
}
