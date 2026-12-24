import Foundation
import Testing
@testable import ScanCore

/// A throwaway library root with helpers to lay out bundles the way the capture flow does.
struct LibraryFixture {
    static let now = Date(timeIntervalSince1970: 1_796_000_000)
    let root: URL
    let library: ScanLibrary

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("lk-library-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        library = ScanLibrary(root: root)
    }

    func cleanUp() {
        try? FileManager.default.removeItem(at: root)
    }

    /// A bundle with `frames` images of 1 000 bytes and, when `model` is set, a 300-byte model file.
    @discardableResult
    func scan(
        _ name: String,
        mode: CaptureMode = .object,
        status: ScanStatus = .ready,
        daysAgo: Double = 0,
        frames: Int = 0,
        model: ModelQuality? = nil,
        modelFileOnDisk: Bool = true,
        thumbnail: Bool = false,
        id: UUID = UUID()
    ) throws -> ScanBundle {
        var manifest = ScanManifest(
            id: id, name: name, createdAt: Self.now.addingTimeInterval(-daysAgo * 86_400), mode: mode,
            device: CaptureDevice(model: "iPhone19,2", systemVersion: "27.2", tier: .full), status: status)
        let bundle = try ScanBundle.create(in: root, manifest: manifest)
        for index in 0..<frames {
            try Data(count: 1_000).write(to: bundle.imagesURL.appendingPathComponent(String(format: "%04d.heic", index)))
        }
        if let model {
            let entry = ModelEntry(
                path: bundle.newModelPath(quality: model, fileExtension: "usdz", existing: []),
                quality: model, pipelineVersion: "1.0.0", createdAt: manifest.createdAt)
            manifest.models = [entry]
            if modelFileOnDisk {
                try Data(count: 300).write(to: bundle.url(of: entry))
            }
            try bundle.write(manifest)
        }
        if thumbnail {
            try Data(count: 20).write(to: bundle.thumbnailURL)
        }
        return bundle
    }

    func manifest(_ id: UUID) throws -> ScanManifest {
        try library.bundle(for: id).readManifest()
    }

    func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }
}

@Suite("Scan library: listing")
struct ScanLibraryListingTests {
    @Test func createsTheRootAndListsNothingAtFirstLaunch() throws {
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        let library = ScanLibrary(root: fixture.root.appendingPathComponent("Scans", isDirectory: true))
        let snapshot = try library.load()
        #expect(snapshot.items.isEmpty)
        #expect(snapshot.unreadable.isEmpty)
        #expect(fixture.exists(library.root))
    }

    @Test func listsNewestFirstWithWhatIsOnDisk() throws {
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        try fixture.scan("Old vase", daysAgo: 10, frames: 2, model: .onDevice, thumbnail: true)
        try fixture.scan("Today's mug", status: .captured, daysAgo: 0, frames: 3)
        try fixture.scan("Lamp", daysAgo: 3, model: .max)

        let items = try fixture.library.load().items
        #expect(items.map(\.manifest.name) == ["Today's mug", "Lamp", "Old vase"])

        let mug = items[0]
        #expect(mug.frameCount == 3)
        #expect(mug.usage.raw == 3_000)
        #expect(mug.availableModel == nil)
        #expect(!mug.hasThumbnail)

        let vase = items[2]
        #expect(vase.frameCount == 2)
        #expect(vase.usage.models == 300)
        #expect(vase.availableModel?.quality == .onDevice)
        #expect(vase.modelURL?.lastPathComponent == "on-device.usdz")
        #expect(vase.hasThumbnail)
    }

    @Test func skipsFoldersAndFilesThatAreNotScanBundles() throws {
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        try fixture.scan("Mug")
        let manager = FileManager.default
        try manager.createDirectory(at: fixture.root.appendingPathComponent("Exports"), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: fixture.root.appendingPathComponent("notes.txt"))
        try Data("x".utf8).write(to: fixture.root.appendingPathComponent("file.scan"))
        try manager.createDirectory(at: fixture.root.appendingPathComponent(".hidden.scan"), withIntermediateDirectories: true)

        let snapshot = try fixture.library.load()
        #expect(snapshot.items.map(\.manifest.name) == ["Mug"])
        #expect(snapshot.unreadable.isEmpty)
    }

