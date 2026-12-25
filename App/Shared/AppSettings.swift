import Foundation
import ScanCore

/// UserDefaults keys and defaults shared by the screens (Settings writes, capture and library
/// read). Use with `@AppStorage(AppSettings.Key.autoCapture) var auto = AppSettings.Default.autoCapture`.
enum AppSettings {
    enum Key {
        /// Onboarding (S02) finished.
        static let onboardingDone = "onboarding.done"
        /// Capture tips (S07) dismissed with «Більше не показувати».
        static let captureTipsDismissed = "capture.tipsDismissed"
        /// Automatic shots while capturing (else the shutter takes each frame).
        static let autoCapture = "capture.auto"
        /// The camera chosen for photos of a thing or of a place, by its zoom (`PhotoLens.zoom`); none = the app's choice.
        static func photoLens(_ subject: PhotoSubject) -> String { "photos.lens.\(subject.rawValue)" }
        /// A light haptic per frame taken.
        static let shotHaptics = "capture.shotHaptics"
        /// Audio tones for coverage while capturing.
        static let coverageTones = "capture.coverageTones"
        /// Open the camera instead of the library at launch.
        static let openCameraOnLaunch = "launch.openCamera"
        /// Default processing quality: `ProcessingChoice.rawValue`.
        static let processingQuality = "processing.quality"
        /// Default export preset: `ExportPreset` raw value (export, step 5).
        static let exportPreset = "export.preset"
        /// Display and export units: `mm`, `cm`, `m`, `in`.
        static let units = "units"
        /// Appearance: `system`, `light`, `dark`.
        static let appearance = "appearance"
        /// Launches of the app so far, this one included (`AppSession`): the first is the first session.
        static let launches = "app.launches"
        // The library's support prompt (`SupportPrompt.Memory`, docs/dev/support-purchase.md).
        /// Times the prompt was closed (× or «Детальніше»).
        static let supportPromptDismissals = "support.prompt.dismissals"
        /// The last close, seconds since 1970; 0 = never.
        static let supportPromptLastDismissedAt = "support.prompt.lastDismissedAt"
        /// Own ready models at the last close.
        static let supportPromptReadyModels = "support.prompt.readyModelsAtDismissal"
        /// The person bought the supporter purchase at some point: no prompt ever again.
        static let supportPromptSupported = "support.prompt.supported"
    }

    enum Default {
        static let autoCapture = true
        static let shotHaptics = true
        static let coverageTones = false
        static let openCameraOnLaunch = false
        static let units = "mm"
        static let appearance = "system"
    }
}
