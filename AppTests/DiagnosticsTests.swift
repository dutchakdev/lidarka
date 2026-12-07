import Foundation
import FusionCore
import MeshCore
import ScanCore
import Testing
@testable import Lidarka

/// The on-device diagnostics (docs/dev/diagnostics.md): the build's commit, the journal's writer,
/// the developer report's ZIP and the short report, Quick LiDAR's flight recorder.
@Suite("Diagnostics: journal, report, flight recorder", .timeLimit(.minutes(1)))
struct DiagnosticsTests {
    static let created = Date(timeIntervalSince1970: 1_796_566_320)  // 2026-12-06 14:12:00 UTC

    static func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "diagnostics-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func record(_ event: String, _ level: DiagnosticsLevel = .info, at seconds: Double = 0, fields: [String: DiagnosticsValue] = [:]) -> DiagnosticsRecord {
        DiagnosticsRecord(
            time: created.addingTimeInterval(seconds), uptime: seconds, level: level, category: "quickLidar", event: event,
            fields: fields)
    }

    /// A journal folder with two sessions and a MetricKit folder with one diagnostic payload.
    static func sources() throws -> DeveloperReport.Sources {
        let root = try folder()
        let journal = root.appending(path: "journal", directoryHint: .isDirectory)
        let metricKit = root.appending(path: "metrickit", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: journal, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: metricKit, withIntermediateDirectories: true)
        let first = [
            record(DiagnosticsHeader.sessionStartEvent, .notice, fields: [DiagnosticsHeader.version: "0.6.0"]),
            record("ql_tick", at: 1, fields: ["t": 1, "tri": 10]),
            record("ql_summary", .warning, at: 2, fields: ["outcome": "saved", "jumps": 1]),
        ]
        let second = [
            record(DiagnosticsHeader.sessionStartEvent, .notice, at: 100, fields: [DiagnosticsHeader.version: "0.7.0"]),
            record("library_load_failed", .error, at: 101),
        ]
        try Data(first.map { $0.jsonLine() + "\n" }.joined().utf8)
            .write(to: journal.appending(path: "session-20261205T100000Z-0000000a.jsonl"))
        try Data(second.map { $0.jsonLine() + "\n" }.joined().utf8)
            .write(to: journal.appending(path: "session-20261206T100000Z-0000000b.jsonl"))
        try Data(#"{"crashDiagnostics":[]}"#.utf8).write(to: metricKit.appending(path: "diagnostic-20261206T000000Z-1.json"))
        return DeveloperReport.Sources(journal: journal, metricKit: metricKit)
    }

    /// A Quick LiDAR scan with raw data (depth, a keyframe) and a personal name.
    static func scan() throws -> ScanBundle {
        let manifest = ScanManifest.newCapture(
            name: "Кухня у мами", mode: .quickLidar,
            device: CaptureDevice(model: "iPhone19,2", systemVersion: "26.2", tier: .full), at: created)
        let bundle = try ScanBundle.create(in: try folder(), manifest: manifest)
        let lidar = bundle.captureURL.appending(path: "lidar", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: lidar, withIntermediateDirectories: true)
        try Data(count: 64).write(to: lidar.appending(path: "depth.bin"))
        try Data(#"{"version":1}"#.utf8).write(to: lidar.appending(path: "session.json"))
        try Data(count: 16).write(to: bundle.imagesURL.appending(path: "kf-000001.jpg"))
        return bundle
    }

    static func names(in zip: URL) throws -> [String] {
        try ZipReader.entries(in: Data(contentsOf: zip)).map(\.path)
    }

    // MARK: Build identity

    @Test func theCommitIsAShortHexHashOrUnknown() {
        #expect(BuildInfo.commit(from: "abc1234") == "abc1234")
        #expect(BuildInfo.commit(from: " ABC1234DEF ") == "abc1234def")
        #expect(BuildInfo.commit(from: nil) == "unknown")
        #expect(BuildInfo.commit(from: "") == "unknown")
        #expect(BuildInfo.commit(from: "${LK_COMMIT}") == "unknown")
        #expect(BuildInfo.commit(from: "abc12") == "unknown")
        #expect(BuildInfo.commit(from: "notahash") == "unknown")
        #expect(BuildInfo.commit.count >= 7)
    }

    // MARK: The report

    @Test func theArchiveNameIsLocalTime() throws {
        let kyiv = try #require(TimeZone(identifier: "Europe/Kyiv"))
        #expect(DeveloperReport.archiveName(for: Self.created, timeZone: kyiv) == "Lidarka-report-20261206-1612.zip")
        #expect(DeveloperReport.archiveName(for: Self.created, timeZone: .gmt) == "Lidarka-report-20261206-1412.zip")
    }

    @Test func theZipHoldsTheReportTheJournalAndMetricKitButNoScan() throws {
        let sources = try Self.sources()
        let out = try Self.folder()
        let archive = try DeveloperReport.write(
            sources: sources, header: [DiagnosticsHeader.device: "iPhone18,2"], rawScan: nil, created: Self.created,
            to: out, timeZone: .gmt)
        #expect(archive.url.lastPathComponent == "Lidarka-report-20261206-1412.zip")
        #expect(try Self.names(in: archive.url) == [
            "report.json",
            "journal/session-20261205T100000Z-0000000a.jsonl", "journal/session-20261206T100000Z-0000000b.jsonl",
            "metrickit/diagnostic-20261206T000000Z-1.json",
        ])
        #expect(archive.plan.rawScan == nil)
        // Only the ZIP is left behind (the staging folder is gone).
        #expect(try FileManager.default.contentsOfDirectory(atPath: out.path) == [archive.url.lastPathComponent])

        let data = try Data(contentsOf: archive.url)
        let entries = try ZipReader.entries(in: data)
        let report = try JSONDecoder().decode(
            DiagnosticsReportDocument.self, from: ZipReader.contents(of: try #require(entries.first), in: data))
        #expect(report.header[DiagnosticsHeader.device] == "iPhone18,2")
        #expect(report.sessions.map(\.records) == [3, 2])
        #expect(report.sessions.map(\.errors) == [0, 1])
        #expect(report.quickLidar?["outcome"] == "saved")
        #expect(report.metricKit.diagnostics == 1)
        #expect(report.rawScan == nil)
        let journal = try #require(entries.first { $0.path.hasSuffix("0000000b.jsonl") })
        let records = DiagnosticsRecord.records(in: try ZipReader.contents(of: journal, in: data))
        #expect(records.map(\.event) == [DiagnosticsHeader.sessionStartEvent, "library_load_failed"])
    }

    @Test func rawScanDataOnlyWhenAddedAndWithoutTheName() throws {
        let bundle = try Self.scan()
        let archive = try DeveloperReport.write(
            sources: try Self.sources(), header: [:], rawScan: bundle, created: Self.created, to: try Self.folder(),
            timeZone: .gmt)
        let names = try Self.names(in: archive.url)
        #expect(Array(names.suffix(4)) == [
            "scan/scan.json", "scan/capture/lidar/depth.bin", "scan/capture/lidar/session.json", "scan/capture/images/kf-000001.jpg",
        ])
        let data = try Data(contentsOf: archive.url)
        let entries = try ZipReader.entries(in: data)
        let manifest = try ScanManifest.decode(
            from: ZipReader.contents(of: try #require(entries.first { $0.path == "scan/scan.json" }), in: data))
        #expect(manifest.name == "Scan")
        #expect(!String(decoding: data, as: UTF8.self).contains("Кухня"))
        let report = try JSONDecoder().decode(DiagnosticsReportDocument.self, from: ZipReader.contents(of: entries[0], in: data))
        #expect(report.rawScan?.id == manifest.id.uuidString)
        #expect(report.rawScan?.mode == CaptureMode.quickLidar.rawValue)
    }

    @Test func theRawScanCapLeavesFilesOutAndSaysSo() throws {
        var sources = try Self.sources()
        sources.limits.rawScanBytes = 300
        let archive = try DeveloperReport.write(
            sources: sources, header: [:], rawScan: try Self.scan(), created: Self.created, to: try Self.folder(), timeZone: .gmt)
        #expect(archive.plan.skipped.contains("scan/capture/images/kf-000001.jpg") || archive.plan.skipped.contains("scan/capture/lidar/depth.bin"))
        let names = try Self.names(in: archive.url)
        #expect(!archive.plan.skipped.contains { names.contains($0) })
    }

    @Test func theShortReportIsTextUnderTheLimit() throws {
        let sources = try Self.sources()
        let text = DeveloperReport.shortReport(
            sources: sources, header: [DiagnosticsHeader.device: "iPhone18,2", DiagnosticsHeader.commit: "abc1234"], created: Self.created)
        #expect(text.utf8.count <= DiagnosticsShortReport.limit)
        #expect(text.contains("iPhone18,2"))
        #expect(text.contains("abc1234"))
        #expect(text.contains("library_load_failed"))
        #expect(text.contains("ql_summary"))
        let summary = DeveloperReport.summary(of: sources)
        #expect(summary.sessions == 2)
        #expect(summary.metricKitFiles == 1)
        #expect(summary.journalBytes > 0)
    }

    // MARK: The writer

    @Test func theSinkWritesTheHeaderFirstThenWhatWaited() async throws {
        let directory = try Self.folder()
        let sink = DiagnosticsSink()
        let id = UUID()
        sink.append(Self.record("early"))
        sink.append(Self.record("too_quiet", .debug))
        sink.start(directory: directory, id: id, startedAt: Self.created, header: { [DiagnosticsHeader.device: "iPhone18,2"] })
        sink.append(Self.record("later", .warning))
        await sink.flushed()
        let files = DiagnosticsReportPlan.files(in: directory, pathExtension: "jsonl")
        #expect(files.count == 1)
        let records = DiagnosticsRecord.records(in: try Data(contentsOf: try #require(files.first).url))
        #expect(records.map(\.event) == [DiagnosticsHeader.sessionStartEvent, "early", "later"])
        #expect(records.first?.fields[DiagnosticsHeader.session] == .string(id.uuidString))
        #expect(records.first?.fields[DiagnosticsHeader.device] == "iPhone18,2")
    }

    // MARK: Quick LiDAR's flight recorder

    /// The person's own cancel is not a failure: it would bury real ones among the report's errors.
    @Test func aCancelledObjectCaptureIsInfoAndRealFailuresStayErrors() {
        let cancelled = ObjectCaptureFlightRecorder.record(of: .cancelled)
        #expect(cancelled.level == .info)
        #expect(cancelled.event == "oc_cancelled")
        let failures: [CaptureSessionFailure] = [
            .insufficientStorage(requiredBytes: 1), .sensorFailed, .trackingFailed, .directoryNotEmpty, .other("x"),
        ]
        for failure in failures {
            let record = ObjectCaptureFlightRecorder.record(of: failure)
            #expect(record.level == .error, "\(failure)")
            #expect(record.event == "oc_failed", "\(failure)")
        }
    }

    @MainActor
    @Test func aRecordingEndsInOneSummaryInTheJournal() async throws {
        let recorder = QuickLidarFlightRecorder()
        let scan = UUID()
        recorder.recordingStarted(
            scan: scan, detail: .normal, parameters: .default, previewCapacity: 1000, limit: false,
            availableMemory: 2_000_000_000, distance: 1.2)
        var stats = QuickLidarStats()
        stats.blocks = 10
        stats.capacity = 100
        stats.poseJumps = 1
        recorder.sample(
            stats, previewRate: 10, shownTriangles: 990, triangleCapacity: 1000, wantedTriangles: 1500, previewStride: 4,
            isPaused: false)
        // A second sample within the same second is not written.
        recorder.sample(
            stats, previewRate: 10, shownTriangles: 990, triangleCapacity: 1000, wantedTriangles: 1500, isPaused: false)
        recorder.discarded(isRecording: true)
        recorder.discarded(isRecording: true)
        await DiagnosticsSink.shared.flushed()

        // The app under test writes its own journal (AppDiagnostics.start at launch).
        let all = DiagnosticsReportPlan.files(in: DiagnosticsLocation.journal, pathExtension: "jsonl")
            .flatMap { DiagnosticsRecord.records(in: (try? Data(contentsOf: $0.url)) ?? Data()) }
        // Another test may have filled this session's file: then nothing more is written, by design.
        guard !all.contains(where: { $0.event == "journal_full" }) else { return }
        let mine = all.filter { $0.fields["scan"] == .string(scan.uuidString) }
        #expect(mine.map(\.event) == ["ql_record_start", QuickLidarDiagnosticsEvent.summary])
        let summary = try #require(mine.last)
        // At capacity for the one second written, a jump: a warning.
        #expect(summary.level == .warning)
        #expect(summary.fields["outcome"] == "discarded")
        #expect(summary.fields["preview_full_s"] == 1)
        #expect(summary.fields["jumps"] == 1)
        #expect(summary.fields["tri_max"] == 990)
        #expect(summary.fields["tri_wanted_max"] == 1500)
        #expect(summary.fields["tri_stride_max"] == 4)
    }
}
