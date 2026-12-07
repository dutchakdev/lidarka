import Foundation
import ScanCore
import Testing
@testable import Lidarka

/// The capture flow end to end on a fake session: the bundle, the steps, the passes, the review
/// and the status it leaves, cancelling and a failed session (docs/dev/capture.md).
@MainActor
@Suite("Capture flow", .timeLimit(.minutes(1)))
struct CaptureModelTests {
    // MARK: Start

    @Test func startCreatesACapturingBundleAndStartsTheSessionInIt() throws {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        let model = harness.makeModel()
        model.start()

        let bundle = try #require(model.bundle)
        let manifest = try bundle.readManifest()
        #expect(manifest.status == .capturing)
        #expect(manifest.mode == .object)
        #expect(manifest.device == CaptureHarness.device)
        #expect(!manifest.name.isEmpty)
        #expect(model.defaultName == manifest.name)
        #expect(harness.fake.imagesDirectory == bundle.imagesURL)
        #expect(harness.fake.checkpointDirectory == bundle.checkpointURL)
        #expect(harness.fake.count("start") == 1)
        #expect(model.isSessionAlive)
        #expect(model.step == .starting)
        #expect(model.showsCamera)
    }

    @Test func theSessionsEventsArriveThroughItsStream() async {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        let model = harness.makeModel()
        model.start()
        harness.fake.send(.state(.ready))
        #expect(await waitUntil { model.step == .aiming })
        model.tearDown()
    }

    @Test func emptyLeftoversAreRemovedAndCapturesWithFramesKept() throws {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        try FileManager.default.createDirectory(at: harness.root, withIntermediateDirectories: true)
        let date = Date(timeIntervalSince1970: 1_796_000_000)
        let empty = try ScanBundle.create(
            in: harness.root,
            manifest: .newCapture(name: "Empty", mode: .object, device: CaptureHarness.device, at: date))
        let withFrames = try ScanBundle.create(
            in: harness.root,
            manifest: .newCapture(name: "Crashed", mode: .object, device: CaptureHarness.device, at: date))
        try CaptureFixtures.writeFrames(2, into: withFrames.imagesURL)

        let model = harness.makeModel()
        model.start()

        #expect(!FileManager.default.fileExists(atPath: empty.root.path))
        #expect(FileManager.default.fileExists(atPath: withFrames.root.path))
        #expect(model.bundle.map { FileManager.default.fileExists(atPath: $0.root.path) } == true)
    }

    @Test func notEnoughSpaceDoesNotStartUntilThereIs() {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        harness.world.freeBytes = 120_000_000
        let model = harness.makeModel()
        model.start()
        #expect(model.step == .noRoom(freeBytes: 120_000_000))
        #expect(model.bundle == nil)
        #expect(harness.fake.calls.isEmpty)

        harness.world.freeBytes = 4_000_000_000
        model.retryStart()
        #expect(model.step == .starting)
        #expect(model.bundle != nil)
        #expect(harness.fake.count("start") == 1)
    }

    @Test func noRoomBackToTheLibraryClosesWithoutAScan() {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        harness.world.freeBytes = 1
        let model = harness.makeModel()
        model.start()
        model.discard()
        #expect(model.step == .closed)
        #expect(harness.recorder.closed == [nil])
    }

    // MARK: S06–S08

    @Test func tipsOpenByThemselvesTheFirstTimeAndPauseTheCamera() {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        let model = harness.aiming(settings: CaptureSettings(tipsDismissed: false))
        #expect(model.step == .aiming)
        #expect(model.showsTips)
        #expect(harness.fake.lastPauseCall == "pause")
        #expect(model.pauseScreen == nil)

        model.setTipsVisible(false)
        #expect(!model.showsTips)
        #expect(harness.fake.lastPauseCall == "resume")

        // Not again in this capture, even when the session is ready again (after a flip).
        model.handle(.state(.ready))
        #expect(!model.showsTips)
    }

    @Test func dismissedTipsStayClosed() {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        let model = harness.aiming()
        #expect(!model.showsTips)
        #expect(harness.fake.count("pause") == 0)
    }

