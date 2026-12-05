import Foundation

/// `ProcessInfo.ThermalState`, portable.
public enum ThermalLevel: Int, Comparable, Codable, Sendable, CaseIterable {
    case nominal, fair, serious, critical

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// What the system lets a run do in the background, from the running `BGContinuedProcessingTask`.
public enum BackgroundAllowance: Equatable, Sendable {
    /// No task: the app is suspended soon after it leaves the foreground.
    case none
    /// A task without background GPU (iPhone, per Apple DTS in 2025): CPU work only.
    case cpu
    /// A task with `requiredResources = .gpu`: reconstruction can go on.
    case gpu
}

/// The device and app state the queue decides on.
public struct ProcessingConditions: Equatable, Sendable {
    public var thermal: ThermalLevel
    public var isLowPowerMode: Bool
    /// «Продовжити все одно»: the person lets processing run in Low Power Mode.
    public var allowsLowPower: Bool
    public var isForeground: Bool
    public var background: BackgroundAllowance

    public init(
        thermal: ThermalLevel = .nominal, isLowPowerMode: Bool = false, allowsLowPower: Bool = false,
        isForeground: Bool = true, background: BackgroundAllowance = .none
    ) {
        self.thermal = thermal
        self.isLowPowerMode = isLowPowerMode
        self.allowsLowPower = allowsLowPower
        self.isForeground = isForeground
        self.background = background
    }
}

/// Why the queue waits although a job is queued.
public enum ProcessingHold: String, Codable, Sendable, CaseIterable {
    /// `thermalState == .critical`: wait for the device to cool down.
    case thermal
    /// Low Power Mode is on (the person can override it).
    case lowPower = "low-power"
    /// The app is in the background without a way to reconstruct there: resume in the foreground.
    case background
}

/// The queue's rules, kept apart from the system so they are tested on Linux.
public enum ProcessingPolicy {
    /// A scan with fewer frames is not sent to reconstruction at all.
    public static let minimumFrames = 1

    /// Why a job may not start now, or not go on past a stage boundary (`starting == false`);
    /// nil when it may. A run already going in the background is never stopped for that alone
    /// (see `isInterruption`): it keeps whatever time the system gives it.
    public static func hold(_ conditions: ProcessingConditions, starting: Bool) -> ProcessingHold? {
        if conditions.thermal >= .critical { return .thermal }
        if conditions.isLowPowerMode && !conditions.allowsLowPower { return .lowPower }
        if starting, !conditions.isForeground, conditions.background != .gpu { return .background }
        return nil
    }

    /// A run that fails while the app was in the background without background GPU (or was there
    /// at some point of the run) is interrupted, not failed: it resumes from the checkpoint in the
    /// foreground. Up to `maxInterruptions` times per job; then the error stands.
    public static func isInterruption(backgroundedWithoutGPU: Bool, interruptions: Int) -> Bool {
        backgroundedWithoutGPU && interruptions < maxInterruptions
    }

    public static let maxInterruptions = 3
}

/// The stable codes of `ScanFailure.code` that processing writes. The UI words them; the system's
/// message stays in `ScanFailure.message`.
public enum ProcessingFailureCode: String, CaseIterable, Codable, Sendable {
    /// The reconstruction ended with an error that fits nothing below.
    case reconstructionFailed = "reconstruction-failed"
    /// No frames, unusable frames, or the frames did not overlap enough to stitch.
    case notEnoughImages = "not-enough-images"
    /// The app died repeatedly under memory pressure, or the run failed after a memory warning.
    case outOfMemory = "out-of-memory"
    /// The app died repeatedly while processing in the foreground.
    case interrupted
    /// Not enough free space for the reconstruction.
    case insufficientStorage = "insufficient-storage"
    /// This device (or the Simulator) cannot reconstruct.
    case unsupported

    /// The processing code of a scan's failure; nil for none or a capture's failure.
    public init?(failure: ScanFailure?) {
        guard let code = failure?.code else { return nil }
        self.init(rawValue: code)
    }

    /// Another run might succeed without new frames.
    public var canRetry: Bool {
        switch self {
        case .unsupported, .notEnoughImages: false
        default: true
        }
    }

    /// The remedy is more frames («Доснімати»).
    public var needsMoreShots: Bool { self == .notEnoughImages }
}

/// How a reconstruction error is classified, before the run's history is taken into account.
public enum ReconstructionErrorKind: Equatable, Sendable {
    case unsupported
    case insufficientStorage
    /// The input folder could not be used (missing, empty, unreadable images).
    case invalidImages
    case other
}

/// What a run saw besides progress, for the failure's classification.
public struct ReconstructionDiagnostics: Equatable, Sendable {
    public var frames: Int
    public var invalidSamples: Int
    public var skippedSamples: Int
    public var stitchingIncomplete: Bool
    public var sawMemoryWarning: Bool

    public init(
        frames: Int = 0, invalidSamples: Int = 0, skippedSamples: Int = 0,
        stitchingIncomplete: Bool = false, sawMemoryWarning: Bool = false
    ) {
        self.frames = frames
        self.invalidSamples = invalidSamples
        self.skippedSamples = skippedSamples
        self.stitchingIncomplete = stitchingIncomplete
        self.sawMemoryWarning = sawMemoryWarning
    }

    /// The share of frames the session rejected or skipped.
    public var unusableShare: Double {
        guard frames > 0 else { return 0 }
        return Double(invalidSamples + skippedSamples) / Double(frames)
    }
}

extension ProcessingFailureCode {
    /// Half the frames unusable reads as «замало кадрів з перекриттям».
    public static let unusableShareLimit = 0.5

    public static func classify(_ kind: ReconstructionErrorKind, diagnostics: ReconstructionDiagnostics) -> Self {
        switch kind {
        case .unsupported: return .unsupported
        case .insufficientStorage: return .insufficientStorage
        case .invalidImages: return .notEnoughImages
        case .other:
            if diagnostics.stitchingIncomplete || diagnostics.unusableShare >= unusableShareLimit {
                return .notEnoughImages
            }
            return diagnostics.sawMemoryWarning ? .outOfMemory : .reconstructionFailed
        }
    }
}