    @Test func collectsUnreadableManifestsWithoutFailingTheList() throws {
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        try fixture.scan("Good")
        let manager = FileManager.default

        let garbage = fixture.root.appendingPathComponent("\(UUID().uuidString).scan", isDirectory: true)
        try manager.createDirectory(at: garbage, withIntermediateDirectories: true)
        try Data("{ not json".utf8).write(to: garbage.appendingPathComponent(ScanManifest.fileName))

        let empty = fixture.root.appendingPathComponent("\(UUID().uuidString).scan", isDirectory: true)
        try manager.createDirectory(at: empty, withIntermediateDirectories: true)

        let newer = try fixture.scan("From the future")
        var json = try String(contentsOf: newer.manifestURL, encoding: .utf8)
        json = json.replacingOccurrences(
            of: #""schemaVersion"\s*:\s*1"#, with: #""schemaVersion": 99"#, options: .regularExpression)
        try json.write(to: newer.manifestURL, atomically: true, encoding: .utf8)

        let snapshot = try fixture.library.load()
        #expect(snapshot.items.map(\.manifest.name) == ["Good"])
        #expect(Set(snapshot.unreadable.map(\.folder))
            == Set([garbage.lastPathComponent, empty.lastPathComponent, newer.root.lastPathComponent]))
        let reasons = Dictionary(uniqueKeysWithValues: snapshot.unreadable.map { ($0.folder, $0.reason) })
        #expect(reasons[garbage.lastPathComponent] == "scan.json does not decode")
        #expect(reasons[empty.lastPathComponent] == "no scan.json")
        #expect(reasons[newer.root.lastPathComponent] == "unsupportedSchemaVersion(99)")
        // The same on every load (an NSError's description is not), so snapshots compare equal.
        #expect(try fixture.library.load() == snapshot)
    }

    @Test func picksTheBestModelWhoseFileExists() throws {
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        let bundle = try fixture.scan("Vase", model: .onDevice)
        var manifest = try bundle.readManifest()
        manifest.models.append(ModelEntry(path: "models/max.usdz", quality: .max, pipelineVersion: "2", createdAt: LibraryFixture.now))
        try bundle.write(manifest)

        // The max model is listed but its file is missing: the on-device one is what can be opened.
        var item = try fixture.library.item(manifest.id)
        #expect(item.manifest.bestModel?.quality == .max)
        #expect(item.availableModel?.quality == .onDevice)

        try Data(count: 10).write(to: bundle.modelsURL.appendingPathComponent("max.usdz"))
        item = try fixture.library.item(manifest.id)
        #expect(item.availableModel?.quality == .max)
    }

    @Test func readsOneScanAndReportsAMissingOne() throws {
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        let bundle = try fixture.scan("Mug")
        let id = try bundle.readManifest().id
        #expect(try fixture.library.item(id).manifest.name == "Mug")
        let missing = UUID()
        #expect(throws: ScanLibraryError.notFound(missing)) { try fixture.library.item(missing) }
    }
}

@Suite("Scan library: filter, search, counts, usage")
struct ScanLibraryQueryTests {
    static func items() throws -> ([LibraryScan], LibraryFixture) {
        let fixture = try LibraryFixture()
        try fixture.scan("Керамічна ваза", mode: .object, daysAgo: 1, frames: 2, model: .onDevice)
        try fixture.scan("Голова, етюд", mode: .object, daysAgo: 2, frames: 1)
        try fixture.scan("Стіл у саду", mode: .quickLidar, daysAgo: 3, model: .preview)
        try fixture.scan("Вітальня", mode: .room, daysAgo: 4, model: .onDevice)
        try fixture.scan("Café sign", mode: .area, daysAgo: 5)
        return (try fixture.library.load().items, fixture)
    }

    @Test func filtersByMode() throws {
        let (items, fixture) = try Self.items()
        defer { fixture.cleanUp() }
        #expect(ScanLibrary.filter(items, by: .all, search: "").count == 5)
        #expect(ScanLibrary.filter(items, by: .mode(.object), search: "").map(\.manifest.name) == ["Керамічна ваза", "Голова, етюд"])
        #expect(ScanLibrary.filter(items, by: .mode(.quickLidar), search: "").map(\.manifest.name) == ["Стіл у саду"])
        #expect(ScanLibrary.filter(items, by: .mode(.room), search: "").count == 1)
    }

