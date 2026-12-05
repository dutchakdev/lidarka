import Foundation

/// The device's thermal state (`ProcessInfo.ThermalState`), mirrored so the rules are portable.
public enum CaptureThermalState: Int, Comparable, Sendable, CaseIterable {
    case nominal, fair, serious, critical

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// Thresholds of the capture's interruptions (S29, docs/dev/capture.md).
public enum CaptureLimits {
    /// Below this free space the HUD warns («Мало місця»).
    public static let storageWarningBytes: Int64 = 1_000_000_000
    /// Below this the capture stops safely and goes to the review; a new capture does not start.
    public static let storageStopBytes: Int64 = 300_000_000
    /// At or below this charge, not charging, the HUD suggests finishing the pass.
    public static let lowBatteryPercent = 10

    public enum Storage: Equatable, Sendable {
        case ok
        /// Warn: capture will stop soon.
        case low(freeBytes: Int64)
        /// Stop: not enough room for more frames and the checkpoint.
        case critical(freeBytes: Int64)
    }

    /// Free space unknown (nil) is treated as fine: the session reports `insufficientStorage` itself.
    public static func storage(freeBytes: Int64?) -> Storage {
        guard let freeBytes else { return .ok }
        if freeBytes < storageStopBytes { return .critical(freeBytes: freeBytes) }
        if freeBytes < storageWarningBytes { return .low(freeBytes: freeBytes) }
        return .ok
    }

    /// The battery per cent to warn about, or nil. `level` is `UIDevice.batteryLevel` (0…1, or
    /// negative when unknown).
    public static func lowBattery(level: Double, isCharging: Bool) -> Int? {
        guard level >= 0, !isCharging else { return nil }
        let percent = Int((level * 100).rounded())
        return percent <= lowBatteryPercent ? percent : nil
    }

    public enum Thermal: Equatable, Sendable {
        case none
        /// `.serious`: a non-blocking banner, preview quality is reduced.
        case banner
        /// `.critical`: pause until it cools down.
        case pause
    }

    /// Hot pauses at `.critical` and resumes only once the state is back to `.fair` or cooler
    /// (docs/05-design-review.md, fix 1): while paused, `.serious` keeps the pause.
    public static func thermal(_ state: CaptureThermalState, isPausedForHeat: Bool) -> Thermal {
        switch state {
        case .critical: .pause
        case .serious: isPausedForHeat ? .pause : .banner
        case .fair, .nominal: .none
        }
    }
}

/// Why the session is paused. Several can hold at once; the most important one is on screen, and
/// the session resumes only when none is left. Declaration order is the priority.
public enum CapturePauseReason: Int, CaseIterable, Comparable, Sendable {
    /// Free space fell below `CaptureLimits.storageStopBytes`: capture cannot go on.
    case storageFull
    /// `.critical` heat; clears on its own once cool.
    case overheated
    /// Another app holds the camera.
    case cameraBusy
    /// A phone call took the device away.
    case call
    /// The app went to the background during a capture.
    case background
    /// The person pressed pause.
    case user
    /// Briefly inactive (Control Center, a banner): resumes on its own.
    case inactive
    /// The tips sheet covers the camera: resumes when it closes.
    case tips

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

    /// Has its own screen over the camera (S09 pause, S29). Inactive and tips have none.
    public var hasScreen: Bool {
        switch self {
        case .inactive, .tips: false
        default: true
        }
    }
}

/// The set of pause reasons and how they clear.
public struct CapturePauses: Equatable, Sendable {
    public private(set) var reasons: Set<CapturePauseReason> = []

    public init(_ reasons: Set<CapturePauseReason> = []) {
        self.reasons = reasons
    }

    public var isPaused: Bool { !reasons.isEmpty }

    /// The reason whose screen is shown, if any.
    public var screen: CapturePauseReason? {
        reasons.filter(\.hasScreen).min()
    }

    public func contains(_ reason: CapturePauseReason) -> Bool {
        reasons.contains(reason)
    }

    public mutating func insert(_ reason: CapturePauseReason) {
        reasons.insert(reason)
    }

    public mutating func remove(_ reason: CapturePauseReason) {
        reasons.remove(reason)
    }

    /// «Продовжити» on the pause or the call screen: clears what the person can clear. Heat,
    /// a busy camera and a full disk stay.
    public mutating func continueByUser() {
        reasons.subtract([.user, .background, .call, .inactive])
    }

    /// The app is active again. A capture in progress waits for the person, who first has to get
    /// back into position (the call or pause screen); otherwise there is nothing to lose.
    public mutating func becameActive(isCapturing: Bool) {
        reasons.remove(.inactive)
        if !isCapturing {
            reasons.subtract([.background, .call])
        }
    }

    /// The camera is free again: a busy-camera pause becomes an ordinary one, so shots do not start
    /// while the person is away.
    public mutating func cameraBecameAvailable(isCapturing: Bool) {
        guard reasons.contains(.cameraBusy) else { return }
        reasons.remove(.cameraBusy)
        if isCapturing { reasons.insert(.user) }
    }
}
