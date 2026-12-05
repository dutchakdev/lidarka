import Foundation
import Observation
import ScanCore

/// Storage (S24): where Lidarka's space goes and the two ways to get it back, raw data older than
/// 30 days and the cache. Every number shown in a confirmation comes from a dry run made first.
@MainActor @Observable
final class StorageModel {
    /// «Видалити сирі дані старші за 30 днів».
    nonisolated static let rawDataAgeDays = 30
    /// «Найбільші».
    nonisolated static let largestCount = 5

    let library: ScanLibrary
    let cacheURL: URL
    private(set) var isLoaded = false
    private(set) var usage: ScanUsage = .zero
    private(set) var cacheBytes: Int64 = 0
    private(set) var device: DeviceStorage?
    private(set) var rawCleanup = RawCleanupPlan(olderThanDays: StorageModel.rawDataAgeDays, cutoff: .distantPast, entries: [])
    private(set) var largest: [LibraryScan] = []
    /// The last cleanup's freed bytes, for the confirmation banner.
    private(set) var lastFreedBytes: Int64?
    private(set) var isWorking = false

    private let readDeviceStorage: @Sendable () -> DeviceStorage?

    init(
        library: ScanLibrary, cacheURL: URL,
        readDeviceStorage: @escaping @Sendable () -> DeviceStorage? = { DeviceStorage.read() }
    ) {
        self.library = library
        self.cacheURL = cacheURL
        self.readDeviceStorage = readDeviceStorage
    }

    /// The meter's model segment: the models plus the small rest of each bundle (manifest, thumbnail).
    var modelBytes: Int64 { usage.models + usage.other }
    var rawBytes: Int64 { usage.raw }
    /// Everything Lidarka keeps: scans and cache.
    var totalBytes: Int64 { usage.total + cacheBytes }

    func refresh(now: Date = AppClock.now) async {
        let library = library
        let cacheURL = cacheURL
        let readDeviceStorage = readDeviceStorage
        let snapshot = await Task.detached(priority: .userInitiated) {
            Snapshot(
                items: (try? library.load().items) ?? [],
                cacheBytes: ScanLibrary.bytes(under: cacheURL),
                device: readDeviceStorage())
        }.value
        usage = ScanLibrary.totalUsage(snapshot.items)
        cacheBytes = snapshot.cacheBytes
        device = snapshot.device
        rawCleanup = ScanLibrary.rawCleanupPlan(for: snapshot.items, olderThanDays: Self.rawDataAgeDays, now: now)
        largest = ScanLibrary.largest(snapshot.items, limit: Self.largestCount)
        isLoaded = true
    }

    /// Deletes the raw data the current plan lists (each scan re-checked first).
    @discardableResult
    func deleteOldRawData(now: Date = AppClock.now) async -> RawCleanupResult {
        isWorking = true
        defer { isWorking = false }
        let library = library
        let plan = rawCleanup
        let result = await Task.detached(priority: .userInitiated) {
            library.deleteRawData(plan)
        }.value
        lastFreedBytes = result.freedBytes
        let fields: Log.Fields = [
            "freed_mb": .megabytes(result.freedBytes), "deleted": .int(result.deleted.count),
            "skipped": .int(result.skipped.count), "planned": .int(plan.entries.count),
        ]
        if result.skipped.isEmpty {
            Log.storage.info("storage_raw_deleted", "", fields)
        } else {
            Log.storage.warning("storage_raw_deleted", "", fields)
        }
        await refresh(now: now)
        return result
    }

    /// «Очистити кеш»: empties the Caches folder. Returns the bytes freed.
    @discardableResult
    func clearCache(now: Date = AppClock.now) async -> Int64 {
        isWorking = true
        defer { isWorking = false }
        let cacheURL = cacheURL
        let freed = await Task.detached(priority: .userInitiated) {
            ScanLibrary.removeContents(of: cacheURL)
        }.value
        lastFreedBytes = freed
        Log.storage.info("storage_cache_cleared", "", ["freed_mb": .megabytes(freed)])
        await refresh(now: now)
        return freed
    }

    private struct Snapshot: Sendable {
        var items: [LibraryScan]
        var cacheBytes: Int64
        var device: DeviceStorage?
    }
}
