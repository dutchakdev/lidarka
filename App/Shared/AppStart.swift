import Foundation

/// Where the app opens. Normally the library (or onboarding the first time): the default value.
/// The internal screenshot mode (`App/Internal/ScreenshotFixture.swift`, docs/dev/screenshots.md)
/// starts it straight on a screen instead, so no test has to tap its way there.
struct AppStart: Equatable {
    /// The onboarding card shown first (0-based), when onboarding shows.
    var onboardingPage = 0
    /// The library's navigation path at launch.
    var path: [LibraryRoute] = []
    /// The scan whose details sheet is open at launch.
    var details: UUID?
    /// That details sheet opens scrolled down to «Версії моделі».
    var detailsShowsVersions = false
    /// The viewer of this scan opens its export sheet as soon as its model is shown.
    var export: UUID?
    /// The viewer of this scan opens «AI-обробка» as soon as its model is shown.
    var aiCleanup: AICleanupStart?
    /// The viewer of this scan opens «План» as soon as its model is shown.
    var plan: UUID?
    /// The viewer of this scan opens the editor's «Масштаб» with points marked at these places (shares
    /// of the view's width and height).
    var scale: UUID?
    var scaleMarks: [CGPoint] = []
    /// «Модель із фото» is open at launch, with these photos picked.
    var photos: [URL]?
    /// Its camera is open too, with these photos in its slots.
    var showsPhotoCamera = false
    /// The viewer turns the model once when it first shows it (S16); a still start for screenshots.
    var turntable = true
}

/// «AI-обробка» open at launch (the screenshot mode's AI screen): the scan, and the finished run its
/// sheet shows at once (`AICleanupModel.showFinished`); without one, the sheet as it opens.
struct AICleanupStart: Equatable {
    var scan: UUID
    var result: AICleanupResult?
}

/// The current time, for what the screens show («Сьогодні 14:32»). The screenshot mode pins it,
/// so the same fixture reads the same on every run.
enum AppClock {
    static var now: Date {
        #if DEBUG || LIDARKA_INTERNAL
        if let pinned = ScreenshotFixture.pinnedNow { return pinned }
        #endif
        return Date()
    }
}
