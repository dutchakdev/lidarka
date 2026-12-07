import Foundation
import LidarkaUI
import ScanCore
import Testing
@testable import Lidarka

/// The library screen's model over a seeded library on disk (`SampleLibrary`).
@MainActor
@Suite("Library model", .timeLimit(.minutes(1)))
struct LibraryModelTests {
    static let plentyFree: Int64 = 50_000_000_000

    static func model(
        samples: [SampleLibrary.Sample] = SampleLibrary.samples, free: Int64 = plentyFree
    ) throws -> LibraryModel {
        let root = try SampleLibrary.make(samples: samples)
        return LibraryModel(root: root, readDeviceStorage: {
            DeviceStorage(total: 128_000_000_000, available: free)
        })
    }

    static func names(_ items: [LibraryScan]) -> [String] {
        items.map(\.manifest.name)
    }

    @Test func startsLoadingThenListsNewestFirst() async throws {
        let model = try Self.model()
        #expect(model.phase == .loading)
        #expect(model.items.isEmpty)

        await model.prepare()
        #expect(model.phase == .loaded)
        #expect(model.items.count == SampleLibrary.samples.count)
        let dates = model.items.map(\.manifest.createdAt)
        #expect(dates == dates.sorted(by: >))
        #expect(model.visibleItems == model.items)
    }

    @Test func preparingRecoversInterruptedCapturesOnce() async throws {
        let model = try Self.model(samples: [])
        var interrupted = SampleLibrary.Sample(
            name: "Interrupted", mode: .object, status: .capturing, daysAgo: 0, frames: 3, model: nil)
        try SampleLibrary.write(interrupted, in: model.root)
        interrupted.name = "Nothing captured"
        interrupted.frames = 0
        let empty = try SampleLibrary.write(interrupted, in: model.root)

        await model.prepare()
        #expect(Self.names(model.items) == ["Interrupted"])
        #expect(model.items.first?.manifest.status == .captured)
        #expect(Self.names(model.recovered) == ["Interrupted"])
        #expect(!FileManager.default.fileExists(atPath: empty.root.path))

        // A capture started after launch is not «interrupted»: prepare does not run recovery again.
        let running = SampleLibrary.Sample(name: "Running", mode: .object, status: .capturing, daysAgo: 0, frames: 2, model: nil)
        try SampleLibrary.write(running, in: model.root)
        await model.prepare()
        await model.refresh()
        #expect(model.items.first { $0.manifest.name == "Running" }?.manifest.status == .capturing)
    }

    @Test func acknowledgingTheRecoveryHidesTheBanner() async throws {
        let model = try Self.model()
        await model.prepare()
        #expect(Self.names(model.recovered) == ["Скан 5 гру 14:32"])
        await model.acknowledgeRecovery()
        #expect(model.recovered.isEmpty)
        #expect(model.items.first { $0.manifest.name == "Скан 5 гру 14:32" }?.manifest.status == .captured)
    }

    @Test func chipsShowAllAndOnlyModesWithScans() async throws {
        let model = try Self.model()
        await model.prepare()
        #expect(model.availableFilters == [.all, .mode(.object), .mode(.quickLidar), .mode(.room)])
        #expect(model.counts[.object] == 6)
        #expect(model.counts[.area] == nil)
    }

    @Test func filtersAndSearches() async throws {
        let model = try Self.model()
        await model.prepare()

        model.filter = .mode(.room)
        #expect(Self.names(model.visibleItems) == ["Вітальня"])

        model.filter = .all
        model.search = "ВАЗА"
        #expect(model.isSearching)
        #expect(Self.names(model.visibleItems) == ["Керамічна ваза"])

        model.filter = .mode(.room)
        #expect(model.visibleItems.isEmpty)
    }

    @Test func aFilterWhoseModeEmptiesFallsBackToAll() async throws {
        let model = try Self.model()
        await model.prepare()
        model.filter = .mode(.room)
        let room = try #require(model.visibleItems.first)

        try await model.delete(room.id)
        #expect(model.filter == .all)
        #expect(!model.availableFilters.contains(.mode(.room)))
        #expect(model.item(room.id) == nil)
    }

