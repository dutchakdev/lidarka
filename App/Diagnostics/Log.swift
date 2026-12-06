import Foundation
import os
import ScanCore

/// The part of the app a record comes from: the `os.Logger` category and the journal's `category`.
enum LogCategory: String, CaseIterable, Sendable {
    case app, capture, quickLidar, objectCapture, fusion, processing, library, storage, export
    case importing = "import"
    case support, viewer
    /// On-device AI tools and their lab (spike S-AI-2).
    case ai
}

/// The app's logging (docs/dev/diagnostics.md): each record goes to the system log (`os.Logger`,
/// subsystem `com.dutchakdev.lidarka`) and, from `info` up, to the on-device journal the developer
/// report carries. Cheap and non-blocking from any thread: the journal is written on its own queue.
///
/// Event names are stable snake_case; fields are flat. Never log personal data: no scan names, file
/// names, paths, images, location or anything the person typed; scans by UUID, errors through
/// `Log.describe(_:)`. Hot loops summarise at 1 Hz at most.
struct Log: Sendable {
    static let subsystem = "com.dutchakdev.lidarka"

    static let app = Log(.app)
    static let capture = Log(.capture)
    static let quickLidar = Log(.quickLidar)
    static let objectCapture = Log(.objectCapture)
    static let fusion = Log(.fusion)
    static let processing = Log(.processing)
    static let library = Log(.library)
    static let storage = Log(.storage)
    static let export = Log(.export)
    static let importing = Log(.importing)
    static let support = Log(.support)
    static let viewer = Log(.viewer)
    static let ai = Log(.ai)

    let category: LogCategory
    private let logger: Logger

    init(_ category: LogCategory) {
        self.category = category
        logger = Logger(subsystem: Self.subsystem, category: category.rawValue)
    }

    typealias Fields = [String: DiagnosticsValue]

    func debug(_ event: String, _ message: String = "", _ fields: Fields = [:]) { log(.debug, event, message, fields) }
    func info(_ event: String, _ message: String = "", _ fields: Fields = [:]) { log(.info, event, message, fields) }
    func notice(_ event: String, _ message: String = "", _ fields: Fields = [:]) { log(.notice, event, message, fields) }
    func warning(_ event: String, _ message: String = "", _ fields: Fields = [:]) { log(.warning, event, message, fields) }
    func error(_ event: String, _ message: String = "", _ fields: Fields = [:]) { log(.error, event, message, fields) }
    func fault(_ event: String, _ message: String = "", _ fields: Fields = [:]) { log(.fault, event, message, fields) }

    /// An error with its description (`error` field), redacted.
    func error(_ event: String, error: any Error, _ fields: Fields = [:]) {
        var fields = fields
        fields["error"] = .string(Self.describe(error))
        log(.error, event, "", fields)
    }

    func log(_ level: DiagnosticsLevel, _ event: String, _ message: String, _ fields: Fields) {
        // Every value is non-personal by construction (see above), so the system log shows it.
        let text = Self.line(event, message, fields)
        switch level {
        case .debug: logger.debug("\(text, privacy: .public)")
        case .info: logger.info("\(text, privacy: .public)")
        case .notice: logger.notice("\(text, privacy: .public)")
        case .warning, .error: logger.error("\(text, privacy: .public)")
        case .fault: logger.fault("\(text, privacy: .public)")
        }
        guard level.isJournaled else { return }
        DiagnosticsSink.shared.append(DiagnosticsRecord(
            time: Date(), uptime: AppUptime.seconds, level: level, category: category.rawValue, event: event,
            message: message, fields: fields))
    }

    /// `event: message · key=value …` for the system log.
    static func line(_ event: String, _ message: String, _ fields: Fields) -> String {
        var text = event
        if !message.isEmpty { text += ": " + message }
        if !fields.isEmpty {
            text += " · " + fields.keys.sorted().map { "\($0)=\(fields[$0]!.text)" }.joined(separator: " ")
        }
        return text
    }

    /// An error for a log field: system errors by domain and code only (their messages carry file
    /// names), the app's own by type and value, redacted.
    static func describe(_ error: any Error) -> String {
        LogRedaction.describe(error)
    }

    /// A free-form message from elsewhere (a failure string), redacted.
    static func redact(_ text: String) -> String {
        LogRedaction.redact(text)
    }
}

/// Seconds since launch on a clock that never jumps (`ContinuousClock`, no boot-time API).
enum AppUptime {
    static let launch = ContinuousClock.now

    static var seconds: Double {
        let elapsed = launch.duration(to: .now)
        return Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) * 1e-18
    }
}

extension DiagnosticsValue {
    /// Megabytes, rounded, for memory and disk fields (`mem_mb`).
    static func megabytes(_ bytes: some BinaryInteger) -> DiagnosticsValue {
        .int(Int(bytes) / 1_000_000)
    }

    static func seconds(_ value: Double) -> DiagnosticsValue {
        .double((value * 1000).rounded() / 1000)
    }
}
