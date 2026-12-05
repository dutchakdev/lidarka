import Foundation
import MetricKit
import ScanCore

/// MetricKit's payloads, kept next to the journal for the developer report: diagnostics (crashes,
/// hangs, CPU and disk-write exceptions, slow launches) and the daily metrics, as the JSON MetricKit
/// gives (`metrickit/diagnostic-<UTC>-<id>.json`, `metric-…`). The newest of each kind are kept.
/// Each arrival is logged. The payloads never leave the device unless the person shares a report.
final class MetricKitReceiver: NSObject, MXMetricManagerSubscriber, @unchecked Sendable {
    static let shared = MetricKitReceiver(directory: DiagnosticsLocation.metricKit)

    /// Per kind.
    static let maxFiles = 20
    static let maxBytes: Int64 = 2_500_000

    let directory: URL
    private var isStarted = false
    private let lock = NSLock()

    init(directory: URL) {
        self.directory = directory
    }

    @MainActor
    func start() {
        guard !isStarted else { return }
        isStarted = true
        MXMetricManager.shared.add(self)
    }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for payload in payloads {
            let crashes = payload.crashDiagnostics ?? []
            let hangs = payload.hangDiagnostics ?? []
            var fields: Log.Fields = [
                "crashes": .int(crashes.count),
                "hangs": .int(hangs.count),
                "cpu_exceptions": .int(payload.cpuExceptionDiagnostics?.count ?? 0),
                "disk_write_exceptions": .int(payload.diskWriteExceptionDiagnostics?.count ?? 0),
            ]
            if let crash = crashes.first {
                if let type = crash.exceptionType { fields["exception_type"] = .int(type.intValue) }
                if let signal = crash.signal { fields["signal"] = .int(signal.intValue) }
                fields["crash_version"] = .string(crash.applicationVersion)
            }
            if let hang = hangs.first {
                fields["hang_s"] = .seconds(hang.hangDuration.converted(to: .seconds).value)
            }
            if let file = save(payload.jsonRepresentation(), kind: "diagnostic", end: payload.timeStampEnd) {
                fields["file"] = .string(file)
            }
            if crashes.isEmpty && hangs.isEmpty {
                Log.app.notice("metrickit_diagnostic", "", fields)
            } else {
                Log.app.error("metrickit_diagnostic", "", fields)
            }
        }
        DiagnosticsSink.shared.flush()
    }

    func didReceive(_ payloads: [MXMetricPayload]) {
        for payload in payloads {
            var fields: Log.Fields = [:]
            if let file = save(payload.jsonRepresentation(), kind: "metric", end: payload.timeStampEnd) {
                fields["file"] = .string(file)
            }
            Log.app.info("metrickit_metrics", "", fields)
        }
    }

    /// Writes a payload and drops the oldest of its kind past the caps; the file's name, or nil.
    private func save(_ data: Data, kind: String, end: Date) -> String? {
        lock.lock()
        defer { lock.unlock() }
        let fileManager = FileManager.default
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let name = "\(kind)-\(DiagnosticsTime.compact(end))-\(UUID().uuidString.prefix(8).lowercased()).json"
        guard (try? data.write(to: directory.appending(path: name), options: .atomic)) != nil else { return nil }
        var files = DiagnosticsReportPlan.files(in: directory, pathExtension: "json", fileManager: fileManager)
            .filter { $0.name.hasPrefix(kind + "-") }
        var total = files.reduce(Int64(0)) { $0 + $1.bytes }
        while let oldest = files.first, files.count > Self.maxFiles || (total > Self.maxBytes && files.count > 1) {
            try? fileManager.removeItem(at: oldest.url)
            total -= oldest.bytes
            files.removeFirst()
        }
        return name
    }
}
