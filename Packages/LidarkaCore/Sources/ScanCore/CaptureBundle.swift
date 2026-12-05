import Foundation

/// What the person chose in the review (S11). «Максимум на Mac» arrives with the Mac companion.
public enum CaptureReviewChoice: String, CaseIterable, Sendable {
    /// «На пристрої»: queued for on-device reconstruction (`.processing`; step 4 picks it up).
    case onDevice = "on-device"
    /// «Пізніше»: raw data only (`.captured`).
    case later

    /// The status the bundle ends the capture with.
    public var status: ScanStatus {
        switch self {
        case .onDevice: .processing
        case .later: .captured
        }
    }

    /// The default from Settings (`AppSettings.Key.processingQuality`). Tolerant of how the
    /// setting spells it; anything else, including the Mac's maximum (no companion yet), means
    /// on the device.
    public init(settingValue: String?) {
        switch settingValue?.lowercased() {
        case "later", "raw", "rawonly", "raw-only": self = .later
        default: self = .onDevice
        }
    }
}

/// Stable failure codes the capture writes into `ScanManifest.failure`.
public enum CaptureFailureCode {
    /// The session failed (sensor, tracking, storage); the frames taken so far were kept.
    public static let interrupted = "capture-interrupted"
    /// Quick LiDAR: the model could not be made when recording stopped (nothing fused, no memory,
    /// the file could not be written). The raw data stays; «Обробити знову» rebuilds it.
    public static let quickLidarFinalizeFailed = "quick-lidar-finalize-failed"
}

public enum CaptureTransitionError: Error, Equatable {
    /// Only a bundle in `.capturing` belongs to the capture flow.
    case notCapturing(ScanStatus)
}

extension ScanManifest {
    /// A new capture's manifest: `.capturing`, no stats yet. Written when the camera session
    /// starts, so frames land in a bundle that already exists.
    public static func newCapture(
        id: UUID = UUID(), name: String, mode: CaptureMode, device: CaptureDevice, at date: Date
    ) -> ScanManifest {
        ScanManifest(id: id, name: name, createdAt: date, mode: mode, device: device, status: .capturing)
    }

    /// The mode can change until the first shot (S06 switcher, S08 «Без рамки — це ділянка»).
    public mutating func switchCaptureMode(to mode: CaptureMode) throws {
        guard status == .capturing else { throw CaptureTransitionError.notCapturing(status) }
        self.mode = mode
    }

    /// Progress so far, written while capturing: a crash leaves a bundle that tells how much it holds.
    public mutating func recordCaptureProgress(_ stats: CaptureStats) throws {
        guard status == .capturing else { throw CaptureTransitionError.notCapturing(status) }
        capture = stats
    }

    /// The capture is over: the person's choice sets the status. `failure` records a session that
    /// failed before the frames were saved this way (`CaptureFailureCode.interrupted`).
    public mutating func finishCapture(
        as choice: CaptureReviewChoice, name: String, stats: CaptureStats, failure: ScanFailure? = nil
    ) throws {
        guard status == .capturing else { throw CaptureTransitionError.notCapturing(status) }
        self.name = name
        capture = stats
        self.failure = failure
        status = choice.status
    }
}

extension ScanManifest {
    /// Quick LiDAR finished with its model: the capture ends `ready` straight away (no queue), the
    /// model is the scan's first. `model.path` must be a safe path inside the bundle.
    public mutating func finishQuickLidarCapture(name: String, stats: CaptureStats, model: ModelEntry) throws {
        guard status == .capturing else { throw CaptureTransitionError.notCapturing(status) }
        guard ScanManifest.isSafeRelativePath(model.path) else { throw ScanManifestError.invalidModelPath(model.path) }
        self.name = name
        capture = stats
        failure = nil
        models.append(model)
        status = .ready
    }
}

/// The frames Object Capture wrote into `capture/images/`.
public enum CaptureFrames {
    public static let imageExtensions: Set<String> = ["heic", "jpg", "jpeg", "png"]

    /// Image files at the top of the directory, sorted by name (the session numbers them in order).
    public static func imageFiles(in directory: URL, fileManager: FileManager = .default) -> [URL] {
        let files = (try? fileManager.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])) ?? []
        return files
            .filter { imageExtensions.contains($0.pathExtension.lowercased()) }
            .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    public static func count(in directory: URL, fileManager: FileManager = .default) -> Int {
        imageFiles(in: directory, fileManager: fileManager).count
    }

    /// The frame the thumbnail comes from: a few shots in, past the blur of the first steps, still
    /// facing the side the person framed.
    public static func thumbnailIndex(frameCount: Int) -> Int? {
        guard frameCount > 0 else { return nil }
        return min(3, frameCount - 1)
    }
}

/// Bundles a capture left behind without a single frame: the camera opened, nothing was shot and
/// the app died. They hold nothing to recover; the capture flow removes them when it starts.
public enum CaptureLeftovers {
    public static func emptyCaptures(
        in library: URL, excluding: UUID? = nil, fileManager: FileManager = .default
    ) -> [ScanBundle] {
        let folders = (try? fileManager.contentsOfDirectory(
            at: library, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return folders
            .filter { $0.pathExtension == ScanBundle.pathExtension }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .map { ScanBundle(root: $0) }
            .filter { bundle in
                guard let manifest = try? bundle.readManifest(),
                      manifest.status == .capturing, manifest.id != excluding
                else { return false }
                return CaptureFrames.count(in: bundle.imagesURL, fileManager: fileManager) == 0
            }
    }
}