    @Test func renamesAndShowsTheNewName() async throws {
        let model = try Self.model()
        await model.prepare()
        let item = try #require(model.items.first { $0.manifest.name == "Кросівок" })

        try await model.rename(item.id, to: "  Кросівок, лівий ")
        #expect(model.item(item.id)?.manifest.name == "Кросівок, лівий")

        await #expect(throws: ScanLibraryError.emptyName) {
            try await model.rename(item.id, to: "   ")
        }
        #expect(model.item(item.id)?.manifest.name == "Кросівок, лівий")
    }

    @Test func reprocessingQueuesTheScan() async throws {
        let model = try Self.model()
        await model.prepare()
        let item = try #require(model.items.first { $0.manifest.name == "Чашка" })
        #expect(item.badge == .failed)
        #expect(item.canReprocess)

        try await model.reprocess(item.id)
        let queued = try #require(model.item(item.id))
        #expect(queued.manifest.status == .processing)
        #expect(queued.manifest.failure == nil)
        #expect(queued.badge == .queued)
        #expect(!queued.canReprocess)
    }

    @Test func deletesOneScansRawData() async throws {
        let model = try Self.model()
        await model.prepare()
        let lamp = try #require(model.items.first { $0.manifest.name == "Настільна лампа" })
        #expect(lamp.canDeleteRawData)

        let freed = try await model.deleteRawData(of: lamp.id)
        #expect(freed == 120 * 2_048)
        let after = try #require(model.item(lamp.id))
        #expect(!after.hasRawData)
        #expect(!after.canReprocess)
        #expect(after.modelURL != nil)
    }

    @Test func badgesFollowTheStatus() async throws {
        let model = try Self.model()
        await model.prepare()
        let badges = Dictionary(uniqueKeysWithValues: model.items.map { ($0.manifest.name, $0.badge) })
        #expect(badges["Голова, етюд"] == .queued)
        #expect(badges["Керамічна ваза"] == .maximumOnMac)
        #expect(badges["Настільна лампа"] == .some(nil))
        #expect(badges["Кросівок"] == .rawOnly)
        #expect(badges["Чашка"] == .failed)
    }

    @Test func readyScansOpenTheirBestModel() async throws {
        let model = try Self.model()
        await model.prepare()
        let vase = try #require(model.items.first { $0.manifest.name == "Керамічна ваза" })
        #expect(vase.modelURL?.lastPathComponent == "max.usdz")
        #expect(vase.modelURL.map { FileManager.default.fileExists(atPath: $0.path) } == true)
        let shoe = try #require(model.items.first { $0.manifest.name == "Кросівок" })
        #expect(shoe.modelURL == nil)
    }

    @Test func warnsBelowTwoGigabytesFree() async throws {
        let low = try Self.model(free: 1_800_000_000)
        await low.prepare()
        #expect(low.isLowOnSpace)
        #expect(low.totalUsage.raw > 0)

        let fine = try Self.model(free: 2_000_000_000)
        await fine.prepare()
        #expect(!fine.isLowOnSpace)
    }

    @Test func reportsUnreadableBundlesWithoutLosingTheRest() async throws {
        let model = try Self.model()
        let broken = model.root.appending(path: "\(UUID().uuidString).scan", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: broken, withIntermediateDirectories: true)
        try Data("{".utf8).write(to: broken.appending(path: "scan.json"))

        await model.prepare()
        #expect(model.items.count == SampleLibrary.samples.count)
        #expect(model.unreadable.map(\.folder) == [broken.lastPathComponent])
    }
}

/// Storage (S24) over the same seeded library.
@MainActor
@Suite("Storage model", .timeLimit(.minutes(1)))
struct StorageModelTests {
    static func model() throws -> (StorageModel, URL) {
        let root = try SampleLibrary.make()
        let cache = FileManager.default.temporaryDirectory
            .appending(path: "lk-cache-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        try Data(count: 4_096).write(to: cache.appending(path: "a.bin"))
        let model = StorageModel(library: ScanLibrary(root: root), cacheURL: cache, readDeviceStorage: {
            DeviceStorage(total: 128_000_000_000, available: 40_000_000_000)
        })
        return (model, cache)
    }

    @Test func measuresTheLibraryAndTheCache() async throws {
        let (model, _) = try Self.model()
        await model.refresh(now: SampleLibrary.now)
        #expect(model.isLoaded)
        #expect(model.rawBytes == model.usage.raw)
        #expect(model.modelBytes == model.usage.models + model.usage.other)
        #expect(model.cacheBytes == 4_096)
        #expect(model.totalBytes == model.usage.total + 4_096)
        #expect(model.device?.total == 128_000_000_000)
        #expect(model.largest.count == StorageModel.largestCount)
        #expect(model.largest.first?.manifest.name == "Керамічна ваза")
    }

    @Test func plansRawCleanupForOldScansWithAModelOnly() async throws {
        let (model, _) = try Self.model()
        await model.refresh(now: SampleLibrary.now)
        // Lamp: 40 days, a model, 120 frames. The vase is 17 days old; the room and the garden
        // table have no raw data; the cup and the shoe have no model.
        #expect(model.rawCleanup.entries.map(\.name) == ["Настільна лампа"])
        #expect(model.rawCleanup.bytes == 120 * 2_048)
        #expect(model.rawCleanup.olderThanDays == 30)
    }

    @Test func deletingFreesWhatThePlanSaid() async throws {
        let (model, _) = try Self.model()
        await model.refresh(now: SampleLibrary.now)
        let planned = model.rawCleanup.bytes

        let result = await model.deleteOldRawData(now: SampleLibrary.now)
        #expect(result.freedBytes == planned)
        #expect(model.lastFreedBytes == planned)
        #expect(model.rawCleanup.isEmpty)
        #expect(!model.isWorking)
    }

    @Test func clearsTheCacheFolder() async throws {
        let (model, cache) = try Self.model()
        await model.refresh(now: SampleLibrary.now)
        #expect(await model.clearCache(now: SampleLibrary.now) == 4_096)
        #expect(model.cacheBytes == 0)
        #expect(FileManager.default.fileExists(atPath: cache.path))
    }
}
