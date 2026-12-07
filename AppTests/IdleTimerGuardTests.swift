import Testing
@testable import Lidarka

/// The one owner of the screen's idle timer: capture and processing hold it each for their own reason.
@MainActor
@Suite("Idle timer guard")
struct IdleTimerGuardTests {
    @Test func theScreenStaysOnWhileAnyReasonHoldsIt() {
        let log = ScreenLog()
        let screen = IdleTimerGuard { log.applied.append($0) }
        #expect(!screen.keepsScreenOn)

        screen.hold(.capture)
        screen.hold(.processing)
        // The capture screen closes while a reconstruction runs: the screen stays on.
        screen.release(.capture)
        #expect(screen.keepsScreenOn)
        #expect(screen.holds(.processing))
        #expect(!screen.holds(.capture))
        // The queue empties: now it may dim.
        screen.release(.processing)
        #expect(!screen.keepsScreenOn)
        #expect(log.applied == [true, false])
    }

    @Test func repeatsAndStrayReleasesChangeNothing() {
        let log = ScreenLog()
        let screen = IdleTimerGuard { log.applied.append($0) }
        // Nothing held yet: the screen is already free to dim.
        screen.release(.processing)
        #expect(log.applied.isEmpty)

        screen.set(.labCapture, held: true)
        screen.set(.labCapture, held: true)
        screen.set(.labReconstruction, held: false)
        #expect(log.applied == [true])
        screen.set(.labCapture, held: false)
        screen.set(.labCapture, held: false)
        #expect(log.applied == [true, false])
        #expect(screen.reasons.isEmpty)
    }
}