    @Test func theModeChangesBeforeTheFirstShotOnly() throws {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        let model = harness.aiming()
        model.selectMode(.area)
        #expect(model.mode == .area)
        #expect(model.hint == .areaOverlap)
        #expect(model.haptic?.haptic == .selection)
        #expect(try harness.manifest(of: model).mode == .area)

        model.shutter()
        #expect(harness.fake.count("startCapturing") == 1)
        model.handle(.state(.capturing))
        model.handle(.shots(1))
        #expect(model.isModeLocked)
        model.selectMode(.object)
        #expect(model.mode == .area)
    }

    @Test func aModeThisDeviceLacksCannotBeSelected() {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        let model = harness.makeModel(modes: [.object])
        model.start()
        model.handle(.state(.ready))
        model.selectMode(.area)
        #expect(model.mode == .object)
    }

    @Test func noSurfaceUnderTheReticleShowsAChip() {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        let model = harness.aiming()
        harness.fake.detects = false
        model.shutter()
        #expect(model.step == .aiming)
        #expect(model.chip == .objectNotDetected)
        #expect(harness.recorder.announcements.last?.text.isEmpty == false)
    }

    @Test func noBoxSwitchesToAnArea() throws {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        let model = harness.aiming()
        model.shutter()
        model.handle(.state(.detecting))
        #expect(model.step == .detecting)
        #expect(model.hint == .adjustBox)

        model.switchToArea()
        #expect(harness.fake.count("resetDetection") == 1)
        #expect(model.mode == .area)
        #expect(model.step == .aiming)
        #expect(try harness.manifest(of: model).mode == .area)
    }

    // MARK: S09

    @Test func capturingRecordsProgressInTheBundle() throws {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        let model = harness.capturing()
        #expect(model.step == .capturing)
        #expect(model.maximumShots == 200)
        // A pass without shots does not count yet.
        #expect(try harness.manifest(of: model).capture == CaptureStats(frames: 0, passes: 0, durationSeconds: 0))

        harness.world.now += 30
        model.handle(.shots(10))
        #expect(try harness.manifest(of: model).capture?.frames == 0)
        model.handle(.shots(26))
        let stats = try #require(try harness.manifest(of: model).capture)
        #expect(stats.frames == 26)
        #expect(stats.durationSeconds == 30)
        #expect(try harness.manifest(of: model).status == .capturing)
    }

    @Test func eachShotTicksWhenTheSettingAllowsIt() {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        let model = harness.capturing()
        model.handle(.shots(1))
        #expect(model.haptic?.haptic == .shot)

        let quiet = CaptureHarness()
        defer { quiet.cleanUp() }
        let silent = quiet.makeModel(settings: CaptureSettings(shotHaptics: false, tipsDismissed: true))
        silent.start()
        silent.handle(.state(.ready))
        silent.shutter()
        silent.handle(.state(.detecting))
        silent.startCapture()
        silent.handle(.state(.capturing))
        silent.handle(.shots(1))
        #expect(silent.haptic?.haptic != .shot)
    }

    @Test func theChipIsTheMostImportantIssue() {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        let model = harness.capturing()
        model.handle(.feedback([.movingTooFast, .tooDark], notFlippable: false))
        #expect(model.chip == .tooDark)
        // Too dark blocks the capture: the error haptic.
        #expect(model.haptic?.haptic == .error)
        #expect(harness.recorder.announcements.last?.isImportant == true)

        model.handle(.tracking(isNormal: false))
        harness.world.now += 2
        model.handle(.feedback([.movingTooFast], notFlippable: false))
        #expect(model.chip == .trackingLost)
    }

    @Test func manualShotsGoThroughTheShutter() {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        let model = harness.capturing()
        model.setAutoCapture(false)
        #expect(!harness.fake.isAutoCaptureEnabled)
        model.shutter()
        #expect(harness.fake.count("requestImageCapture") == 1)

        model.setAutoCapture(true)
        model.shutter()
        #expect(harness.fake.count("requestImageCapture") == 1)
    }

