import Foundation
import LidarkaUI
import ScanCore

/// How processing reads: stage · percent · time left, failure reasons, holds. One wording for
/// S15, the library card, the Live Activity, notifications and VoiceOver.
enum ProcessingText {
    /// «Реконструкція · 42 % · ~3 хв»: the Live Activity's subtitle and VoiceOver.
    static func summary(_ progress: ProcessingProgress) -> String {
        var parts = [String(localized: progress.stage.uiStage.title), percent(progress.percent)]
        if let eta = eta(progress.remaining) {
            parts.append(eta)
        }
        return parts.joined(separator: " · ")
    }

    /// «~3 хв», «<1 хв»; nil while unknown.
    static func eta(_ remaining: TimeInterval?) -> String? {
        guard let minutes = ProcessingETA.displayMinutes(remaining) else { return nil }
        return minutes == 0 ? String(localized: "<1 min") : String(localized: "~\(minutes) min")
    }

    /// The time left as `ProgressStages` takes it, so it shows the same minutes.
    static func etaDuration(_ remaining: TimeInterval?) -> Duration? {
        ProcessingETA.displayMinutes(remaining).map { .seconds($0 * 60) }
    }

    /// «42 %» in the reader's locale.
    static func percent(_ value: Int) -> String {
        (Double(value) / 100).formatted(.percent.precision(.fractionLength(0)))
    }
}

extension ReconstructionStage {
    /// The design system's stage (same four, same order).
    var uiStage: ProcessingStage {
        ProcessingStage(rawValue: rawValue) ?? .frames
    }
}

extension ProcessingFailureCode {
    /// The person's reason (sheet 12: «Замало кадрів з перекриттям. Доснімемо?»).
    func reason(for mode: CaptureMode) -> LocalizedStringResource {
        switch self {
        // Nothing to add shots to: the photos were taken elsewhere.
        case .notEnoughImages where mode == .photos:
            "The photos overlap too little. Make a new model with more of them."
        case .reconstructionFailed: "Couldn't build a model from these frames."
        case .notEnoughImages: "Not enough overlapping shots. Add more?"
        case .outOfMemory: "This scan needs more memory than the device could give."
        case .interrupted: "Processing kept stopping before it finished."
        case .insufficientStorage: "Not enough free space to build the model."
        case .unsupported: "This device can't build models."
        }
    }
}

extension ProcessingHold {
    var title: LocalizedStringResource {
        switch self {
        case .thermal: "Paused: the device is hot"
        case .lowPower: "Paused: Low Power Mode"
        case .background: "Continues when Lidarka is open"
        }
    }

    var message: LocalizedStringResource {
        switch self {
        case .thermal: "We'll continue once it cools down."
        case .lowPower: "Processing takes a lot of power."
        case .background: "Processing picks up where it stopped."
        }
    }
}
