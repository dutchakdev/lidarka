import Foundation
import Observation
import ScanCore

/// The library screen's state over `ScanLibrary`: the scans on disk, the filter and search, the
/// banners. The disk work runs off the main actor; results land here. Files stay the source of
/// truth, so every change is followed by a fresh load.
@MainActor @Observable
final class LibraryModel {
    enum Phase: Equatable {
        /// Before the first load finishes: the grid shows skeletons.
        case loading
        case loaded
        /// The library folder itself could not be read.
        case failed(String)
    }

    let library: ScanLibrary
    private(set) var phase: Phase = .loading
    /// Newest first.
    private(set) var items: [LibraryScan] = []
    private(set) var unreadable: [UnreadableScan] = []
    private(set) var deviceStorage: DeviceStorage?
    var filter: LibraryFilter = .all
    var search = ""
    /// «Одразу камера при запуску» is honoured once per launch.
    var didOpenCameraAtLaunch = false

    private var didPrepare = false
    private var generation = 0
    private let readDeviceStorage: @Sendable () -> DeviceStorage?

    init(root: URL, readDeviceStorage: @escaping @Sendable () -> DeviceStorage? = { DeviceStorage.read() }) {
        library = ScanLibrary(root: root)
        self.readDeviceStorage = readDeviceStorage
    }

    var root: URL { library.root }

    // MARK: Derived

    /// What the grid shows: the filter and the search applied.
    var visibleItems: [LibraryScan] {
        ScanLibrary.filter(items, by: filter, search: search)
    }

    var counts: [CaptureMode: Int] {
        ScanLibrary.counts(items)
    }

    /// «Усі» first, then the modes that have scans (empty ones are hidden).
    var availableFilters: [LibraryFilter] {
        let counts = counts
        return [.all] + CaptureMode.allCases.filter { counts[$0, default: 0] > 0 }.map { .mode($0) }
    }

    var totalUsage: ScanUsage {
        ScanLibrary.totalUsage(items)
    }

    /// Captures kept after a crash, not yet acknowledged (the «Відновили» banner).
    var recovered: [LibraryScan] {
        items.filter(\.wasRecovered)
    }

    var isLowOnSpace: Bool {
        deviceStorage?.isLow ?? false
    }

    var isSearching: Bool {
        !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func item(_ id: UUID) -> LibraryScan? {
        items.first { $0.id == id }
    }

    // MARK: Loading

    /// The first appearance: recovers interrupted captures (once per launch, before any capture
    /// can start), then loads.
    func prepare() async {
        guard !didPrepare else { return }
        didPrepare = true
        let library = library
        let recovery = await Task.detached(priority: .userInitiated) {
            library.recoverInterruptedCaptures()
        }.value
        if !recovery.isEmpty {
            Log.library.warning("captures_recovered", "", [
                "recovered": .int(recovery.recovered.count), "removed": .int(recovery.removed.count),
                "scans": .string(recovery.recovered.map(\.uuidString).joined(separator: " ")),
            ])
        }
        await refresh()
        Log.library.info("library_loaded", "", [
            "scans": .int(items.count), "unreadable": .int(unreadable.count),
            "raw_bytes": .int(Int(ScanLibrary.totalUsage(items).raw)), "models_bytes": .int(Int(ScanLibrary.totalUsage(items).models)),
        ])
    }

    /// Reads the library again. Overlapping calls are fine: only the newest result lands.
    func refresh() async {
        generation += 1
        let current = generation
        let library = library
        let readDeviceStorage = readDeviceStorage
        let (result, storage) = await Task.detached(priority: .userInitiated) {
            (Result { try library.load() }, readDeviceStorage())
        }.value
        guard current == generation else { return }
        deviceStorage = storage
        switch result {
        case .success(let snapshot):
            items = snapshot.items
            unreadable = snapshot.unreadable
            phase = .loaded
            if case .mode(let mode) = filter, counts[mode, default: 0] == 0 {
                filter = .all
            }
        case .failure(let error):
            Log.library.error("library_load_failed", error: error)
            phase = .failed(String(describing: error))
        }
    }

    // MARK: Changes (each reloads)

    func rename(_ id: UUID, to name: String) async throws {
        try await perform { try $0.rename(id, to: name) }
    }

    func delete(_ id: UUID) async throws {
        try await perform { try $0.delete(id) }
    }

    /// «Переобробити»: queued (`processing`) for the processing queue.
    func reprocess(_ id: UUID) async throws {
        try await perform { try $0.markForReprocessing(id) }
    }

    /// Returns the bytes freed.
    @discardableResult
    func deleteRawData(of id: UUID) async throws -> Int64 {
        try await perform { try $0.deleteRawData(of: id) }
    }

    // MARK: Model versions («Деталі» › «Версії моделі»)

    /// «Зробити поточною».
    func setCurrentModel(of id: UUID, path: String) async throws {
        _ = try await perform { try $0.setCurrentModel(id, path: path) }
    }

    /// «Повернути оригінал».
    func restoreOriginal(of id: UUID) async throws {
        _ = try await perform { try $0.restoreOriginal(id) }
    }

    /// «Видалити версію»: not the original. Returns the bytes freed.
    @discardableResult
    func deleteModel(of id: UUID, path: String) async throws -> Int64 {
        try await perform { try $0.deleteModel(id, path: path) }
    }

    /// The «Відновили» banner's OK.
    func acknowledgeRecovery() async {
        let ids = recovered.map(\.id)
        guard !ids.isEmpty else { return }
        await run { $0.acknowledgeRecovery(ids) }
    }

    @discardableResult
    private func perform<Value: Sendable>(_ work: @escaping @Sendable (ScanLibrary) throws -> Value) async throws -> Value {
        let library = library
        let result = await Task.detached(priority: .userInitiated) {
            Result { try work(library) }
        }.value
        await refresh()
        return try result.get()
    }

    private func run(_ work: @escaping @Sendable (ScanLibrary) -> Void) async {
        let library = library
        await Task.detached(priority: .userInitiated) { work(library) }.value
        await refresh()
    }
}
