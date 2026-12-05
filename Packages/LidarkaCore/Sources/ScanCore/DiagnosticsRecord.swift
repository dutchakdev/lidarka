import Foundation

/// How much a diagnostics record matters. `debug` stays in the system log; the journal keeps
/// `info` and above (docs/dev/diagnostics.md).
public enum DiagnosticsLevel: String, Codable, CaseIterable, Comparable, Sendable {
    case debug, info, notice, warning, error, fault

    private var rank: Int {
        switch self {
        case .debug: 0
        case .info: 1
        case .notice: 2
        case .warning: 3
        case .error: 4
        case .fault: 5
        }
    }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rank < rhs.rank }

    /// Written to the on-device journal.
    public var isJournaled: Bool { self >= .info }

    /// A warning, an error or a fault: the report's timeline and the short report list these.
    public var isProblem: Bool { self >= .warning }
}

/// A field's value: flat, never nested.
public enum DiagnosticsValue: Equatable, Sendable {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)

    /// The value as the short report and the system log print it.
    public var text: String {
        switch self {
        case .string(let value): value
        case .int(let value): String(value)
        case .double(let value): DiagnosticsJSON.number(value)
        case .bool(let value): value ? "true" : "false"
        }
    }

    public var doubleValue: Double? {
        switch self {
        case .int(let value): Double(value)
        case .double(let value): value
        case .string, .bool: nil
        }
    }
}

extension DiagnosticsValue: ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByFloatLiteral,
    ExpressibleByBooleanLiteral
{
    public init(stringLiteral value: String) { self = .string(value) }
    public init(integerLiteral value: Int) { self = .int(value) }
    public init(floatLiteral value: Double) { self = .double(value) }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
}

extension DiagnosticsValue: Codable {
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int.self) {
            self = .int(value)
        } else if let value = try? container.decode(Double.self) {
            self = .double(value)
        } else if container.decodeNil() {
            self = .double(.nan)
        } else {
            self = .string(try container.decode(String.self))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .int(let value): try container.encode(value)
        case .double(let value):
            if value.isFinite { try container.encode((value * 10_000).rounded() / 10_000) } else { try container.encodeNil() }
        case .bool(let value): try container.encode(value)
        }
    }
}

/// One line of the journal (`Library/Logs/journal/session-*.jsonl`): when, how bad, which part of
/// the app, a stable snake_case event name, a short message and flat fields. Never personal data:
/// scans by UUID, no names, paths, images, location or text the person typed.
public struct DiagnosticsRecord: Equatable, Sendable {
    public var time: Date
    /// Seconds since the app launched, on a clock that never jumps.
    public var uptime: Double
    public var level: DiagnosticsLevel
    public var category: String
    public var event: String
    public var message: String
    public var fields: [String: DiagnosticsValue]

    public init(
        time: Date, uptime: Double, level: DiagnosticsLevel, category: String, event: String,
        message: String = "", fields: [String: DiagnosticsValue] = [:]
    ) {
        self.time = time
        self.uptime = uptime
        self.level = level
        self.category = category
        self.event = event
        self.message = message
        self.fields = fields
    }

    /// The JSON line without its newline: keys in a fixed order (`time`, `uptime`, `level`,
    /// `category`, `event`, `message`, `fields`), the fields' keys sorted, numbers to 4 decimals,
    /// non-finite numbers as `null`. `message` and `fields` are left out when empty.
    public func jsonLine() -> String {
        var out = "{\"time\":"
        DiagnosticsJSON.append(string: DiagnosticsTime.iso8601(time), to: &out)
        out += ",\"uptime\":" + DiagnosticsJSON.number(uptime)
        out += ",\"level\":"
        DiagnosticsJSON.append(string: level.rawValue, to: &out)
        out += ",\"category\":"
        DiagnosticsJSON.append(string: category, to: &out)
        out += ",\"event\":"
        DiagnosticsJSON.append(string: event, to: &out)
        if !message.isEmpty {
            out += ",\"message\":"
            DiagnosticsJSON.append(string: message, to: &out)
        }
        if !fields.isEmpty {
            out += ",\"fields\":{"
            for (index, key) in fields.keys.sorted().enumerated() {
                if index > 0 { out += "," }
                DiagnosticsJSON.append(string: key, to: &out)
                out += ":"
                DiagnosticsJSON.append(value: fields[key]!, to: &out)
            }
            out += "}"
        }
        out += "}"
        return out
    }