    @Test func autoCaptureStartsFromTheSetting() {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        let model = harness.makeModel(settings: CaptureSettings(autoCapture: false, tipsDismissed: true))
        model.start()
        #expect(!model.isAutoCapture)
        #expect(!harness.fake.isAutoCaptureEnabled)
    }

    @Test func pauseAndContinue() {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        let model = harness.capturing()
        model.handle(.shots(12))
        model.pauseByUser()
        #expect(model.pauseScreen == .user)
        #expect(!model.showsCamera)
        #expect(harness.fake.lastPauseCall == "pause")

        model.continueCapture()
        #expect(model.pauseScreen == nil)
        #expect(model.showsCamera)
        #expect(harness.fake.lastPauseCall == "resume")
        #expect(harness.recorder.announcements.last?.text == String(localized: CaptureL10n.captureResumed))
    }

    @Test func magicTapTogglesThePause() {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        let model = harness.capturing()
        model.togglePause()
        #expect(model.pauseScreen == .user)
        model.togglePause()
        #expect(model.pauseScreen == nil)
    }

    // MARK: HUD counter, ring, lasting hints

    @Test func theCounterShowsTheShotsAndTheLimitOnlyNearIt() {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        let model = harness.capturing()
        model.handle(.shots(16))
        #expect(model.shotCounter == .count(16))
        #expect(String(localized: CaptureL10n.text(of: model.shotCounter)) == String(localized: CaptureL10n.framesCount(16)))
        model.handle(.shots(170))
        #expect(model.shotCounter == .nearLimit(shots: 170, remaining: 30))
        #expect(CaptureL10n.accessibilityText(of: model.shotCounter).contains(String(localized: CaptureL10n.framesCount(170))))
        model.handle(.shots(200))
        #expect(model.shotCounter == .atLimit(200))
        #expect(model.chip == .shotLimitReached)
    }

    @Test func anObjectHasNoRingAndAnAreaFillsItsLimit() {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        let object = harness.capturing()
        object.handle(.shots(150))
        #expect(object.progress == nil)
        // No quarter announcements without a ring.
        #expect(!harness.recorder.announcements.contains { $0.text.contains("%") })

        let other = CaptureHarness()
        defer { other.cleanUp() }
        let area = other.capturing(mode: .area)
        area.handle(.shots(50))
        #expect(area.progress == 0.25)
        #expect(other.recorder.announcements.last?.text == String(localized: CaptureL10n.progressAnnouncement(25)))
    }

    @Test func aLastingProblemBecomesOneHintInPlaceOfTheChip() {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        let model = harness.capturing()
        model.handle(.shots(5))
        model.handle(.feedback([.lowLight], notFlippable: false))
        #expect(model.chip == .lowLight)
        #expect(model.guidance == nil)

        harness.world.now += CaptureGuidanceTracker.persistAfter
        model.refreshGuidance()
        #expect(model.guidance == CaptureGuidance(issue: .lowLight))
        #expect(model.visibleChip == nil)
        let spoken = String(localized: CaptureL10n.title(of: CaptureGuidance(issue: .lowLight)))
        #expect(harness.recorder.announcements.last?.text.hasPrefix(spoken) == true)

        // A blocking problem the hint is not about still shows its chip.
        model.handle(.tracking(isNormal: false))
        #expect(model.visibleChip == .trackingLost)
        model.handle(.tracking(isNormal: true))

        // Fixed: gone once the problem has been away for the gap tolerance.
        model.handle(.feedback([], notFlippable: false))
        #expect(model.guidance != nil)
        harness.world.now += CaptureGuidanceTracker.gapTolerance
        model.refreshGuidance()
        #expect(model.guidance == nil)
    }

