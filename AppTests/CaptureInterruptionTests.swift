import Foundation
import ScanCore
import Testing
@testable import Lidarka

/// S29 on the model: what pauses the session, what is shown, and what brings it back.
@MainActor
@Suite("Capture interruptions")
struct CaptureInterruptionTests {
    @Test func backgroundPausesAndWaitsForThePersonOnReturn() throws {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        let model = harness.capturing()
        model.handle(.shots(30))

        model.scenePhaseChanged(.inactive)
        #expect(harness.fake.lastPauseCall == "pause")
        #expect(model.pauseScreen == nil)
        model.scenePhaseChanged(.background)
        #expect(model.pauseScreen == .background)
        #expect(try harness.manifest(of: model).capture?.frames == 30)

        model.scenePhaseChanged(.active)
        #expect(model.pauseScreen == .background)
        #expect(harness.fake.lastPauseCall == "pause")
        model.continueCapture()
        #expect(model.pauseScreen == nil)
        #expect(harness.fake.lastPauseCall == "resume")
    }

    @Test func controlCenterAloneResumesByItself() {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        let model = harness.capturing()
        model.scenePhaseChanged(.inactive)
        model.scenePhaseChanged(.active)
        #expect(model.pauseScreen == nil)
        #expect(harness.fake.lastPauseCall == "resume")
    }

    @Test func aCallInTheForegroundShowsTheCallScreen() {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        let model = harness.capturing()
        model.callChanged(isActive: true)
        #expect(model.pauseScreen == .call)
        #expect(!model.showsCamera)
        model.continueCapture()
        #expect(model.pauseScreen == nil)
    }

    @Test func aCallThatSentTheAppAwayComesBackAsTheCallScreen() {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        let model = harness.capturing()
        model.scenePhaseChanged(.inactive)
        model.scenePhaseChanged(.background)
        model.callChanged(isActive: true)
        model.callChanged(isActive: false)
        model.scenePhaseChanged(.active)
        #expect(model.pauseScreen == .call)
    }

    @Test func callsBeforeTheCaptureDoNotStopAnything() {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        let model = harness.aiming()
        model.callChanged(isActive: true)
        #expect(model.pauseScreen == nil)
    }

    @Test func seriousHeatIsABannerAndCriticalPausesUntilFair() {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        let model = harness.capturing()

        model.thermalStateChanged(.serious)
        #expect(model.showsThermalBanner)
        #expect(model.pauseScreen == nil)
        model.dismissThermalBanner()
        #expect(!model.showsThermalBanner)
        model.thermalStateChanged(.serious)
        #expect(!model.showsThermalBanner)

        model.thermalStateChanged(.critical)
        #expect(model.pauseScreen == .overheated)
        #expect(harness.fake.lastPauseCall == "pause")
        // Cooling to serious is not enough; there is no timer, the state decides.
        model.thermalStateChanged(.serious)
        #expect(model.pauseScreen == .overheated)
        model.continueCapture()
        #expect(model.pauseScreen == .overheated)
        model.thermalStateChanged(.fair)
        #expect(model.pauseScreen == nil)
        #expect(harness.fake.lastPauseCall == "resume")
        #expect(!model.showsThermalBanner)
    }

    @Test func coolingDoesNotOverrideTheUsersPause() {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        let model = harness.capturing()
        model.pauseByUser()
        model.thermalStateChanged(.critical)
        #expect(model.pauseScreen == .overheated)
        model.thermalStateChanged(.nominal)
        #expect(model.pauseScreen == .user)
        #expect(harness.fake.lastPauseCall == "pause")
    }

    @Test func lowBatteryWarnsUnlessCharging() {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        let model = harness.capturing()
        model.batteryChanged(level: 0.09, isCharging: false)
        #expect(model.lowBatteryPercent == 9)
        #expect(model.pauseScreen == nil)
        model.batteryChanged(level: 0.09, isCharging: true)
        #expect(model.lowBatteryPercent == nil)
        model.batteryChanged(level: -1, isCharging: false)
        #expect(model.lowBatteryPercent == nil)
    }

    @Test func lowStorageWarnsAndAFullDiskStopsSafely() throws {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        let model = harness.capturing()
        model.handle(.shots(50))

        model.freeSpaceChanged(800_000_000)
        #expect(model.storage == .low(freeBytes: 800_000_000))
        #expect(model.pauseScreen == nil)

        model.freeSpaceChanged(250_000_000)
        #expect(model.pauseScreen == .storageFull)
        #expect(harness.fake.lastPauseCall == "pause")
        #expect(try harness.manifest(of: model).capture?.frames == 50)
        model.continueCapture()
        #expect(model.pauseScreen == .storageFull)

        model.goToReview()
        #expect(model.step == .review)
        #expect(!model.canAddShots)
    }

    @Test func aBusyCameraWaitsForThePersonOnceFree() {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        let model = harness.capturing()
        model.cameraInterrupted(byOtherApp: true, bySystemPressure: false)
        #expect(model.pauseScreen == .cameraBusy)
        model.cameraInterruptionEnded()
        #expect(model.pauseScreen == .user)
        model.continueCapture()
        #expect(model.pauseScreen == nil)
    }

    @Test func retryingABusyCameraClearsItsScreen() {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        let model = harness.aiming()
        model.cameraInterrupted(byOtherApp: true, bySystemPressure: false)
        #expect(model.pauseScreen == .cameraBusy)
        model.retryCamera()
        #expect(model.pauseScreen == nil)
    }

    @Test func systemPressureIsTreatedAsHeat() {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        let model = harness.capturing()
        model.cameraInterrupted(byOtherApp: false, bySystemPressure: true)
        #expect(model.pauseScreen == .overheated)
        model.cameraInterruptionEnded()
        #expect(model.pauseScreen == nil)
    }

    @Test func pausesDoNotShowOverTheReview() {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        let model = harness.capturing()
        model.handle(.shots(40))
        model.goToReview()
        model.scenePhaseChanged(.background)
        #expect(model.pauseScreen == nil)
        #expect(model.step == .review)
    }

    @Test func trackingLostIsAnnouncedAsImportant() {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        let model = harness.capturing()
        model.handle(.tracking(isNormal: false))
        #expect(model.chip == .trackingLost)
        let last = harness.recorder.announcements.last
        #expect(last?.text == String(localized: CaptureL10n.issueTrackingLost))
        #expect(last?.isImportant == true)
    }

    @Test func progressIsAnnouncedByQuarters() {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        let model = harness.capturing(mode: .area)
        harness.fake.maximumShots = 100
        model.handle(.state(.capturing))
        model.handle(.shots(10))
        model.handle(.shots(26))
        let progress = harness.recorder.announcements.map(\.text)
        #expect(progress.contains(String(localized: CaptureL10n.progressAnnouncement(25))))
    }
}
