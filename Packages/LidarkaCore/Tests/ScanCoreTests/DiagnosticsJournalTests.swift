import Foundation
import Testing
@testable import ScanCore

private func temporaryFolder(_ name: String = "journal") throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("diagnostics-\(UUID().uuidString)", isDirectory: true)
        .appendingPathComponent(name, isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private let epoch = Date(timeIntervalSince1970: 1_796_566_320.123)  // 2026-12-06T14:12:00.123Z

private func record(
    _ event: String, level: DiagnosticsLevel = .info, at offset: Double = 0, message: String = "",
    fields: [String: DiagnosticsValue] = [:]
) -> DiagnosticsRecord {
    DiagnosticsRecord(
        time: epoch.addingTimeInterval(offset), uptime: offset, level: level, category: "quickLidar", event: event,
        message: message, fields: fields)
}

@Suite("Diagnostics: journal records")
struct DiagnosticsRecordTests {
    @Test func aRecordIsOneStableJSONLine() {
        let line = record(
            "ql_tick", at: 1.25, message: "say \"hi\"\nback\\slash\u{1}",
            fields: ["fuse_hz": 29.87654, "blocks": 1200, "tracking": "limited", "paused": false, "nan": .double(.nan)]
        ).jsonLine()
        #expect(line == #"{"time":"2026-12-06T14:12:01.373Z","uptime":1.25,"level":"info","category":"quickLidar","#
            + #""event":"ql_tick","message":"say \"hi\"\nback\\slash\u0001","#
            + #""fields":{"blocks":1200,"fuse_hz":29.8765,"nan":null,"paused":false,"tracking":"limited"}}"#)
        #expect(!line.contains("\n"))
    }

    @Test func emptyMessageAndFieldsAreLeftOut() {
        #expect(record("app_launch", at: 0).jsonLine()
            == #"{"time":"2026-12-06T14:12:00.123Z","uptime":0,"level":"info","category":"quickLidar","event":"app_launch"}"#)
    }

    @Test func aLineReadsBack() throws {
        let original = record(
            "ql_pose_jump", level: .warning, at: 12.5, message: "über ✓",
            fields: ["translation_m": 0.42, "frames": 12, "reason": "relocalizing", "paused": true])
        let decoded = try #require(DiagnosticsRecord(jsonLine: original.jsonLine()))
        #expect(decoded.jsonLine() == original.jsonLine())
        #expect(decoded.fields == original.fields)
        #expect(decoded.message == original.message)
        #expect(decoded.level == .warning)
        #expect(DiagnosticsRecord(jsonLine: "{\"time\":\"broken") == nil)
        #expect(DiagnosticsRecord(jsonLine: "{\"time\":\"2026-12-06T14:12:00Z\",\"level\":\"loud\",\"category\":\"a\",\"event\":\"b\"}") == nil)
    }

    @Test func journalDataSkipsACutLastLine() {
        let lines = record("a").jsonLine() + "\n" + record("b", at: 1).jsonLine() + "\n" + "{\"time\":\"2026-12-"
        let records = DiagnosticsRecord.records(in: Data(lines.utf8))
        #expect(records.map(\.event) == ["a", "b"])
    }

    @Test func timestampsAreUTCWithMilliseconds() {
        #expect(DiagnosticsTime.iso8601(Date(timeIntervalSince1970: 0)) == "1970-01-01T00:00:00.000Z")
        #expect(DiagnosticsTime.iso8601(Date(timeIntervalSince1970: 951_782_400.5)) == "2000-02-29T00:00:00.500Z")
        #expect(DiagnosticsTime.iso8601(Date(timeIntervalSince1970: -1)) == "1969-12-31T23:59:59.000Z")
        #expect(DiagnosticsTime.compact(epoch) == "20261206T141200Z")
        for seconds in [0.0, 951_782_400.5, 1_796_566_320.123, 4_102_444_799.999] {
            let date = Date(timeIntervalSince1970: seconds)
            let parsed = DiagnosticsTime.date(fromISO8601: DiagnosticsTime.iso8601(date))
            #expect(abs((parsed?.timeIntervalSince1970 ?? 0) - seconds) < 0.001)
        }
        #expect(DiagnosticsTime.date(fromISO8601: "2026-13-01T00:00:00Z") == nil)
        #expect(DiagnosticsTime.date(fromISO8601: "2026-12-06T14:12:00Z") != nil)
    }

    @Test func levelsOrderAndJournalFromInfo() {
        #expect(DiagnosticsLevel.allCases.sorted() == [.debug, .info, .notice, .warning, .error, .fault])
        #expect(!DiagnosticsLevel.debug.isJournaled)
        #expect(DiagnosticsLevel.info.isJournaled)
        #expect(!DiagnosticsLevel.notice.isProblem)
        #expect(DiagnosticsLevel.warning.isProblem)
    }

    @Test func redactionRemovesPathsNamesAndEmails() {
        let text = "Error Domain=NSCocoaErrorDomain Code=4 \"The file “Моя кімната.obj” doesn’t exist.\" "
            + "UserInfo={NSFilePath=/var/mobile/Containers/Data/Application/ABC/Documents/x.obj, "
            + "NSURL=file:///private/var/mobile/tmp/y.usdz} mail me@example.com"
        let redacted = LogRedaction.redact(text)
        #expect(!redacted.contains("Моя кімната"))
        #expect(!redacted.contains("/var/mobile"))
        #expect(!redacted.contains("example.com"))
        #expect(redacted.contains("NSCocoaErrorDomain"))
        #expect(redacted.contains("<path>"))
        #expect(LogRedaction.redact(String(repeating: "a", count: 500)).count == LogRedaction.limit + 1)
    }

    enum SampleError: Error { case unwritable(String) }

    @Test func errorsAreDescribedWithoutTheirMessages() {
        let cocoa = NSError(domain: NSCocoaErrorDomain, code: 4, userInfo: [NSFilePathErrorKey: "/var/mobile/secret.obj"])
        #expect(LogRedaction.describe(cocoa) == "NSCocoaErrorDomain 4")
        #expect(LogRedaction.describe(CocoaError(.fileNoSuchFile)) == "NSCocoaErrorDomain 4")
        let own = LogRedaction.describe(SampleError.unwritable("/private/var/mobile/a/b.usdz"))
        #expect(own.hasPrefix("SampleError."))
        #expect(own.contains("unwritable"))
        #expect(!own.contains("b.usdz"))
    }
}

@Suite("Diagnostics: the session journal and its caps")
struct DiagnosticsJournalTests {
    @Test func sessionFilesSortInStartOrder() {
        let id = UUID(uuidString: "1A2B3C4D-0000-0000-0000-000000000000")!
        #expect(DiagnosticsJournal.fileName(startedAt: epoch, id: id) == "session-20261206T141200Z-1a2b3c4d.jsonl")
        let earlier = DiagnosticsJournal.fileName(startedAt: epoch.addingTimeInterval(-3600), id: UUID())
        #expect(earlier < DiagnosticsJournal.fileName(startedAt: epoch, id: UUID()))
    }

    @Test func recordsWaitForFlushAndOnlyInfoAndAboveAreKept() throws {
        let folder = try temporaryFolder()
        let journal = try DiagnosticsJournal(directory: folder, startedAt: epoch, id: UUID())
        journal.append(record("debug_only", level: .debug))
        journal.append(record("one"))
        journal.append(record("two", level: .error, at: 1))
        #expect(journal.hasPending)
        #expect(try Data(contentsOf: journal.url).isEmpty)
        try journal.flush()
        #expect(!journal.hasPending)
        let records = DiagnosticsRecord.records(in: try Data(contentsOf: journal.url))
        #expect(records.map(\.event) == ["one", "two"])
        #expect(journal.bytes == Int64(try Data(contentsOf: journal.url).count))
    }

    @Test func aNewSessionDropsTheOldestUntilAFullSessionFits() throws {
        let folder = try temporaryFolder()
        // Five old sessions of 3 KB; total cap 10 KB, session cap 4 KB → the old ones may keep 6 KB.
        for hour in 0..<5 {
            let name = DiagnosticsJournal.fileName(startedAt: epoch.addingTimeInterval(Double(hour - 10) * 3600), id: UUID())
            try Data(repeating: 0x41, count: 3_000).write(to: folder.appendingPathComponent(name))
        }
        try Data("keep".utf8).write(to: folder.appendingPathComponent("notes.txt"))
        let limits = DiagnosticsJournal.Limits(totalBytes: 10_000, sessionBytes: 4_000, maxSessions: 40)
        let journal = try DiagnosticsJournal(directory: folder, startedAt: epoch, id: UUID(), limits: limits)
        let sessions = DiagnosticsJournal.sessions(in: folder)
        #expect(sessions.count == 3)  // the two newest old ones + the new one
        #expect(sessions.last?.url.lastPathComponent == journal.url.lastPathComponent)
        #expect(sessions.dropLast().reduce(0) { $0 + $1.bytes } <= 6_000)
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("notes.txt").path))
    }

    @Test func theSessionCountIsCappedToo() throws {
        let folder = try temporaryFolder()
        for minute in 0..<6 {
            let name = DiagnosticsJournal.fileName(startedAt: epoch.addingTimeInterval(Double(minute - 60) * 60), id: UUID())
            try Data("x".utf8).write(to: folder.appendingPathComponent(name))
        }
        let limits = DiagnosticsJournal.Limits(totalBytes: 10_000_000, sessionBytes: 4_000_000, maxSessions: 4)
        _ = try DiagnosticsJournal(directory: folder, startedAt: epoch, id: UUID(), limits: limits)
        #expect(DiagnosticsJournal.sessions(in: folder).count == 4)
    }

    @Test func aFullSessionKeepsOneMarkerAndDropsTheRest() throws {
        let folder = try temporaryFolder()
        let limits = DiagnosticsJournal.Limits(totalBytes: 10_000, sessionBytes: 2_000, maxSessions: 10)
        let journal = try DiagnosticsJournal(directory: folder, startedAt: epoch, id: UUID(), limits: limits)
        for i in 0..<100 {
            journal.append(record("ql_tick", at: Double(i), fields: ["frames": .int(i), "padding": .string(String(repeating: "x", count: 40))]))
        }
        try journal.flush()
        #expect(journal.isFull)
        let data = try Data(contentsOf: journal.url)
        #expect(data.count <= 2_000 + 400)
        let records = DiagnosticsRecord.records(in: data)
        #expect(records.last?.event == DiagnosticsJournal.fullEvent)
        #expect(records.last?.level == .warning)
        #expect(records.filter { $0.event == DiagnosticsJournal.fullEvent }.count == 1)
        journal.append(record("after", level: .fault))
        try journal.flush()
        #expect(try Data(contentsOf: journal.url) == data)
    }

    @Test func reopeningAppendsToTheSameFile() throws {
        let folder = try temporaryFolder()
        let id = UUID()
        var journal: DiagnosticsJournal? = try DiagnosticsJournal(directory: folder, startedAt: epoch, id: id)
        journal?.append(record("one"))
        journal?.close()
        journal = try DiagnosticsJournal(directory: folder, startedAt: epoch, id: id)
        journal?.append(record("two"))
        try journal?.flush()
        let url = try #require(journal?.url)
        #expect(DiagnosticsRecord.records(in: try Data(contentsOf: url)).map(\.event) == ["one", "two"])
    }
}