    /// The journal's case: the object is not found while capturing, so no shots come. The chip does
    /// not cover `objectNotDetected` in S09; the hint does, then says shots have stalled.
    @Test func theObjectNotFoundWhileCapturingIsExplainedThenTheStall() {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        let model = harness.capturing()
        model.handle(.shots(16))
        model.handle(.feedback([.objectNotDetected], notFlippable: false))
        #expect(model.chip == nil)

        harness.world.now += CaptureGuidanceTracker.persistAfter
        model.refreshGuidance()
        #expect(model.guidance == CaptureGuidance(issue: .objectNotDetected))

        harness.world.now += CaptureGuidanceTracker.stallAfter - CaptureGuidanceTracker.persistAfter
        model.refreshGuidance()
        #expect(model.guidance == CaptureGuidance(issue: .objectNotDetected, isStalled: true))
        #expect(harness.recorder.announcements.last?.isImportant == true)
        #expect(harness.recorder.announcements.last?.text.hasPrefix(String(localized: CaptureL10n.noShotsTitle)) == true)

        // A shot: the stall is over, the problem still lasts.
        model.handle(.shots(17))
        #expect(model.guidance == CaptureGuidance(issue: .objectNotDetected))
    }

    @Test func noShotsWithoutACauseSaysToWalkAroundButManualShotsNeverStall() {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        let model = harness.capturing()
        harness.world.now += CaptureGuidanceTracker.stallAfter
        model.refreshGuidance()
        #expect(model.guidance == CaptureGuidance(issue: nil, isStalled: true))

        model.setAutoCapture(false)
        #expect(model.guidance == nil)
        harness.world.now += 60
        model.refreshGuidance()
        #expect(model.guidance == nil)
    }

    @Test func aPauseOrTheEndOfAPassClearsTheHint() {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        let model = harness.capturing()
        model.handle(.feedback([.tooClose], notFlippable: false))
        harness.world.now += CaptureGuidanceTracker.persistAfter
        model.refreshGuidance()
        #expect(model.guidance?.issue == .tooClose)
        model.pauseByUser()
        #expect(model.guidance == nil)
        model.continueCapture()
        #expect(model.guidance == nil)

        harness.world.now += CaptureGuidanceTracker.persistAfter
        model.refreshGuidance()
        #expect(model.guidance?.issue == .tooClose)
        model.endPass()
        #expect(model.guidance == nil)
    }

    // MARK: Passes (S10)

