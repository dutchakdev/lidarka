import Foundation

/// «AI-обробка» (AI cleanup) in the viewer: whether its action shows, and what it says before it runs
/// (product plan §6, «AI на пристрої»; docs/dev/ai-cleanup.md). One action, on the device: it cuts
/// the object out of an object scan, or cleans up the space of a room scan, and saves the result as a
/// new model version. Early access for supporters: everyone else sees what it is and where support is.
public enum AICleanupAvailability: Equatable, Sendable {
    /// Not in this release (`ReleaseScope.aiProcessing`), or the supporter switched it off in «Для
    /// підтримувачів»: no action and no word of it.
    case hidden
    /// Not a supporter: the action shows as early access for supporters, explains what it does and
    /// leads to «Підтримати проєкт». Nothing runs.
    case earlyAccess
    /// A supporter, but this scan can't: one honest line instead of a button that does nothing.
    case unavailable(Reason)
    /// A supporter and a scan it can run on.
    case ready

    public enum Reason: String, CaseIterable, Sendable {
        /// Not a Quick LiDAR scan made in Lidarka (Object Capture, an import, the demo): no LiDAR keyframes.
        case notQuickLidar
        /// The raw data (keyframes and LiDAR depth) is deleted.
        case noRawData
        /// Being captured or processed.
        case busy
        /// The scan's own model is gone (the cleanup starts from it: it sits on the capture).
        case noOriginal
    }

    /// What the decision reads about a scan.
    public struct Scan: Equatable, Sendable {
        public var mode: CaptureMode
        /// Imported or the demo.
        public var isImported: Bool
        /// Quick LiDAR's raw data is there (`capture/lidar/session.json`, checked by the app).
        public var hasLidarCapture: Bool
        public var isBusy: Bool
        public var hasOriginal: Bool

        public init(mode: CaptureMode, isImported: Bool, hasLidarCapture: Bool, isBusy: Bool, hasOriginal: Bool) {
            self.mode = mode
            self.isImported = isImported
            self.hasLidarCapture = hasLidarCapture
            self.isBusy = isBusy
            self.hasOriginal = hasOriginal
        }

        /// A scan from the library; `hasLidarCapture` comes from the capture format (FusionCore).
        public init(_ item: LibraryScan, hasLidarCapture: Bool, fileManager: FileManager = .default) {
            let bundle = item.bundle
            self.init(
                mode: item.manifest.mode, isImported: item.manifest.origin != nil, hasLidarCapture: hasLidarCapture && item.hasRawData,
                isBusy: item.isBusy,
                hasOriginal: item.manifest.originalModel { fileManager.fileExists(atPath: bundle.url(of: $0).path) } != nil)
        }
    }

    /// - Parameters:
    ///   - isSupporter: the supporter purchase is there (`SupportStore.isSupporter`).
    ///   - isOn: the supporter's own switch in «Для підтримувачів» (on unless they turned it off).
    public init(scope: ReleaseScope = .current, isSupporter: Bool, isOn: Bool, scan: Scan) {
        guard scope.aiProcessing else {
            self = .hidden
            return
        }
        guard isSupporter else {
            self = .earlyAccess
            return
        }
        guard isOn else {
            self = .hidden
            return
        }
        if scan.mode != .quickLidar || scan.isImported {
            self = .unavailable(.notQuickLidar)
        } else if !scan.hasLidarCapture {
            self = .unavailable(.noRawData)
        } else if scan.isBusy {
            self = .unavailable(.busy)
        } else if !scan.hasOriginal {
            self = .unavailable(.noOriginal)
        } else {
            self = .ready
        }
    }

    /// The viewer's action shows.
    public var showsAction: Bool { self != .hidden }
}
