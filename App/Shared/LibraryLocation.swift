import Foundation

/// Where the app keeps its files. Scans live in `<Documents>/Scans`: visible in the Files app
/// (UIFileSharingEnabled) and backed up. The cache is the system Caches folder; Storage (S24) can
/// empty it, and the system may too.
enum LibraryLocation {
    /// `<Documents>/Scans`, one `<UUID>.scan` folder per scan (`ScanBundle`).
    static var scans: URL {
        URL.documentsDirectory.appending(path: "Scans", directoryHint: .isDirectory)
    }

    /// `<Library>/Caches`: thumbnails and other files the app can rebuild.
    static var caches: URL {
        URL.cachesDirectory
    }
}

/// The device's storage, read from the volume that holds the library.
struct DeviceStorage: Equatable, Sendable {
    /// Below this the library warns (S04 banner «Вільно 1,8 ГБ · Звільнити»). Decimal, like the
    /// byte counts the app shows.
    static let lowSpaceThreshold: Int64 = 2_000_000_000

    var total: Int64
    /// What the system would free up for an important write (`…ForImportantUsage`).
    var available: Int64

    var isLow: Bool { available < Self.lowSpaceThreshold }

    static func read(at url: URL = .documentsDirectory) -> DeviceStorage? {
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]
        guard let values = try? url.resourceValues(forKeys: keys),
              let total = values.volumeTotalCapacity,
              let available = values.volumeAvailableCapacityForImportantUsage
        else { return nil }
        return DeviceStorage(total: Int64(total), available: available)
    }
}