    @Test func searchesByNameIgnoringCaseDiacriticsAndSpaces() throws {
        let (items, fixture) = try Self.items()
        defer { fixture.cleanUp() }
        #expect(ScanLibrary.filter(items, by: .all, search: "ВАЗА").map(\.manifest.name) == ["Керамічна ваза"])
        #expect(ScanLibrary.filter(items, by: .all, search: "  етюд ").map(\.manifest.name) == ["Голова, етюд"])
        #expect(ScanLibrary.filter(items, by: .all, search: "cafe").map(\.manifest.name) == ["Café sign"])
        #expect(ScanLibrary.filter(items, by: .all, search: "   ").count == 5)
        #expect(ScanLibrary.filter(items, by: .all, search: "nothing like it").isEmpty)
    }

    @Test func combinesModeAndSearch() throws {
        let (items, fixture) = try Self.items()
        defer { fixture.cleanUp() }
        #expect(ScanLibrary.filter(items, by: .mode(.room), search: "ваза").isEmpty)
        #expect(ScanLibrary.filter(items, by: .mode(.object), search: "голова").count == 1)
    }

    @Test func countsScansPerModeLeavingEmptyModesOut() throws {
        let (items, fixture) = try Self.items()
        defer { fixture.cleanUp() }
        #expect(ScanLibrary.counts(items) == [.object: 2, .quickLidar: 1, .room: 1, .area: 1])
        #expect(ScanLibrary.counts(Array(items.prefix(2))) == [.object: 2])
        #expect(ScanLibrary.counts([]).isEmpty)
    }

    @Test func sumsUsageByPart() throws {
        let (items, fixture) = try Self.items()
        defer { fixture.cleanUp() }
        let total = ScanLibrary.totalUsage(items)
        #expect(total.raw == 3_000)
        #expect(total.models == 900)
        #expect(total.other == items.reduce(0) { $0 + $1.usage.other })
        #expect(total.other > 0, "the manifests count as other")
        #expect(total.total == total.models + total.raw + total.other)
        #expect(ScanLibrary.totalUsage([]) == .zero)
    }

    @Test func listsTheLargestScansFirst() throws {
        let (items, fixture) = try Self.items()
        defer { fixture.cleanUp() }
        let largest = ScanLibrary.largest(items, limit: 2)
        #expect(largest.map(\.manifest.name) == ["Керамічна ваза", "Голова, етюд"])
        #expect(ScanLibrary.largest(items, limit: 0).isEmpty)
        #expect(ScanLibrary.largest(items, limit: 99).count == 5)
    }
}

@Suite("Scan library: rename, delete, reprocess")
struct ScanLibraryChangeTests {
    @Test func renamesInTheManifestAndKeepsTheFolder() throws {
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        let bundle = try fixture.scan("Scan 5 Dec 14:32")
        let id = try bundle.readManifest().id

        let manifest = try fixture.library.rename(id, to: "  Керамічна\nваза  ")
        #expect(manifest.name == "Керамічна ваза")
        #expect(try fixture.manifest(id).name == "Керамічна ваза")
        #expect(fixture.exists(bundle.root))
    }

    @Test func refusesABlankNameAndKeepsTheOldOne() throws {
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        let id = try fixture.scan("Mug").readManifest().id
        #expect(throws: ScanLibraryError.emptyName) { try fixture.library.rename(id, to: " \n\t ") }
        #expect(try fixture.manifest(id).name == "Mug")
    }

    @Test func cutsAVeryLongName() throws {
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        let id = try fixture.scan("Mug").readManifest().id
        let manifest = try fixture.library.rename(id, to: String(repeating: "я", count: 500))
        #expect(manifest.name.count == ScanLibrary.maxNameLength)
    }

    @Test func renamingAMissingScanThrows() throws {
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        let id = UUID()
        #expect(throws: ScanLibraryError.notFound(id)) { try fixture.library.rename(id, to: "x") }
    }

    @Test func deletesTheWholeBundle() throws {
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        let keep = try fixture.scan("Keep", frames: 1)
        let gone = try fixture.scan("Gone", frames: 3, model: .onDevice)
        try fixture.library.delete(try gone.readManifest().id)
        #expect(!fixture.exists(gone.root))
        #expect(fixture.exists(keep.root))
        #expect(try fixture.library.load().items.map(\.manifest.name) == ["Keep"])
        let id = UUID()
        #expect(throws: ScanLibraryError.notFound(id)) { try fixture.library.delete(id) }
    }

