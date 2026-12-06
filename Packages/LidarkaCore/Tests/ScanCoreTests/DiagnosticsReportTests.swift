import Foundation
import Testing
@testable import ScanCore

private let now = Date(timeIntervalSince1970: 1_796_566_320)  // 2026-12-06T14:12:00Z

private func folder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("report-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func file(_ name: String, bytes: Int, in directory: URL) throws -> DiagnosticsReportPlan.File {
    let url = directory.appendingPathComponent(name)
    try Data(repeating: 0x7B, count: bytes).write(to: url)
    return DiagnosticsReportPlan.File(name: name, url: url, bytes: Int64(bytes))
}

private func record(_ event: String, _ level: DiagnosticsLevel = .info, at uptime: Double = 0, fields: [String: DiagnosticsValue] = [:]) -> DiagnosticsRecord {
    DiagnosticsRecord(
        time: now.addingTimeInterval(uptime), uptime: uptime, level: level, category: "quickLidar", event: event, fields: fields)
}

private let header: [String: DiagnosticsValue] = [
    DiagnosticsHeader.version: "0.6.0", DiagnosticsHeader.build: "202612061200", DiagnosticsHeader.commit: "abc1234",
    DiagnosticsHeader.device: "iPhone19,2", DiagnosticsHeader.system: "26.2", DiagnosticsHeader.locale: "uk_UA",
    DiagnosticsHeader.freeDisk: .int(12_300_000_000), DiagnosticsHeader.memory: .int(8_000_000_000),
    DiagnosticsHeader.internalBuild: true,
]

