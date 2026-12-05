import Foundation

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
