import Foundation
import ScanCore

/// Where the journal lives: `Library/Logs` (excluded from backup), one folder for the sessions'
/// JSONL files and one for MetricKit's payloads.
enum DiagnosticsLocation {
    static var logs: URL {
        URL.libraryDirectory.appending(path: "Logs", directoryHint: .isDirectory)
    }

    static var journal: URL { logs.appending(path: "journal", directoryHint: .isDirectory) }
    static var metricKit: URL { logs.appending(path: "metrickit", directoryHint: .isDirectory) }

    /// Creates `Library/Logs` and keeps it out of iCloud and Finder backups.
    static func prepare(fileManager: FileManager = .default) {
        var logs = logs
        try? fileManager.createDirectory(at: logs, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? logs.setResourceValues(values)
    }
}

/// The journal's writer: records arrive from any thread and are encoded, buffered and written on one
/// serial utility queue, flushed a second after the first waiting record, at once for a fault, and
/// on `flush()` (the app going to the background). Records logged before `start` wait in memory.
final class DiagnosticsSink: @unchecked Sendable {
    static let shared = DiagnosticsSink()

    static let flushDelay: DispatchTimeInterval = .seconds(1)
    /// Records kept before the session's file is open.
    static let earlyLimit = 500

    let queue = DispatchQueue(label: "Diagnostics journal", qos: .utility)

    // The queue only.
    private var journal: DiagnosticsJournal?
    private var early: [DiagnosticsRecord] = []
    private var flushScheduled = false
    private var failed = false

    /// Opens this session's file in `directory` (pruning old sessions) and writes `header` as its
    /// first record (`session_start`), then whatever was logged before.
    func start(directory: URL, id: UUID, startedAt: Date, limits: DiagnosticsJournal.Limits = .init(), header: @escaping @Sendable () -> Log.Fields) {
        queue.async { [self] in
            guard journal == nil, !failed else { return }
            do {
                journal = try DiagnosticsJournal(directory: directory, startedAt: startedAt, id: id, limits: limits)
            } catch {
                failed = true
                early.removeAll()
                return
            }
            var fields = header()
            fields[DiagnosticsHeader.session] = .string(id.uuidString)
            let start = DiagnosticsRecord(
                time: startedAt, uptime: AppUptime.seconds, level: .notice, category: LogCategory.app.rawValue,
                event: DiagnosticsHeader.sessionStartEvent, fields: fields)
            Log.app.debug(DiagnosticsHeader.sessionStartEvent, "", fields)
            journal?.append(start)
            for record in early { journal?.append(record) }
            early.removeAll()
            flushNow()
        }
    }

    func append(_ record: DiagnosticsRecord) {
        queue.async { [self] in
            guard let journal else {
                if !failed, early.count < Self.earlyLimit { early.append(record) }
                return
            }
            journal.append(record)
            if record.level == .fault {
                flushNow()
            } else if !flushScheduled {
                flushScheduled = true
                queue.asyncAfter(deadline: .now() + Self.flushDelay) { [self] in flushNow() }
            }
        }
    }

    /// Writes what waits, without waiting for it.
    func flush() {
        queue.async { [self] in flushNow() }
    }

    /// Writes what waits and returns when it is on disk (the report reads the files after this).
    func flushed() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async { [self] in
                flushNow()
                continuation.resume()
            }
        }
    }

    private func flushNow() {
        flushScheduled = false
        try? journal?.flush()
    }
}