    /// Reads a journal line back; nil for a broken or foreign line (a crash mid-write cuts the last one).
    public init?(jsonLine: some StringProtocol) {
        guard let data = String(jsonLine).data(using: .utf8),
              let line = try? JSONDecoder().decode(Line.self, from: data),
              let time = DiagnosticsTime.date(fromISO8601: line.time),
              let level = DiagnosticsLevel(rawValue: line.level)
        else { return nil }
        self.init(
            time: time, uptime: line.uptime ?? 0, level: level, category: line.category, event: line.event,
            message: line.message ?? "", fields: line.fields ?? [:])
    }

    private struct Line: Decodable {
        var time: String
        var uptime: Double?
        var level: String
        var category: String
        var event: String
        var message: String?
        var fields: [String: DiagnosticsValue]?
    }

    /// Every readable record of a journal file's contents, in order.
    public static func records(in data: Data) -> [DiagnosticsRecord] {
        String(decoding: data, as: UTF8.self)
            .split(whereSeparator: \.isNewline)
            .compactMap { DiagnosticsRecord(jsonLine: $0) }
    }
}

/// The few bits of JSON the journal writes by hand: deterministic, and cheap enough for the queue.
enum DiagnosticsJSON {
    static func append(string: String, to out: inout String) {
        out.append("\"")
        for scalar in string.unicodeScalars {
            switch scalar {
            case "\"": out.append("\\\"")
            case "\\": out.append("\\\\")
            case "\n": out.append("\\n")
            case "\r": out.append("\\r")
            case "\t": out.append("\\t")
            default:
                if scalar.value < 0x20 || scalar.value == 0x2028 || scalar.value == 0x2029 {
                    out.append("\\u")
                    out.append(DiagnosticsTime.pad(String(scalar.value, radix: 16), 4))
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        out.append("\"")
    }

    static func append(value: DiagnosticsValue, to out: inout String) {
        switch value {
        case .string(let text): append(string: text, to: &out)
        case .int(let integer): out += String(integer)
        case .double(let real): out += number(real)
        case .bool(let flag): out += flag ? "true" : "false"
        }
    }

    /// Four decimals at most; `null` when not finite.
    static func number(_ value: Double) -> String {
        guard value.isFinite else { return "null" }
        let rounded = (value * 10_000).rounded() / 10_000
        return rounded == 0 ? "0" : "\(rounded)"
    }
}

/// UTC timestamps for the journal, written by hand (no formatter, no locale, the same on Linux).
public enum DiagnosticsTime {
    /// `2026-12-06T14:32:00.123Z`.
    public static func iso8601(_ date: Date) -> String {
        let parts = components(date)
        return "\(pad(parts.year, 4))-\(pad(parts.month, 2))-\(pad(parts.day, 2))T"
            + "\(pad(parts.hour, 2)):\(pad(parts.minute, 2)):\(pad(parts.second, 2)).\(pad(parts.millisecond, 3))Z"
    }

    /// `20261206T143200Z`: file names that sort in time order.
    public static func compact(_ date: Date) -> String {
        let parts = components(date)
        return "\(pad(parts.year, 4))\(pad(parts.month, 2))\(pad(parts.day, 2))T"
            + "\(pad(parts.hour, 2))\(pad(parts.minute, 2))\(pad(parts.second, 2))Z"
    }

    /// Reads `iso8601(_:)`'s format back (milliseconds optional).
    public static func date(fromISO8601 text: String) -> Date? {
        let scalars = Array(text.utf8)
        guard scalars.count >= 20, scalars.last == UInt8(ascii: "Z") else { return nil }
        func number(_ range: Range<Int>) -> Int? {
            guard range.upperBound <= scalars.count else { return nil }
            var value = 0
            for byte in scalars[range] {
                guard (48...57).contains(byte) else { return nil }
                value = value * 10 + Int(byte - 48)
            }
            return value
        }
        guard let year = number(0..<4), let month = number(5..<7), let day = number(8..<10),
              let hour = number(11..<13), let minute = number(14..<16), let second = number(17..<19),
              (1...12).contains(month), (1...31).contains(day), hour < 24, minute < 60, second < 61
        else { return nil }
        var millisecond = 0
        if scalars.count == 24, scalars[19] == UInt8(ascii: "."), let ms = number(20..<23) {
            millisecond = ms
        } else if scalars.count != 20 {
            return nil
        }
        let days = daysFromCivil(year: year, month: month, day: day)
        let seconds = Double(days * 86_400 + hour * 3_600 + minute * 60 + second) + Double(millisecond) / 1000
        return Date(timeIntervalSince1970: seconds)
    }

    static func pad(_ value: Int, _ width: Int) -> String {
        pad(String(value), width)
    }

    static func pad(_ text: String, _ width: Int) -> String {
        text.count >= width ? text : String(repeating: "0", count: width - text.count) + text
    }

    private static func components(_ date: Date) -> (year: Int, month: Int, day: Int, hour: Int, minute: Int, second: Int, millisecond: Int) {
        let total = Int((date.timeIntervalSince1970 * 1000).rounded())
        var days = total / 86_400_000
        var inDay = total % 86_400_000
        if inDay < 0 {
            inDay += 86_400_000
            days -= 1
        }
        let (year, month, day) = civil(fromDays: days)
        return (year, month, day, inDay / 3_600_000, inDay / 60_000 % 60, inDay / 1000 % 60, inDay % 1000)
    }

    /// Days since 1970-01-01 → proleptic Gregorian date (H. Hinnant's `civil_from_days`).
    private static func civil(fromDays days: Int) -> (Int, Int, Int) {
        let z = days + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let dayOfEra = z - era * 146_097
        let yearOfEra = (dayOfEra - dayOfEra / 1460 + dayOfEra / 36_524 - dayOfEra / 146_096) / 365
        let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
        let mp = (5 * dayOfYear + 2) / 153
        let day = dayOfYear - (153 * mp + 2) / 5 + 1
        let month = mp < 10 ? mp + 3 : mp - 9
        return (yearOfEra + era * 400 + (month <= 2 ? 1 : 0), month, day)
    }

    private static func daysFromCivil(year: Int, month: Int, day: Int) -> Int {
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yearOfEra = y - era * 400
        let dayOfYear = (153 * (month > 2 ? month - 3 : month + 9) + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        return era * 146_097 + dayOfEra - 719_468
    }
}

/// Keeps personal data and long dumps out of what is logged: paths and file URLs, quoted names
/// (Foundation's “file name” in error messages) and e-mail addresses are replaced, the text is cut
/// to `limit` characters.
public enum LogRedaction {
    public static let limit = 300

    public static func redact(_ text: String, limit: Int = LogRedaction.limit) -> String {
        var result = text
        result.replace(/file:\/\/[^\s"'\)\]\}]+/, with: "<path>")
        result.replace(/\/(?:[^\s"'\)\]\}\/]+\/)+[^\s"'\)\]\}]*/, with: "<path>")
        result.replace(/“[^”]*”/, with: "“…”")
        result.replace(/[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}/, with: "<email>")
        if result.count > limit {
            result = String(result.prefix(limit)) + "…"
        }
        return result
    }

    /// An error for the log: system errors (`NSError`, `CocoaError`, `URLError`, `POSIXError`) only by
    /// domain and code, since their messages carry file names; the app's own errors by type and value,
    /// redacted.
    public static func describe(_ error: any Error) -> String {
        let bridged = error as NSError
        if type(of: error) is NSError.Type || error is CocoaError || error is URLError || error is POSIXError {
            var text = "\(bridged.domain) \(bridged.code)"
            if let underlying = bridged.userInfo[NSUnderlyingErrorKey] as? NSError {
                text += " (underlying \(underlying.domain) \(underlying.code))"
            }
            return text
        }
        return redact("\(type(of: error)).\(String(describing: error))")
    }
}