    @Test(.timeLimit(.minutes(1)))
    func anObjectTakesThreePassesFlippedOnceAndIsQueuedForProcessing() async throws {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        let model = harness.capturing()

        // Pass 1 completes: S10 offers a quick model without a bottom, or a flipped lap.
        model.handle(.shots(40))
        model.handle(.passCompleted(true))
        #expect(model.step == .betweenPasses)
        #expect(model.haptic?.haptic == .passCompleted)
        #expect(harness.fake.lastPauseCall == "pause")
        #expect(model.betweenPasses == BetweenPassesPlan(
            finishedPass: 1, shotsInPass: 40, canFlip: true, remaining: 2,
            lap: .flip, otherLap: .higher, gap: .openBottom))

        // Flip: the session goes back to `.ready` for a new box.
        model.choose(.flip)
        #expect(harness.fake.count("beginNewScanPassAfterFlip") == 1)
        #expect(model.step == .aiming)
        #expect(model.hint == .layOnSide)
        #expect(model.passes.number == 2)
        #expect(harness.fake.lastPauseCall == "resume")
        model.handle(.state(.ready))
        model.shutter()
        model.handle(.state(.detecting))
        model.startCapture()
        model.handle(.state(.capturing))
        #expect(model.step == .capturing)

        // Pass 2 completes: the bottom is in; the object turns out not to be flippable again, so
        // the lap is one from higher up and flipping the quiet option.
        model.handle(.shots(80))
        model.handle(.feedback([], notFlippable: true))
        model.handle(.passCompleted(true))
        #expect(model.betweenPasses.lap == .higher)
        #expect(model.betweenPasses.otherLap == .flip)
        #expect(model.betweenPasses.gap == .lessDetail)
        model.choose(.higher)
        #expect(harness.fake.count("beginNewScanPass") == 1)
        #expect(model.step == .capturing)

        // Pass 3 completes: the plan is done, the full model.
        model.handle(.shots(120))
        model.handle(.passCompleted(true))
        #expect(model.betweenPasses.isPlanDone)
        #expect(model.betweenPasses.gap == .nothing)
        model.choose(.finish)
        #expect(model.step == .review)
        #expect(model.pointCloudView() != nil)
        #expect(model.reviewChoice == .onDevice)

        let bundle = try #require(model.bundle)
        try CaptureFixtures.writeFrames(5, into: bundle.imagesURL)
        model.reviewName = "  Vase  "
        model.save()
        #expect(model.step == .saving)
        #expect(harness.fake.count("finish") == 1)
        model.handle(.state(.finishing))
        model.handle(.state(.completed))
        #expect(await waitUntil { model.step == .closed })

        let manifest = try bundle.readManifest()
        #expect(harness.recorder.closed == [manifest.id])
        #expect(manifest.status == .processing)
        #expect(manifest.name == "Vase")
        #expect(manifest.capture?.frames == 5)
        #expect(manifest.capture?.passes == 3)
        #expect(manifest.failure == nil)
        #expect(CaptureFixtures.pixelSize(of: bundle.thumbnailURL) == CGSize(width: 512, height: 384))
    }

    @Test func endingAPassEarlyStillOffersTheNextOne() {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        let model = harness.capturing()
        model.handle(.shots(15))
        model.endPass()
        #expect(model.step == .betweenPasses)
        #expect(!model.passes.current.isComplete)
        #expect(model.betweenPasses.lap == .flip)
        #expect(model.betweenPasses.gap == .openBottom)
    }

    @Test func aQuickModelAfterOnePassGoesStraightToTheReview() {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        let model = harness.capturing()
        model.handle(.shots(16))
        model.handle(.passCompleted(true))
        model.choose(.finish)
        #expect(model.step == .review)
        #expect(model.passes.countForStats(totalShots: model.shots) == 1)
    }

    @Test func savingRightAfterAFlipStartsCapturingThenFinishes() async throws {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        let model = harness.capturing()
        model.handle(.shots(40))
        model.handle(.passCompleted(true))
        model.choose(.flip)
        model.handle(.state(.ready))
        // Shots exist, so the cancel dialog's «Завершити зйомку» goes to the review from S06.
        model.goToReview()
        #expect(model.step == .review)
        model.save()
        #expect(harness.fake.count("startCapturing") == 2)
        #expect(harness.fake.count("finish") == 0)
        model.handle(.state(.capturing))
        #expect(harness.fake.count("finish") == 1)
        model.handle(.state(.completed))
        #expect(await waitUntil { model.step == .closed })
    }

    @Test func addShotsFromTheReviewReturnsToTheRunningPass() {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        let model = harness.capturing(mode: .area)
        model.handle(.shots(30))
        model.goToReview()
        #expect(model.step == .review)
        #expect(model.canAddShots)
        model.addShots()
        #expect(model.step == .capturing)
        #expect(harness.fake.lastPauseCall == "resume")
    }

    @Test func addShotsAfterAFullLapGoesBackToThePassChoice() {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        let model = harness.capturing()
        model.handle(.shots(40))
        model.handle(.passCompleted(true))
        model.choose(.finish)
        model.addShots()
        #expect(model.step == .betweenPasses)
    }

    // MARK: Area, later

    @Test func anAreaIsOnePassAndCanBeKeptForLater() async throws {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        let model = harness.capturing(mode: .area)
        #expect(model.hint == nil)
        model.handle(.shots(60))
        model.handle(.passCompleted(true))
        #expect(model.step == .capturing)

        model.endPass()
        #expect(model.step == .review)
        model.reviewChoice = .later
        let bundle = try #require(model.bundle)
        try CaptureFixtures.writeFrames(3, into: bundle.imagesURL)
        let defaultName = model.defaultName
        model.save()
        model.handle(.state(.completed))
        #expect(await waitUntil { model.step == .closed })

        let manifest = try bundle.readManifest()
        #expect(manifest.status == .captured)
        #expect(manifest.mode == .area)
        #expect(manifest.name == defaultName)
        #expect(manifest.capture?.passes == 1)
        #expect(manifest.capture?.frames == 3)
    }

    @Test func theReviewDefaultComesFromSettings() {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        let model = harness.makeModel(settings: CaptureSettings(tipsDismissed: true, reviewDefault: .later))
        #expect(model.reviewChoice == .later)
    }

    // MARK: Cancel

    @Test func closingBeforeTheFirstShotDeletesTheBundleWithoutAsking() throws {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        let model = harness.aiming()
        let root = try #require(model.bundle).root
        #expect(!model.needsCancelConfirmation)
        model.discard()
        #expect(harness.fake.count("cancel") == 1)
        model.handle(.state(.failed(.cancelled)))
        #expect(!FileManager.default.fileExists(atPath: root.path))
        #expect(harness.recorder.closed == [nil])
        #expect(model.step == .closed)
    }

    @Test func cancellingAfterShotsDeletesTheBundle() throws {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        let model = harness.capturing()
        let bundle = try #require(model.bundle)
        try CaptureFixtures.writeFrames(4, into: bundle.imagesURL)
        model.handle(.shots(4))
        #expect(model.needsCancelConfirmation)
        model.discard()
        model.discard()
        #expect(harness.fake.count("cancel") == 1)
        model.handle(.state(.failed(.cancelled)))
        #expect(!FileManager.default.fileExists(atPath: bundle.root.path))
        #expect(harness.recorder.closed == [nil])
    }

    @Test func cancellingDoesNotWaitForeverForTheSession() async throws {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        let model = harness.capturing()
        let root = try #require(model.bundle).root
        model.discard()
        #expect(await waitUntil(timeout: .seconds(6)) { model.step == .closed })
        #expect(!FileManager.default.fileExists(atPath: root.path))
        #expect(harness.recorder.closed == [nil])
    }

    // MARK: Session failure

    @Test func aFailedSessionKeepsItsFramesAndCanStillBeSaved() async throws {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        let model = harness.capturing()
        let bundle = try #require(model.bundle)
        try CaptureFixtures.writeFrames(2, into: bundle.imagesURL)
        try Data("partial".utf8).write(to: bundle.checkpointURL.appending(path: "state.bin"))
        model.handle(.shots(2))
        model.handle(.state(.failed(.sensorFailed)))

        #expect(model.step == .failed(.sensorFailed))
        #expect(!model.isSessionAlive)
        #expect(model.framesAtFailure == 2)
        #expect(try bundle.readManifest().status == .capturing)
        #expect(!model.showsCamera)

        model.keepFramesAfterFailure()
        #expect(model.step == .review)
        #expect(model.pointCloudView() == nil)
        #expect(!model.canAddShots)
        model.save()
        #expect(await waitUntil { model.step == .closed })

        let manifest = try bundle.readManifest()
        #expect(manifest.status == .processing)
        #expect(manifest.failure?.code == CaptureFailureCode.interrupted)
        #expect(manifest.failure?.message == "sensorFailed")
        #expect(manifest.capture?.frames == 2)
        #expect(manifest.capture?.passes == 1)
        let checkpoint = try FileManager.default.contentsOfDirectory(atPath: bundle.checkpointURL.path)
        #expect(checkpoint.isEmpty)
        #expect(FileManager.default.fileExists(atPath: bundle.thumbnailURL.path))
        #expect(harness.recorder.closed == [manifest.id])
    }

    @Test func aFailureBeforeAnyFrameCanOnlyClose() throws {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        let model = harness.aiming()
        let root = try #require(model.bundle).root
        model.handle(.state(.failed(.trackingFailed)))
        #expect(model.framesAtFailure == 0)
        model.keepFramesAfterFailure()
        #expect(model.step == .failed(.trackingFailed))
        model.discard()
        #expect(!FileManager.default.fileExists(atPath: root.path))
        #expect(harness.recorder.closed == [nil])
    }

    @Test func anUnwritableLibraryFailsWithoutCrashing() throws {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        // A file where the library folder should be.
        try FileManager.default.createDirectory(
            at: harness.root.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: harness.root)
        let model = harness.makeModel()
        model.start()
        guard case .failed(.other) = model.step else {
            Issue.record("expected a failure, got \(model.step)")
            return
        }
        #expect(model.problem != nil)
        #expect(harness.fake.calls.isEmpty)
    }
}
