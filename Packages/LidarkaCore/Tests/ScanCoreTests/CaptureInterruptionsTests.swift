import Foundation
import Testing
@testable import ScanCore

@Suite("Capture interruptions: thresholds and pauses")
struct CaptureInterruptionsTests {
    @Test func storageWarnsBelowOneGigabyteAndStopsBelowThreeHundredMegabytes() {
        #expect(CaptureLimits.storage(freeBytes: nil) == .ok)
        #expect(CaptureLimits.storage(freeBytes: 5_000_000_000) == .ok)
        #expect(CaptureLimits.storage(freeBytes: 1_000_000_000) == .ok)
        #expect(CaptureLimits.storage(freeBytes: 999_999_999) == .low(freeBytes: 999_999_999))
        #expect(CaptureLimits.storage(freeBytes: 480_000_000) == .low(freeBytes: 480_000_000))
        #expect(CaptureLimits.storage(freeBytes: 300_000_000) == .low(freeBytes: 300_000_000))
        #expect(CaptureLimits.storage(freeBytes: 299_999_999) == .critical(freeBytes: 299_999_999))
        #expect(CaptureLimits.storage(freeBytes: 0) == .critical(freeBytes: 0))
    }

    @Test func batteryWarnsAtTenPercentUnlessCharging() {
        #expect(CaptureLimits.lowBattery(level: 0.5, isCharging: false) == nil)
        #expect(CaptureLimits.lowBattery(level: 0.11, isCharging: false) == nil)
        #expect(CaptureLimits.lowBattery(level: 0.10, isCharging: false) == 10)
        #expect(CaptureLimits.lowBattery(level: 0.09, isCharging: false) == 9)
        #expect(CaptureLimits.lowBattery(level: 0.09, isCharging: true) == nil)
        // Unknown (Simulator, monitoring off).
        #expect(CaptureLimits.lowBattery(level: -1, isCharging: false) == nil)
    }

    @Test func heatPausesAtCriticalAndResumesOnlyAtFair() {
        #expect(CaptureLimits.thermal(.nominal, isPausedForHeat: false) == .none)
        #expect(CaptureLimits.thermal(.fair, isPausedForHeat: false) == .none)
        #expect(CaptureLimits.thermal(.serious, isPausedForHeat: false) == .banner)
        #expect(CaptureLimits.thermal(.critical, isPausedForHeat: false) == .pause)
        // Cooling from critical: serious is not enough.
        #expect(CaptureLimits.thermal(.serious, isPausedForHeat: true) == .pause)
        #expect(CaptureLimits.thermal(.fair, isPausedForHeat: true) == .none)
        #expect(CaptureThermalState.fair < .serious)
    }

    @Test func theMostImportantPauseIsOnScreen() {
        var pauses = CapturePauses()
        #expect(!pauses.isPaused)
        #expect(pauses.screen == nil)
        pauses.insert(.tips)
        #expect(pauses.isPaused)
        #expect(pauses.screen == nil)
        pauses.insert(.user)
        #expect(pauses.screen == .user)
        pauses.insert(.call)
        #expect(pauses.screen == .call)
        pauses.insert(.overheated)
        #expect(pauses.screen == .overheated)
        pauses.insert(.storageFull)
        #expect(pauses.screen == .storageFull)
    }

    @Test func continuingClearsWhatThePersonCanClear() {
        var pauses = CapturePauses([.user, .background, .call, .overheated, .cameraBusy, .tips])
        pauses.continueByUser()
        #expect(pauses.reasons == [.overheated, .cameraBusy, .tips])
    }

    @Test func backFromTheBackgroundDuringACaptureWaitsForThePerson() {
        var capturing = CapturePauses([.inactive, .background])
        capturing.becameActive(isCapturing: true)
        #expect(capturing.reasons == [.background])
        #expect(capturing.screen == .background)

        var aiming = CapturePauses([.inactive, .background, .call])
        aiming.becameActive(isCapturing: false)
        #expect(!aiming.isPaused)

        var glance = CapturePauses([.inactive])
        glance.becameActive(isCapturing: true)
        #expect(!glance.isPaused)
    }

    @Test func aFreedCameraBecomesAnOrdinaryPauseWhileCapturing() {
        var pauses = CapturePauses([.cameraBusy])
        pauses.cameraBecameAvailable(isCapturing: true)
        #expect(pauses.reasons == [.user])
        var aiming = CapturePauses([.cameraBusy])
        aiming.cameraBecameAvailable(isCapturing: false)
        #expect(!aiming.isPaused)
        var untouched = CapturePauses([.tips])
        untouched.cameraBecameAvailable(isCapturing: true)
        #expect(untouched.reasons == [.tips])
    }
}

@Suite("Capture naming")
struct CaptureNamingTests {
    // 2026-12-05 14:32 in Kyiv (UTC+2).
    static let date = Date(timeIntervalSince1970: 1_796_473_920)
    static let kyiv = TimeZone(identifier: "Europe/Kyiv") ?? TimeZone(secondsFromGMT: 7200)!

    @Test func theDefaultNameIsThePrefixDayMonthAndTime() {
        let uk = CaptureNaming.defaultName(prefix: "Скан", date: Self.date, locale: Locale(identifier: "uk_UA"), timeZone: Self.kyiv)
        #expect(uk.hasPrefix("Скан 5"))
        #expect(uk.contains("14:32"))
        #expect(uk.contains("гр"))
        let en = CaptureNaming.defaultName(prefix: "Scan", date: Self.date, locale: Locale(identifier: "en_GB"), timeZone: Self.kyiv)
        #expect(en.hasPrefix("Scan "))
        #expect(en.contains("Dec"))
        #expect(en.contains("14:32"))
    }

    @Test func theEnteredNameIsCleanedUp() {
        #expect(CaptureNaming.finalName(entered: "  Ваза  ", fallback: "Скан") == "Ваза")
        #expect(CaptureNaming.finalName(entered: "Ваза\nсиня", fallback: "Скан") == "Ваза синя")
        #expect(CaptureNaming.finalName(entered: " \n ", fallback: "Скан 5 груд., 14:32") == "Скан 5 груд., 14:32")
        let long = String(repeating: "я", count: 200)
        #expect(CaptureNaming.finalName(entered: long, fallback: "x").count == CaptureNaming.maximumLength)
    }
}
