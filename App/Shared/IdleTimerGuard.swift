import UIKit

/// The one owner of `UIApplication.isIdleTimerDisabled`: the screen stays on while any reason holds
/// it, and may dim again once the last one lets go. Capture and processing each hold their own
/// reason, so neither turns the screen off under the other (the capture's screen closing while a
/// reconstruction runs, or the queue finishing while the camera is open).
///
/// Nothing else sets the flag. Every hold has a release on each way out (closing, pausing, failing,
/// finishing): `ProcessingRunner` releases its reason whenever no job runs or the app leaves the
/// foreground.
@MainActor
final class IdleTimerGuard {
    enum Reason: String, CaseIterable, Sendable {
        /// The capture flow is on screen (Object Capture and Quick LiDAR).
        case capture
        /// `ProcessingRunner` runs a job in the foreground: Object Capture reconstruction on iPhone
        /// runs only there, and a dimmed, locked screen stalls it (docs/dev/processing.md).
        case processing
        /// The Object Capture lab (internal): its capture screen and its reconstructions.
        case labCapture
        case labReconstruction
        /// AI cleanup runs (`AICleanupModel`): Vision on every keyframe takes minutes.
        case aiCleanup
    }

    /// The app's: it drives `UIApplication.shared`.
    static let shared = IdleTimerGuard { UIApplication.shared.isIdleTimerDisabled = $0 }

    private(set) var reasons: Set<Reason> = []
    private let apply: @MainActor (Bool) -> Void
    /// Starts at the system's default: the screen may dim.
    private var applied = false

    /// `apply` receives whether the screen must stay on, once per change.
    init(apply: @escaping @MainActor (Bool) -> Void) {
        self.apply = apply
    }

    /// Whether some reason keeps the screen on.
    var keepsScreenOn: Bool { !reasons.isEmpty }

    func holds(_ reason: Reason) -> Bool { reasons.contains(reason) }

    func hold(_ reason: Reason) {
        set(reason, held: true)
    }

    func release(_ reason: Reason) {
        set(reason, held: false)
    }

    /// Holds or releases `reason`; repeating either changes nothing.
    func set(_ reason: Reason, held: Bool) {
        if held {
            reasons.insert(reason)
        } else {
            reasons.remove(reason)
        }
        let on = keepsScreenOn
        guard on != applied else { return }
        applied = on
        apply(on)
    }
}