@Suite("Diagnostics: the report's contents")
struct DiagnosticsReportPlanTests {
    @Test func reportJournalAndMetricKitInOrderWithoutRawData() throws {
        let directory = try folder()
        let journal = [
            try file("session-20261205T100000Z-aaaaaaaa.jsonl", bytes: 100, in: directory),
            try file("session-20261206T100000Z-bbbbbbbb.jsonl", bytes: 200, in: directory),
        ]
        let metricKit = [try file("diagnostic-20261206T090000Z-1.json", bytes: 50, in: directory),
                         try file("metric-20261206T090000Z-1.json", bytes: 70, in: directory)]
        let plan = DiagnosticsReportPlan.make(journal: journal, metricKit: metricKit, rawScan: nil)
            .withReport(Data("{}".utf8))
        #expect(plan.names == [
            "report.json",
            "journal/session-20261205T100000Z-aaaaaaaa.jsonl", "journal/session-20261206T100000Z-bbbbbbbb.jsonl",
            "metrickit/diagnostic-20261206T090000Z-1.json", "metrickit/metric-20261206T090000Z-1.json",
        ])
        #expect(plan.totalBytes == 2 + 100 + 200 + 50 + 70)
        #expect(plan.rawScan == nil)
        #expect(!plan.names.contains { $0.hasPrefix("scan/") })
        #expect(plan.skipped.isEmpty)
    }

    @Test func capsKeepTheNewestFiles() throws {
        let directory = try folder()
        let journal = try (0..<5).map { try file("session-2026120\($0)T000000Z-0000000\($0).jsonl", bytes: 400, in: directory) }
        let metricKit = try (0..<6).map { try file("diagnostic-2026120\($0)T000000Z-\($0).json", bytes: 10, in: directory) }
        let limits = DiagnosticsReportPlan.Limits(journalBytes: 1_000, metricKitBytes: 1_000, metricKitFiles: 3)
        let plan = DiagnosticsReportPlan.make(journal: journal, metricKit: metricKit, rawScan: nil, limits: limits)
        #expect(plan.names == [
            "journal/session-20261203T000000Z-00000003.jsonl", "journal/session-20261204T000000Z-00000004.jsonl",
            "metrickit/diagnostic-20261203T000000Z-3.json", "metrickit/diagnostic-20261204T000000Z-4.json",
            "metrickit/diagnostic-20261205T000000Z-5.json",
        ])
        #expect(plan.skipped.count == 3 + 3)
        #expect(plan.skipped.contains("journal/session-20261200T000000Z-00000000.jsonl"))
    }

    @Test func rawDataOnlyWhenAddedWithANamelessManifest() throws {
        let root = try folder()
        var manifest = ScanManifest.newCapture(
            name: "Кухня у мами", mode: .quickLidar,
            device: CaptureDevice(model: "iPhone19,2", systemVersion: "26.2", tier: .full), at: now)
        manifest.failure = ScanFailure(code: "x", message: "could not write /var/mobile/Containers/a/b.usdz", at: now)
        let bundle = try ScanBundle.create(in: root, manifest: manifest)
        let lidar = bundle.captureURL.appendingPathComponent("lidar", isDirectory: true)
        try FileManager.default.createDirectory(at: lidar, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: bundle.imagesURL, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: bundle.checkpointURL, withIntermediateDirectories: true)
        try Data(count: 30).write(to: lidar.appendingPathComponent("depth.bin"))
        try Data(count: 5).write(to: lidar.appendingPathComponent("session.json"))
        try Data(count: 20).write(to: bundle.imagesURL.appendingPathComponent("kf-000001.jpg"))
        try Data(count: 99).write(to: bundle.checkpointURL.appendingPathComponent("state.bin"))

        let raw = try #require(try DiagnosticsReportPlan.rawScan(of: bundle))
        #expect(raw.files.map(\.name) == ["lidar/depth.bin", "lidar/session.json", "images/kf-000001.jpg"])
        let stored = try ScanManifest.decode(from: raw.manifest)
        #expect(stored.name == "Scan")
        #expect(stored.id == manifest.id)
        #expect(stored.failure?.message?.contains("/var/mobile") == false)

        let without = DiagnosticsReportPlan.make(journal: [], metricKit: [], rawScan: nil)
        #expect(without.entries.isEmpty)
        let with = DiagnosticsReportPlan.make(journal: [], metricKit: [], rawScan: raw)
        #expect(with.names == ["scan/scan.json", "scan/capture/lidar/depth.bin", "scan/capture/lidar/session.json", "scan/capture/images/kf-000001.jpg"])
        #expect(with.rawScan?.id == manifest.id)
        #expect(with.rawScan?.bytes == raw.bytes)
        #expect(with.totalBytes == raw.bytes)

        let capped = DiagnosticsReportPlan.make(
            journal: [], metricKit: [], rawScan: raw, limits: .init(rawScanBytes: Int64(raw.manifest.count) + 32))
        #expect(capped.names == ["scan/scan.json", "scan/capture/lidar/depth.bin"])
        #expect(capped.skipped == ["scan/capture/lidar/session.json", "scan/capture/images/kf-000001.jpg"])
    }

    @Test func theAICleanupLabsRunsComeRightAfterTheLidar() throws {
        // capture/ai-lab/<run>/ (spike S-AI-2): in the report with the raw data, before the pictures,
        // so a capped report still carries what replays the lab.
        let root = try folder()
        let manifest = ScanManifest.newCapture(
            name: "x", mode: .quickLidar, device: CaptureDevice(model: "iPhone18,2", systemVersion: "26.2", tier: .full), at: now)
        let bundle = try ScanBundle.create(in: root, manifest: manifest)
        let lidar = bundle.captureURL.appendingPathComponent("lidar", isDirectory: true)
        let run = bundle.captureURL.appendingPathComponent("ai-lab/20261206T141203Z", isDirectory: true)
        for directory in [lidar, run, bundle.imagesURL] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        try Data(count: 30).write(to: lidar.appendingPathComponent("depth.bin"))
        try Data(count: 50).write(to: bundle.imagesURL.appendingPathComponent("kf-000001.jpg"))
        for (name, bytes) in [("run.json", 4), ("masks.bin", 6), ("mesh.ply", 8)] {
            try Data(count: bytes).write(to: run.appendingPathComponent(name))
        }
        let raw = try #require(try DiagnosticsReportPlan.rawScan(of: bundle))
        #expect(raw.files.map(\.name) == [
            "lidar/depth.bin", "ai-lab/20261206T141203Z/masks.bin", "ai-lab/20261206T141203Z/mesh.ply",
            "ai-lab/20261206T141203Z/run.json", "images/kf-000001.jpg",
        ])
        let capped = DiagnosticsReportPlan.make(
            journal: [], metricKit: [], rawScan: raw, limits: .init(rawScanBytes: Int64(raw.manifest.count) + 30 + 18))
        #expect(capped.names.filter { $0.hasPrefix("scan/capture/ai-lab/") }.count == 3)
        #expect(capped.skipped == ["scan/capture/images/kf-000001.jpg"])
    }

    @Test func aScanWithoutRawDataHasNone() throws {
        let root = try folder()
        let manifest = ScanManifest.newCapture(
            name: "x", mode: .object, device: CaptureDevice(model: "iPhone19,2", systemVersion: "26.2", tier: .full), at: now)
        let bundle = try ScanBundle.create(in: root, manifest: manifest)
        #expect(try DiagnosticsReportPlan.rawScan(of: bundle) == nil)
    }

    @Test func theDocumentSummarisesSessionsAndTheLastCapture() throws {
        let journal: [(name: String, records: [DiagnosticsRecord])] = [
            ("session-a.jsonl", [
                record(DiagnosticsHeader.sessionStartEvent, fields: [DiagnosticsHeader.version: "0.5.0"]),
                record("ql_summary", at: 5, fields: ["seconds": 20]),
                record("x", .error, at: 6),
            ]),
            ("session-b.jsonl", [
                record(DiagnosticsHeader.sessionStartEvent, at: 100, fields: [DiagnosticsHeader.version: "0.6.0"]),
                record("ql_pose_jump", .warning, at: 110),
                record("ql_summary", at: 120, fields: ["seconds": 32, "pose_jumps": 1]),
                record("ql_finalize", at: 121, fields: ["geometry_s": 1.5]),
            ]),
        ]
        let directory = try folder()
        let plan = DiagnosticsReportPlan.make(
            journal: [], metricKit: [try file("diagnostic-1.json", bytes: 3, in: directory), try file("metric-1.json", bytes: 3, in: directory)],
            rawScan: nil)
        let document = DiagnosticsReportDocument(created: now, header: header, journal: journal, plan: plan)
        #expect(document.sessions.map(\.records) == [3, 4])
        #expect(document.sessions.map(\.errors) == [1, 0])
        #expect(document.sessions.map(\.warnings) == [0, 1])
        #expect(document.sessions[1].header?[DiagnosticsHeader.version] == "0.6.0")
        #expect(document.quickLidar?["seconds"] == 32)
        #expect(document.quickLidarFinalize?["geometry_s"] == 1.5)
        #expect(document.metricKit == .init(diagnostics: 1, metrics: 1))
        let decoded = try JSONDecoder().decode(DiagnosticsReportDocument.self, from: document.encoded())
        #expect(decoded == document)
    }
}