    @Test(arguments: [ScanStatus.captured, .ready, .failed])
    func queuesAScanWithFramesForReprocessing(_ status: ScanStatus) throws {
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        let bundle = try fixture.scan("Mug", status: status, frames: 4, model: status == .ready ? .onDevice : nil)
        var manifest = try bundle.readManifest()
        manifest.failure = ScanFailure(code: "reconstruction-failed", at: LibraryFixture.now)
        try bundle.write(manifest)

        let queued = try fixture.library.markForReprocessing(manifest.id)
        #expect(queued.status == .processing)
        #expect(queued.failure == nil)
        #expect(try fixture.manifest(manifest.id).status == .processing)
        #expect(try fixture.manifest(manifest.id).models == manifest.models)
    }

    @Test func refusesToReprocessWithoutFrames() throws {
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        let id = try fixture.scan("Imported", frames: 0, model: .onDevice).readManifest().id
        #expect(throws: ScanLibraryError.noRawData) { try fixture.library.markForReprocessing(id) }
        #expect(try fixture.manifest(id).status == .ready)
    }

    @Test(arguments: [ScanStatus.capturing, .processing])
    func refusesToReprocessABusyScan(_ status: ScanStatus) throws {
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        let id = try fixture.scan("Busy", status: status, frames: 4).readManifest().id
        #expect(throws: ScanLibraryError.busy(status)) { try fixture.library.markForReprocessing(id) }
    }

    @Test func itemFlagsFollowTheStatusAndTheDisk() throws {
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        try fixture.scan("Raw only", status: .captured, daysAgo: 1, frames: 2)
        try fixture.scan("Ready", status: .ready, daysAgo: 2, frames: 2, model: .onDevice)
        try fixture.scan("Processing", status: .processing, daysAgo: 3, frames: 2, model: .onDevice)
        try fixture.scan("Model only", status: .ready, daysAgo: 4, model: .onDevice)
        let items = Dictionary(uniqueKeysWithValues: try fixture.library.load().items.map { ($0.manifest.name, $0) })

        #expect(items["Raw only"]?.canReprocess == true)
        #expect(items["Raw only"]?.canDeleteRawData == false, "no model: the frames are the only copy")
        #expect(items["Ready"]?.canReprocess == true)
        #expect(items["Ready"]?.canDeleteRawData == true)
        #expect(items["Processing"]?.isBusy == true)
        #expect(items["Processing"]?.canReprocess == false)
        #expect(items["Processing"]?.canDeleteRawData == false)
        #expect(items["Model only"]?.hasRawData == false)
        #expect(items["Model only"]?.canReprocess == false)
        #expect(items["Model only"]?.canDeleteRawData == false)
    }
}

@Suite("Scan library: raw data cleanup")
struct ScanLibraryCleanupTests {
    @Test func theDryRunCountsOnlyOldScansWithAModel() throws {
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        try fixture.scan("Old with model", daysAgo: 45, frames: 5, model: .onDevice)
        try fixture.scan("Old max", daysAgo: 31, frames: 2, model: .max)
        try fixture.scan("Recent with model", daysAgo: 5, frames: 4, model: .onDevice)
        try fixture.scan("Old raw only", status: .captured, daysAgo: 60, frames: 6)
        try fixture.scan("Old, model file lost", daysAgo: 60, frames: 6, model: .onDevice, modelFileOnDisk: false)
        try fixture.scan("Old, processing", status: .processing, daysAgo: 60, frames: 6, model: .onDevice)
        try fixture.scan("Old, raw already gone", daysAgo: 60, model: .onDevice)

        let plan = try fixture.library.rawCleanupPlan(olderThanDays: 30, now: LibraryFixture.now)
        #expect(plan.entries.map(\.name) == ["Old with model", "Old max"])
        #expect(plan.count == 2)
        #expect(plan.bytes == 7_000)
        #expect(plan.olderThanDays == 30)
        #expect(plan.cutoff == LibraryFixture.now.addingTimeInterval(-30 * 86_400))
    }

