import Foundation
import Testing
@testable import ScanCore

@Suite("Processing journal: FIFO queue")
struct ProcessingQueueTests {
    static let now = Date(timeIntervalSince1970: 1_796_000_000)

    static func waiting(_ id: UUID, createdDaysAgo days: Double) -> WaitingScan {
        WaitingScan(id: id, createdAt: now.addingTimeInterval(-days * 86_400))
    }

    @Test func newcomersJoinTheBackOldestCaptureFirst() {
        let (a, b, c) = (UUID(), UUID(), UUID())
        var journal = ProcessingJournal()
        journal.sync(waiting: [Self.waiting(b, createdDaysAgo: 1), Self.waiting(a, createdDaysAgo: 3)], now: Self.now)
        #expect(journal.order == [a, b])

        // A reprocessed old scan queued later waits behind the ones already queued.
        journal.sync(
            waiting: [Self.waiting(a, createdDaysAgo: 3), Self.waiting(b, createdDaysAgo: 1), Self.waiting(c, createdDaysAgo: 90)],
            now: Self.now.addingTimeInterval(60))
        #expect(journal.order == [a, b, c])
        #expect(journal.position(of: a) == 1)
        #expect(journal.position(of: c) == 3)
        #expect(journal.position(of: UUID()) == nil)
        #expect(journal.entry(c)?.queuedAt == Self.now.addingTimeInterval(60))
    }

    @Test func scansNoLongerWaitingLeave() {
        let (a, b) = (UUID(), UUID())
        var journal = ProcessingJournal()
        journal.sync(waiting: [Self.waiting(a, createdDaysAgo: 2), Self.waiting(b, createdDaysAgo: 1)], now: Self.now)
        let left = journal.sync(waiting: [Self.waiting(b, createdDaysAgo: 1)], now: Self.now)
        #expect(left == [a])
        #expect(journal.order == [b])
        journal.remove(b)
        #expect(journal.isEmpty)
    }

    @Test func aRunIsMarkedUntilItStops() {
        let a = UUID()
        var journal = ProcessingJournal()
        journal.sync(waiting: [Self.waiting(a, createdDaysAgo: 0)], now: Self.now)
        journal.runStarted(a, foreground: true)
        journal.noteProgress(a, stage: .textures, fraction: 1.7)
        #expect(journal.entry(a)?.isRunning == true)
        #expect(journal.entry(a)?.runs == 1)
        #expect(journal.entry(a)?.lastStage == .textures)
        #expect(journal.entry(a)?.lastFraction == 1)

        journal.runStopped(a, interrupted: true)
        #expect(journal.entry(a)?.isRunning == false)
        #expect(journal.entry(a)?.interruptions == 1)
        #expect(journal.recoverAfterLaunch().isEmpty)
    }

    @Test func aDeathInTheForegroundResumesThenFailsInterrupted() {
        let a = UUID()
        var journal = ProcessingJournal()
        journal.sync(waiting: [Self.waiting(a, createdDaysAgo: 0)], now: Self.now)
        for death in 1...ProcessingJournal.maxForegroundStops {
            journal.runStarted(a, foreground: true)
            journal.noteProgress(a, stage: .reconstruction, fraction: 0.42)
            let verdicts = journal.recoverAfterLaunch()
            if death < ProcessingJournal.maxForegroundStops {
                #expect(verdicts == [.resume(a, from: 0.42)])
                #expect(journal.entry(a)?.resumedAfterStop == true)
                #expect(journal.entry(a)?.isRunning == false)
            } else {
                #expect(verdicts == [.fail(a, .interrupted)])
                #expect(journal.entry(a) == nil)
            }
        }
    }

    @Test func deathsAfterMemoryWarningsFailOutOfMemory() {
        let a = UUID()
        var journal = ProcessingJournal()
        journal.sync(waiting: [Self.waiting(a, createdDaysAgo: 0)], now: Self.now)
        journal.runStarted(a, foreground: true)
        journal.noteMemoryWarning()
        #expect(journal.recoverAfterLaunch() == [.resume(a, from: nil)])
        #expect(journal.entry(a)?.memoryStops == 1)

        journal.runStarted(a, foreground: true)
        #expect(journal.entry(a)?.sawMemoryWarning == false)
        journal.noteMemoryWarning()
        #expect(journal.recoverAfterLaunch() == [.fail(a, .outOfMemory)])
    }

    @Test func deathsInTheBackgroundDoNotCount() {
        let a = UUID()
        var journal = ProcessingJournal()
        journal.sync(waiting: [Self.waiting(a, createdDaysAgo: 0)], now: Self.now)
        for _ in 0..<5 {
            journal.runStarted(a, foreground: true)
            journal.noteMemoryWarning()
            journal.noteForeground(false)
            #expect(journal.recoverAfterLaunch() == [.resume(a, from: nil)])
        }
        #expect(journal.entry(a)?.foregroundStops == 0)
        #expect(journal.entry(a)?.memoryStops == 0)
    }

    @Test func storeRoundTripsAndForgivesBadFiles() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("lk-journal-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ProcessingJournal.Store(directory: directory.appendingPathComponent("Processing"))
        #expect(store.load() == ProcessingJournal())

        var journal = ProcessingJournal()
        let a = UUID()
        journal.sync(waiting: [Self.waiting(a, createdDaysAgo: 0)], now: Self.now)
        journal.runStarted(a, foreground: true)
        try store.save(journal)
        #expect(store.load() == journal)

        try Data("{ not json".utf8).write(to: store.url)
        #expect(store.load() == ProcessingJournal())

        var newer = try JSONSerialization.jsonObject(with: journal.encoded()) as? [String: Any] ?? [:]
        newer["version"] = ProcessingJournal.currentVersion + 1
        try JSONSerialization.data(withJSONObject: newer).write(to: store.url)
        #expect(store.load() == ProcessingJournal())
    }
}

@Suite("Reconstruction stages")
struct ReconstructionStageTests {
    @Test(arguments: [
        ("preProcessing", ReconstructionStage.frames),
        ("imageAlignment", .reconstruction),
        ("pointCloudGeneration", .reconstruction),
        ("meshGeneration", .reconstruction),
        ("textureMapping", .textures),
        ("optimization", .saving),
    ])
    func sessionStagesMapOntoTheFour(_ name: String, _ stage: ReconstructionStage) {
        #expect(ReconstructionStage(sessionStage: name) == stage)
    }

    @Test func unknownStagesMapToNothing() {
        #expect(ReconstructionStage(sessionStage: "somethingNew") == nil)
        #expect(ReconstructionStage.allCases.sorted() == [.frames, .reconstruction, .textures, .saving])
    }
}