@Suite("Diagnostics: the short report")
struct DiagnosticsShortReportTests {
    @Test func headerCaptureAndProblemsFit() {
        let journal: [(name: String, records: [DiagnosticsRecord])] = [
            ("session-b.jsonl", [
                record(DiagnosticsHeader.sessionStartEvent),
                record("ql_pose_jump", .warning, at: 12.5, fields: ["translation_m": 0.42]),
                record("ql_tick", at: 13),
                record("ql_summary", at: 40, fields: ["seconds": 32, "fusion_hz_avg": 28.5]),
                record("ql_finalize", at: 41, fields: ["geometry_s": 1.25]),
            ]),
        ]
        let text = DiagnosticsShortReport.make(header: header, journal: journal, created: now)
        #expect(text.hasPrefix("Lidarka report · 2026-12-06T14:12:00.000Z\napp 0.6.0 · build 202612061200 · commit abc1234 · internal true"))
        #expect(text.contains("device iPhone19,2 · iOS 26.2 · locale uk_UA"))
        #expect(text.contains("free 12.3 GB · memory 8.0 GB") || text.contains("free 12.3 GB · memory 8 GB"))
        #expect(text.contains("fusion_hz_avg=28.5 seconds=32"))
        #expect(text.contains("finalize: geometry_s=1.25"))
        #expect(text.contains("+12.5 warning quickLidar ql_pose_jump · translation_m=0.42"))
        #expect(!text.contains("ql_tick"))
        #expect(!text.contains("cut:"))
    }

    @Test func aLongJournalIsCutToTheLimitKeepingTheNewest() {
        let problems = (0..<2_000).map { record("problem_\($0)", .error, at: Double($0), fields: ["detail": .string(String(repeating: "й", count: 20))]) }
        let journal: [(name: String, records: [DiagnosticsRecord])] = [("session-old.jsonl", problems), ("session-new.jsonl", problems)]
        let text = DiagnosticsShortReport.make(header: header, journal: journal, created: now)
        #expect(text.utf8.count <= DiagnosticsShortReport.limit)
        #expect(text.hasPrefix("Lidarka report"))
        #expect(text.contains("problem_1999"))
        #expect(!text.contains("problem_0 "))
        #expect(!text.contains("session-old.jsonl"))
        #expect(text.hasSuffix("… (cut: the full journal is in the shared report)"))
        let small = DiagnosticsShortReport.make(header: header, journal: journal, created: now, limit: 600)
        #expect(small.utf8.count <= 600)
    }

    @Test func anEmptyJournalSaysSo() {
        let text = DiagnosticsShortReport.make(header: header, journal: [("session-a.jsonl", [record("app_launch")])], created: now)
        #expect(text.hasSuffix("No warnings or errors in the journal."))
    }

    @Test func clippingNeverSplitsACharacter() {
        let clipped = DiagnosticsShortReport.clip(String(repeating: "ї", count: 10), to: 5)
        #expect(clipped == "її")
    }
}