    @Test func theDryRunChangesNothing() throws {
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        let bundle = try fixture.scan("Old", daysAgo: 45, frames: 5, model: .onDevice)
        _ = try fixture.library.rawCleanupPlan(olderThanDays: 30, now: LibraryFixture.now)
        #expect(ScanBundle.bytes(under: bundle.captureURL, fileManager: .default) == 5_000)
    }

    @Test func deletesExactlyWhatThePlanSaidAndKeepsTheModels() throws {
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        let old = try fixture.scan("Old", daysAgo: 45, frames: 5, model: .onDevice)
        let recent = try fixture.scan("Recent", daysAgo: 5, frames: 4, model: .onDevice)
        let plan = try fixture.library.rawCleanupPlan(olderThanDays: 30, now: LibraryFixture.now)

        let result = fixture.library.deleteRawData(plan)
        #expect(result.freedBytes == plan.bytes)
        #expect(result.deleted == plan.entries.map(\.id))
        #expect(result.skipped.isEmpty)
        #expect(!fixture.exists(old.captureURL))
        #expect(fixture.exists(old.modelsURL.appendingPathComponent("on-device.usdz")))
        #expect(fixture.exists(recent.imagesURL))

        let item = try fixture.library.item(try old.readManifest().id)
        #expect(item.frameCount == 0)
        #expect(!item.hasRawData)
        #expect(!item.canReprocess)
        #expect(item.manifest.status == .ready)
        #expect(item.availableModel != nil)
    }

    @Test func skipsAScanThatChangedAfterThePlan() throws {
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        let queued = try fixture.scan("Queued since", daysAgo: 45, frames: 5, model: .onDevice)
        let deleted = try fixture.scan("Deleted since", daysAgo: 50, frames: 2, model: .onDevice)
        let kept = try fixture.scan("Still old", daysAgo: 40, frames: 3, model: .onDevice)
        let plan = try fixture.library.rawCleanupPlan(olderThanDays: 30, now: LibraryFixture.now)
        #expect(plan.count == 3)

        try fixture.library.markForReprocessing(try queued.readManifest().id)
        try fixture.library.delete(try deleted.readManifest().id)

        let result = fixture.library.deleteRawData(plan)
        #expect(result.deleted == [try kept.readManifest().id])
        #expect(Set(result.skipped) == Set([try queued.readManifest().id, plan.entries.first { $0.name == "Deleted since" }!.id]))
        #expect(result.freedBytes == 3_000)
        #expect(fixture.exists(queued.imagesURL))
    }

    @Test func deletesOneScansRawDataOnlyWhenAModelStays() throws {
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        let ready = try fixture.scan("Ready", frames: 3, model: .onDevice)
        let rawOnly = try fixture.scan("Raw only", status: .captured, frames: 3)
        let busy = try fixture.scan("Busy", status: .processing, frames: 3, model: .onDevice)
        let modelOnly = try fixture.scan("Model only", model: .onDevice)

        #expect(try fixture.library.deleteRawData(of: try ready.readManifest().id) == 3_000)
        #expect(!fixture.exists(ready.captureURL))
        #expect(throws: ScanLibraryError.noModel) { try fixture.library.deleteRawData(of: try rawOnly.readManifest().id) }
        #expect(fixture.exists(rawOnly.imagesURL))
        #expect(throws: ScanLibraryError.busy(.processing)) { try fixture.library.deleteRawData(of: try busy.readManifest().id) }
        #expect(throws: ScanLibraryError.noRawData) { try fixture.library.deleteRawData(of: try modelOnly.readManifest().id) }
    }

