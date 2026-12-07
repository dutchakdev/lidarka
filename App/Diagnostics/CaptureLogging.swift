import Foundation
import ScanCore

/// The capture flow's records (docs/dev/diagnostics.md): which mode opened, the steps and pauses on
/// screen, and Object Capture's session (states, feedback, tracking, passes, failures). Feedback
/// changes are written at most once a second; shots every 25.
@MainActor
final class ObjectCaptureFlightRecorder {
    private let log = Log.objectCapture
    private let clock = ContinuousClock()
    private var issues: Set<CaptureIssue> = []
    private var lastFeedback: ContinuousClock.Instant?
    private var unloggedFeedback = 0
    private var isTrackingNormal = true
    private var shotsLogged = 0

    func event(_ event: CaptureSessionEvent) {
        switch event {
        case .state(let state):
            switch state {
            case .failed(let failure):
                let record = Self.record(of: failure)
                let message = record.level == .error ? Log.redact(failure.message) : ""
                log.log(record.level, record.event, message, ["failure": .string(Self.name(failure))])
            default:
                log.info("oc_state", "", ["state": .string(Self.name(state))])
            }
        case .feedback(let newIssues, let notFlippable):
            guard newIssues != issues else { return }
            issues = newIssues
            let now = clock.now
            if let lastFeedback, lastFeedback.duration(to: now) < .seconds(1) {
                unloggedFeedback += 1
                return
            }
            lastFeedback = now
            var fields: Log.Fields = [
                "issues": .string(newIssues.sorted().map(\.rawValue).joined(separator: " ")),
                "not_flippable": .bool(notFlippable),
            ]
            if unloggedFeedback > 0 {
                fields["unlogged"] = .int(unloggedFeedback)
                unloggedFeedback = 0
            }
            log.info("oc_feedback", "", fields)
        case .shots(let count):
            guard count / 25 > shotsLogged / 25 else { return }
            shotsLogged = count
            log.info("oc_shots", "", ["shots": .int(count)])
        case .passCompleted(let completed):
            log.info("oc_pass_completed", "", ["completed": .bool(completed)])
        case .canRequestImageCapture:
            break
        case .tracking(let isNormal):
            guard isNormal != isTrackingNormal else { return }
            isTrackingNormal = isNormal
            if isNormal {
                log.info("oc_tracking", "", ["normal": true])
            } else {
                log.warning("oc_tracking", "", ["normal": false])
            }
        }
    }

    /// How a session's end through `.failed` is written. The session confirms its own `cancel()`
    /// (the person cancelled, or the capture screen closed) as `.failed(.cancelled)`: that is
    /// `oc_cancelled` at `info`. Everything else is a real failure, `oc_failed` at `error`.
    nonisolated static func record(of failure: CaptureSessionFailure) -> (level: DiagnosticsLevel, event: String) {
        if case .cancelled = failure { return (.info, "oc_cancelled") }
        return (.error, "oc_failed")
    }

    static func name(_ state: CaptureSessionState) -> String {
        switch state {
        case .initializing: "initializing"
        case .ready: "ready"
        case .detecting: "detecting"
        case .capturing: "capturing"
        case .finishing: "finishing"
        case .completed: "completed"
        case .failed(let failure): "failed_" + name(failure)
        }
    }

    static func name(_ failure: CaptureSessionFailure) -> String {
        switch failure {
        case .cancelled: "cancelled"
        case .insufficientStorage: "insufficient_storage"
        case .sensorFailed: "sensor_failed"
        case .trackingFailed: "tracking_failed"
        case .directoryNotEmpty: "directory_not_empty"
        case .other: "other"
        }
    }
}

/// The capture screen's own records: the mode opened, the step and the pause screen on top.
enum CaptureFlowLog {
    static func opened(_ mode: CaptureMode) {
        Log.capture.info("capture_open", "", ["mode": .string(mode.rawValue)])
    }

    static func unavailable(_ mode: CaptureMode) {
        Log.capture.error("capture_unavailable", "the camera for this mode could not be made", ["mode": .string(mode.rawValue)])
    }

    @MainActor
    static func step(_ step: CaptureModel.Step, mode: CaptureMode, shots: Int) {
        var fields: Log.Fields = ["mode": .string(mode.rawValue), "step": .string(name(step)), "shots": .int(shots)]
        switch step {
        case .failed(let failure):
            fields["failure"] = .string(ObjectCaptureFlightRecorder.name(failure))
            Log.capture.error("capture_step", "", fields)
        case .noRoom(let free):
            fields["free_mb"] = .megabytes(free)
            Log.capture.warning("capture_step", "", fields)
        default:
            Log.capture.info("capture_step", "", fields)
        }
    }

    /// A lasting hint appeared or changed (`capture_hint`; `warning` when shots stall), or left
    /// (`capture_hint_end`).
    static func guidance(_ guidance: CaptureGuidance?, previous: CaptureGuidance?, mode: CaptureMode, shots: Int) {
        guard let guidance else {
            if let previous {
                Log.capture.info("capture_hint_end", "", [
                    "mode": .string(mode.rawValue), "issue": .string(previous.issue?.rawValue ?? "none"), "shots": .int(shots),
                ])
            }
            return
        }
        let fields: Log.Fields = [
            "mode": .string(mode.rawValue),
            "issue": .string(guidance.issue?.rawValue ?? "none"),
            "stalled": .bool(guidance.isStalled),
            "shots": .int(shots),
        ]
        if guidance.isStalled {
            Log.capture.warning("capture_hint", "", fields)
        } else {
            Log.capture.info("capture_hint", "", fields)
        }
    }

    static func pauseScreen(_ reason: CapturePauseReason?, mode: CaptureMode) {
        if let reason {
            Log.capture.info("capture_pause", "", ["mode": .string(mode.rawValue), "reason": .string(String(describing: reason))])
        } else {
            Log.capture.info("capture_resume", "", ["mode": .string(mode.rawValue)])
        }
    }

    @MainActor
    static func name(_ step: CaptureModel.Step) -> String {
        switch step {
        case .starting: "starting"
        case .aiming: "aiming"
        case .detecting: "detecting"
        case .capturing: "capturing"
        case .betweenPasses: "between_passes"
        case .review: "review"
        case .saving: "saving"
        case .failed: "failed"
        case .noRoom: "no_room"
        case .closed: "closed"
        }
    }
}
