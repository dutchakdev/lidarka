import Foundation

/// A problem the capture HUD can show (S08, S09). The app maps Object Capture's feedback, the
/// camera tracking and the shot limit onto these; the HUD shows one at a time, the most important
/// first (brief §4.2: «темно» важливіше за «повільніше»).
///
/// Declaration order is the priority: earlier wins.
public enum CaptureIssue: String, CaseIterable, Sendable, Comparable {
    /// Camera tracking is lost; ARKit's coaching takes over (`cameraTracking != .normal`).
    case trackingLost
    /// `environmentTooDark`: nothing useful can be captured.
    case tooDark
    /// `movingTooFast`: frames blur.
    case movingTooFast
    /// `objectTooClose`.
    case tooClose
    /// `objectTooFar`.
    case tooFar
    /// `outOfFieldOfView`: the object left the frame.
    case outOfFrame
    /// `environmentLowLight`: still capturing, but worse.
    case lowLight
    /// `objectNotDetected`: before the box (S06, S08).
    case objectNotDetected
    /// The device's shot limit is reached (`overCapturing`, or shots ≥ the maximum).
    case shotLimitReached

    public static func < (lhs: CaptureIssue, rhs: CaptureIssue) -> Bool {
        lhs.priority < rhs.priority
    }

    /// 0 is the most important.
    public var priority: Int {
        Self.allCases.firstIndex(of: self) ?? Self.allCases.count
    }

    public var severity: CaptureIssueSeverity {
        switch self {
        case .trackingLost, .tooDark: .blocking
        case .movingTooFast, .tooClose, .tooFar, .outOfFrame, .lowLight: .warning
        case .objectNotDetected, .shotLimitReached: .info
        }
    }

    /// Whether the issue means anything at this point of the capture.
    public func applies(to stage: CaptureStage) -> Bool {
        switch self {
        case .trackingLost, .shotLimitReached:
            stage == .capturing
        case .objectNotDetected:
            stage != .capturing
        case .tooDark, .movingTooFast, .tooClose, .tooFar, .outOfFrame, .lowLight:
            true
        }
    }
}

/// How an issue looks and feels (FeedbackChip kinds, brief §10.8).
public enum CaptureIssueSeverity: Sendable {
    /// A hint on glass.
    case info
    /// Orange: fix it, capture goes on.
    case warning
    /// Capture is held until it is fixed.
    case blocking
}

/// The part of the capture that is on screen, for the issues that apply.
public enum CaptureStage: Sendable {
    /// S06: the camera, before the box (or freeform before the first shot).
    case aiming
    /// S08: the box around the object.
    case detecting
    /// S09: shots are being taken.
    case capturing
}

/// Haptics of the capture (brief §10.8). The app plays them when the setting allows.
public enum CaptureHaptic: Sendable, Equatable {
    /// A shot was taken: light tick (setting «shot haptics»).
    case shot
    /// A pass is complete: success.
    case passCompleted
    /// A new problem: warning, at most once per `CaptureFeedbackFilter.hapticInterval`.
    case warning
    /// A blocking problem: error, same limit.
    case error
    /// The mode switcher moved: selection.
    case selection
}

public enum CaptureFeedback {
    /// The one issue to show now: the most important of those that apply to the stage.
    public static func primary(of issues: Set<CaptureIssue>, stage: CaptureStage) -> CaptureIssue? {
        issues.filter { $0.applies(to: stage) }.min()
    }
}

/// Keeps the HUD calm: a chip stays at least `minimumDisplay` unless something more important
/// replaces it, and the warning haptic fires at most once per `hapticInterval` (brief §10.8).
public struct CaptureFeedbackFilter: Sendable, Equatable {
    public static let minimumDisplay: TimeInterval = 1.0
    public static let hapticInterval: TimeInterval = 2.0

    /// What the chip shows.
    public private(set) var shown: CaptureIssue?
    private var shownSince: Date?
    private var lastHaptic: Date?

    public init() {}

    /// What changed after an update.
    public struct Change: Equatable, Sendable {
        /// The chip changed to this new issue (nil: no change, or the chip went away).
        public var announced: CaptureIssue?
        /// The chip changed at all.
        public var changed: Bool
        public var haptic: CaptureHaptic?
        /// A lower-priority candidate waits for the hold time: call `update` again then.
        public var recheckAt: Date?

        public init(announced: CaptureIssue? = nil, changed: Bool = false, haptic: CaptureHaptic? = nil, recheckAt: Date? = nil) {
            self.announced = announced
            self.changed = changed
            self.haptic = haptic
            self.recheckAt = recheckAt
        }
    }

    /// Feeds the issue that should be shown now (`CaptureFeedback.primary`).
    public mutating func update(_ candidate: CaptureIssue?, at now: Date) -> Change {
        guard candidate != shown else { return Change() }
        if let shown, let since = shownSince {
            let outranks = candidate.map { $0 < shown } ?? false
            let heldUntil = since.addingTimeInterval(Self.minimumDisplay)
            if !outranks, now < heldUntil {
                return Change(recheckAt: heldUntil)
            }
        }
        shown = candidate
        shownSince = candidate == nil ? nil : now
        guard let candidate else { return Change(changed: true) }
        return Change(announced: candidate, changed: true, haptic: haptic(for: candidate, at: now))
    }

    /// Forgets the chip (a new stage starts, the capture pauses).
    public mutating func reset() {
        shown = nil
        shownSince = nil
    }

    private mutating func haptic(for issue: CaptureIssue, at now: Date) -> CaptureHaptic? {
        let kind: CaptureHaptic
        switch issue.severity {
        case .info: return nil
        case .warning: kind = .warning
        case .blocking: kind = .error
        }
        if let lastHaptic, now.timeIntervalSince(lastHaptic) < Self.hapticInterval {
            return nil
        }
        lastHaptic = now
        return kind
    }
}