    @Test func measuresAndEmptiesAnyFolder() throws {
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        let cache = fixture.root.appendingPathComponent("Caches", isDirectory: true)
        let nested = cache.appendingPathComponent("thumbs", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try Data(count: 700).write(to: cache.appendingPathComponent("a.bin"))
        try Data(count: 300).write(to: nested.appendingPathComponent("b.bin"))

        #expect(ScanLibrary.bytes(under: cache) == 1_000)
        #expect(ScanLibrary.removeContents(of: cache) == 1_000)
        #expect(ScanLibrary.bytes(under: cache) == 0)
        #expect(fixture.exists(cache), "the folder itself stays")
        #expect(ScanLibrary.bytes(under: fixture.root.appendingPathComponent("missing")) == 0)
        #expect(ScanLibrary.removeContents(of: fixture.root.appendingPathComponent("missing")) == 0)
    }
}

@Suite("Scan library: interrupted capture recovery")
struct ScanLibraryRecoveryTests {
    @Test func keepsACaptureWithFramesAndFlagsIt() throws {
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        let bundle = try fixture.scan("Scan 5 Dec 14:32", status: .capturing, frames: 12)
        let id = try bundle.readManifest().id

        let report = fixture.library.recoverInterruptedCaptures(now: LibraryFixture.now)
        #expect(report.recovered == [id])
        #expect(report.removed.isEmpty)

        let manifest = try fixture.manifest(id)
        #expect(manifest.status == .captured)
        #expect(manifest.failure?.code == ScanFailure.captureInterrupted)
        #expect(manifest.failure?.at == LibraryFixture.now)
        let item = try fixture.library.item(id)
        #expect(item.wasRecovered)
        #expect(item.frameCount == 12)
        #expect(item.canReprocess)
    }

    @Test func removesACaptureWithoutFrames() throws {
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        let bundle = try fixture.scan("Empty", status: .capturing, frames: 0)
        let id = try bundle.readManifest().id

        let report = fixture.library.recoverInterruptedCaptures(now: LibraryFixture.now)
        #expect(report.removed == [id])
        #expect(report.recovered.isEmpty)
        #expect(!fixture.exists(bundle.root))
    }

    @Test func leavesEveryOtherScanAlone() throws {
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        for status in [ScanStatus.captured, .processing, .ready, .failed] {
            try fixture.scan("\(status)", status: status, frames: 0)
        }
        let garbage = fixture.root.appendingPathComponent("\(UUID().uuidString).scan", isDirectory: true)
        try FileManager.default.createDirectory(at: garbage, withIntermediateDirectories: true)

        let before = try fixture.library.load()
        let report = fixture.library.recoverInterruptedCaptures(now: LibraryFixture.now)
        #expect(report.isEmpty)
        #expect(try fixture.library.load() == before)
        #expect(fixture.exists(garbage))
    }

    @Test func runningItTwiceChangesNothingMore() throws {
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        try fixture.scan("Interrupted", status: .capturing, frames: 2)
        #expect(fixture.library.recoverInterruptedCaptures(now: LibraryFixture.now).recovered.count == 1)
        #expect(fixture.library.recoverInterruptedCaptures(now: LibraryFixture.now).isEmpty)
    }

    @Test func acknowledgingDropsTheFlagOnly() throws {
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        let id = try fixture.scan("Interrupted", status: .capturing, frames: 2).readManifest().id
        let failedID = try fixture.scan("Failed", status: .failed, frames: 2).readManifest().id
        var failed = try fixture.manifest(failedID)
        failed.failure = ScanFailure(code: "reconstruction-failed", at: LibraryFixture.now)
        try fixture.library.bundle(for: failedID).write(failed)
        fixture.library.recoverInterruptedCaptures(now: LibraryFixture.now)

        fixture.library.acknowledgeRecovery([id, failedID, UUID()])
        let manifest = try fixture.manifest(id)
        #expect(manifest.failure == nil)
        #expect(manifest.status == .captured)
        #expect(!(try fixture.library.item(id).wasRecovered))
        #expect(try fixture.manifest(failedID).failure?.code == "reconstruction-failed")
    }

    /// A bundle the app died while putting together never shows and would only take space.
    @Test func abandonedStagingGoesAtTheNextLaunch() throws {
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        // Version 1.0 staged right in the folder; later ones in a folder of their launch.
        let abandoned = ["half.scan", "\(UUID().uuidString)/half.scan"].map {
            fixture.library.stagingFolder.appendingPathComponent($0, isDirectory: true)
        }
        // An import may be running at launch.
        let running = fixture.library.stagingRoot.appendingPathComponent("half.scan", isDirectory: true)
        for bundle in abandoned + [running] {
            let images = bundle.appendingPathComponent("capture/images", isDirectory: true)
            try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
            try Data(count: 10).write(to: images.appendingPathComponent("photo-0001.jpg"))
        }
        fixture.library.recoverInterruptedCaptures()
        #expect(abandoned.allSatisfy { !fixture.exists($0) })
        #expect(fixture.exists(running.appendingPathComponent("capture/images/photo-0001.jpg")))
        #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.library.stagingFolder.path).count == 1)
    }
}
