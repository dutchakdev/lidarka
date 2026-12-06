import Foundation
import Observation
import ScanCore
import SwiftUI

/// The defaults the flow reads from Settings (`AppSettings`).
struct CaptureSettings: Equatable, Sendable {
    var autoCapture = AppSettings.Default.autoCapture
    var shotHaptics = AppSettings.Default.shotHaptics
    var tipsDismissed = false
    var reviewDefault = CaptureReviewChoice.onDevice
}

/// A haptic to play. Each event is new, even for the same kind, so SwiftUI's trigger fires.
struct CaptureHapticEvent: Equatable, Sendable {
    let id: Int
    let haptic: CaptureHaptic
}

/// An info chip shown when there is no problem to report.
enum CaptureHint: Equatable, Sendable {
    /// S08 «Підлаштуй рамку».
    case adjustBox
    /// After «Перевернути»: lay the object on its side and frame it again.
    case layOnSide
    /// Area: several angles, ~70 % overlap (S13).
    case areaOverlap
}

/// The capture flow behind S06–S11 and S29: one Object Capture session, the scan bundle it writes
/// into, the passes, the pauses and the HUD's feedback. The session is behind
/// `CaptureSessionDriving`, so the whole flow runs in tests with a fake (docs/dev/capture.md).
@MainActor @Observable
final class CaptureModel {
    enum Step: Equatable {
        /// The session is starting; the camera warms up.
        case starting
        /// S06: the camera, the mode switcher; after a flip, framing the object again.
        case aiming
        /// S08: the box.
        case detecting
        /// S09: shots are being taken.
        case capturing
        /// S10: a pass ended.
        case betweenPasses
        /// S11: before `finish()`.
        case review
        /// `finish()` and writing the bundle.
        case saving
        /// The session failed; the frames taken so far are on disk.
        case failed(CaptureSessionFailure)
        /// Not enough free space to start (`CaptureLimits.storageStopBytes`).
        case noRoom(freeBytes: Int64)
        /// `onClose` was called.
        case closed
    }

    let libraryRoot: URL
    /// The modes the switcher offers (`CaptureModeMenu`).
    let modes: [CaptureMode]
    let device: CaptureDevice
    let settings: CaptureSettings

    private(set) var step: Step = .starting
    private(set) var mode: CaptureMode
    private(set) var bundle: ScanBundle?
    private(set) var manifest: ScanManifest?
    private(set) var shots = 0
    private(set) var maximumShots = 0
    private(set) var passes: CapturePasses
    private(set) var pauses = CapturePauses()
    /// The one chip (`CaptureFeedbackFilter`); on screen as `visibleChip`.
    private(set) var chip: CaptureIssue?
    private(set) var hint: CaptureHint?
    /// A lasting problem or stalled shots, with what to do (`CaptureGuidanceTracker`).
    private(set) var guidance: CaptureGuidance?
    private(set) var isAutoCapture: Bool
    private(set) var canRequestShot = false
    /// `.serious` heat, not dismissed.
    private(set) var showsThermalBanner = false
    private(set) var lowBatteryPercent: Int?
    private(set) var storage: CaptureLimits.Storage = .ok
    private(set) var haptic: CaptureHapticEvent?
    /// The session runs: between `start` and `.completed` / `.failed`.
    private(set) var isSessionAlive = false
    /// Frames on disk when the session failed.
    private(set) var framesAtFailure = 0
    /// The tips sheet (S07) is up.
    private(set) var showsTips = false
    /// The bundle could not be created or written.
    private(set) var problem: String?

    /// S11: the name field (empty means the default name) and the quality choice.
    var reviewName = ""
    var reviewChoice: CaptureReviewChoice

    private let driver: any CaptureSessionDriving
    private let now: () -> Date
    private let freeBytes: () -> Int64?
    private let announce: @MainActor (String, Bool) -> Void
    private let onHandOff: (CaptureMode) -> Void
    private let onClose: (UUID?) -> Void

    @ObservationIgnored private var sessionIssues: Set<CaptureIssue> = []
    @ObservationIgnored private var isTrackingNormal = true
    @ObservationIgnored private var detectionRefused = false
    @ObservationIgnored private var filter = CaptureFeedbackFilter()
    @ObservationIgnored private var guide = CaptureGuidanceTracker()
    @ObservationIgnored private var events: Task<Void, Never>?
    @ObservationIgnored private var recheck: Task<Void, Never>?
    @ObservationIgnored private var guidanceRecheck: Task<Void, Never>?
    @ObservationIgnored private var sessionState: CaptureSessionState = .initializing
    @ObservationIgnored private var isSessionPaused = false
    @ObservationIgnored private var startedCapturingAt: Date?
    @ObservationIgnored private var lastPersistedShots = 0
    @ObservationIgnored private var hapticCount = 0
    @ObservationIgnored private var isActive = true
    @ObservationIgnored private var callSeen = false
    @ObservationIgnored private var thermalState = CaptureThermalState.nominal
    @ObservationIgnored private var thermalBannerDismissed = false
    @ObservationIgnored private var tipsShown = false
    @ObservationIgnored private var isCancelling = false
    @ObservationIgnored private var finishWhenCapturing = false
    @ObservationIgnored private var failureRecord: ScanFailure?
    /// Object Capture's records for the developer report (docs/dev/diagnostics.md).
    @ObservationIgnored private let flight = ObjectCaptureFlightRecorder()

    init(
        libraryRoot: URL,
        modes: [CaptureMode],
        initialMode: CaptureMode,
        device: CaptureDevice,
        settings: CaptureSettings,
        driver: any CaptureSessionDriving,
        now: @escaping () -> Date = Date.init,
        freeBytes: @escaping () -> Int64? = { nil },
        announce: @escaping @MainActor (String, Bool) -> Void = { _, _ in },
        onHandOff: @escaping (CaptureMode) -> Void = { _ in },
        onClose: @escaping (UUID?) -> Void
    ) {
        self.libraryRoot = libraryRoot
        self.modes = modes
        self.device = device
        self.settings = settings
        self.driver = driver
        self.now = now
        self.freeBytes = freeBytes
        self.announce = announce
        self.onHandOff = onHandOff
        self.onClose = onClose
        mode = initialMode
        passes = CapturePasses(mode: initialMode)
        isAutoCapture = settings.autoCapture
        reviewChoice = settings.reviewDefault
    }

    // MARK: - Derived state

    /// Where the HUD is, for the issues that apply.
    var stage: CaptureStage? {
        switch step {
        case .aiming: .aiming
        case .detecting: .detecting
        case .capturing: .capturing
        default: nil
        }
    }

    /// The camera steps: S06, S08, S09 (and the warm-up).
    var isCameraStep: Bool {
        [.starting, .aiming, .detecting, .capturing].contains(step)
    }

    /// The pause or interruption screen over the camera, if any.
    var pauseScreen: CapturePauseReason? {
        isCameraStep && isSessionAlive ? pauses.screen : nil
    }

    /// `ObjectCaptureView` is on screen.
    var showsCamera: Bool {
        isSessionAlive && isCameraStep && pauseScreen == nil
    }

    /// The HUD's ring (`CaptureProgress`): nil for an object, whose progress is Object Capture's dial.
    var progress: Double? {
        CaptureProgress.ring(mode: mode, totalShots: shots, maximumShots: maximumShots)
    }

    /// The HUD's shot counter: the count, the limit only near it.
    var shotCounter: CaptureShotCounter {
        CaptureShotCounter(shots: shots, maximum: maximumShots)
    }

    /// The chip on screen. A lasting hint takes its place (one message at a time), unless the chip
    /// is a blocking problem the hint is not about.
    var visibleChip: CaptureIssue? {
        guard let guidance else { return chip }
        guard let chip, chip.severity == .blocking, chip != guidance.issue else { return nil }
        return chip
    }

    /// The step's info chip, when neither a problem nor a lasting hint is up.
    var visibleHint: CaptureHint? {
        guidance == nil ? hint : nil
    }

    /// The mode can change until the first shot of the first pass.
    var isModeLocked: Bool {
        shots > 0 || passes.number > 1 || startedCapturingAt != nil
    }

    /// S10's choices.
    var betweenPasses: BetweenPassesPlan {
        passes.betweenPasses(totalShots: shots)
    }

    /// The default name «Скан 5 груд., 14:32», written into the manifest at the start.
    var defaultName: String {
        manifest?.name ?? ""
    }

    /// Something would be lost by closing: ask first.
    var needsCancelConfirmation: Bool {
        shots > 0 || framesOnDisk > 0
    }

    var framesOnDisk: Int {
        bundle.map { CaptureFrames.count(in: $0.imagesURL) } ?? 0
    }

    /// S11 «Доснімати» is possible: the session lives and there is room.
    var canAddShots: Bool {
        guard isSessionAlive else { return false }
        if case .critical = storage { return false }
        return true
    }

    /// The point cloud for the review, while the session lives.
    func pointCloudView() -> AnyView? {
        isSessionAlive ? driver.pointCloudView() : nil
    }

    func cameraView() -> AnyView {
        driver.cameraView(hidesReticle: mode == .area)
    }

    // MARK: - Start

    /// Creates the bundle (`.capturing`) and starts the session writing into it.
    func start() {
        guard step == .starting, bundle == nil else { return }
        removeLeftovers()
        if case .critical(let free) = CaptureLimits.storage(freeBytes: freeBytes()) {
            step = .noRoom(freeBytes: free)
            return
        }
        let manifest = ScanManifest.newCapture(
            name: CaptureNaming.defaultName(
                prefix: String(localized: CaptureL10n.scanNamePrefix), date: now(), locale: .current),
            mode: mode, device: device, at: now())
        do {
            try FileManager.default.createDirectory(at: libraryRoot, withIntermediateDirectories: true)
            bundle = try ScanBundle.create(in: libraryRoot, manifest: manifest)
            self.manifest = manifest
        } catch {
            problem = String(describing: error)
            Log.capture.error("capture_bundle_failed", error: error, ["mode": .string(mode.rawValue)])
            step = .failed(.other(String(describing: error)))
            return
        }
        guard let bundle else { return }
        driver.isAutoCaptureEnabled = isAutoCapture
        let stream = driver.start(imagesDirectory: bundle.imagesURL, checkpointDirectory: bundle.checkpointURL)
        isSessionAlive = true
        events = Task { [weak self] in
            for await event in stream {
                self?.handle(event)
            }
        }
    }

    /// «Спробувати знову» after `noRoom`.
    func retryStart() {
        guard case .noRoom = step else { return }
        step = .starting
        start()
    }

    /// The screen went away: stop listening. A session that did not end leaves its bundle in
    /// `.capturing` for the library to recover.
    func tearDown() {
        events?.cancel()
        events = nil
        recheck?.cancel()
        guidanceRecheck?.cancel()
    }

    private func removeLeftovers() {
        for leftover in CaptureLeftovers.emptyCaptures(in: libraryRoot) {
            try? FileManager.default.removeItem(at: leftover.root)
        }
    }

    // MARK: - Session events

    func handle(_ event: CaptureSessionEvent) {
        flight.event(event)
        switch event {
        case .state(let state):
            handleState(state)
        case .feedback(let issues, let notFlippable):
            sessionIssues = issues
            if notFlippable { passes.discourageFlip() }
            refreshChip()
        case .shots(let count):
            handleShots(count)
        case .passCompleted(let completed):
            if completed { handlePassCompleted() }
        case .canRequestImageCapture(let canRequest):
            canRequestShot = canRequest
        case .tracking(let isNormal):
            isTrackingNormal = isNormal
            refreshChip()
        }
    }

    private func handleState(_ state: CaptureSessionState) {
        sessionState = state
        detectionRefused = false
        switch state {
        case .initializing:
            break
        case .ready:
            maximumShots = driver.maximumShots
            driver.isAutoCaptureEnabled = isAutoCapture
            if finishWhenCapturing {
                driver.startCapturing()
            } else if step == .starting || step == .detecting {
                step = .aiming
                hint = mode == .area ? .areaOverlap : nil
                showTipsTheFirstTime()
            }
        case .detecting:
            if finishWhenCapturing {
                driver.startCapturing()
            } else if step == .aiming {
                step = .detecting
                hint = .adjustBox
            }
        case .capturing:
            maximumShots = driver.maximumShots
            if finishWhenCapturing {
                finishWhenCapturing = false
                driver.finish()
            } else if [.starting, .aiming, .detecting].contains(step) {
                enterCapturing()
            }
        case .finishing:
            step = .saving
        case .completed:
            isSessionAlive = false
            Task { await finalize(failure: nil) }
        case .failed(let failure):
            isSessionAlive = false
            if isCancelling {
                discardBundle()
                return
            }
            framesAtFailure = framesOnDisk
            failureRecord = ScanFailure(code: CaptureFailureCode.interrupted, message: failure.message, at: now())
            step = .failed(failure)
        }
        reconcile()
    }

    private func enterCapturing() {
        step = .capturing
        hint = nil
        filter.reset()
        if startedCapturingAt == nil {
            startedCapturingAt = now()
            persistProgress()
        }
    }

    private func handleShots(_ count: Int) {
        let before = progress
        let isNewShot = count > shots
        shots = count
        guard step == .capturing else { return }
        if isNewShot {
            guide.shotTaken(at: now())
            if settings.shotHaptics { emit(.shot) }
        }
        if let before, let after = progress, let quarter = CaptureProgress.quarterCrossed(from: before, to: after) {
            announce(String(localized: CaptureL10n.progressAnnouncement(quarter)), false)
        }
        if count - lastPersistedShots >= 25 { persistProgress() }
        refreshChip()
    }

    private func handlePassCompleted() {
        guard mode == .object else { return }
        passes.markCurrentComplete()
        guard step == .capturing else { return }
        passes.endCurrent(totalShots: shots, complete: true)
        pauses.continueByUser()
        emit(.passCompleted)
        announce(String(localized: CaptureL10n.passDone(passes.number)), true)
        step = .betweenPasses
        persistProgress()
        reconcile()
    }

    // MARK: - Actions

    /// S06 switcher (also the swipe): only before the first shot.
    func selectMode(_ newMode: CaptureMode) {
        guard step == .aiming, !isModeLocked, modes.contains(newMode), newMode != mode else { return }
        if newMode == .quickLidar {
            handOff(to: newMode)
            return
        }
        mode = newMode
        passes = CapturePasses(mode: newMode)
        hint = newMode == .area ? .areaOverlap : nil
        updateManifest { try $0.switchCaptureMode(to: newMode) }
        emit(.selection)
        refreshChip()
    }

    /// The shutter: S06 starts the box (object) or the capture (area); in manual mode it takes a shot.
    func shutter() {
        switch step {
        case .aiming:
            if mode == .object {
                if driver.startDetecting() {
                    detectionRefused = false
                } else {
                    // No surface under the reticle: «Наведи на предмет».
                    detectionRefused = true
                    refreshChip()
                }
            } else {
                driver.startCapturing()
            }
        case .capturing where !isAutoCapture:
            driver.requestImageCapture()
        default:
            break
        }
    }

    /// S08 «Почати зйомку».
    func startCapture() {
        guard step == .detecting else { return }
        driver.startCapturing()
    }

    /// S08 «Без рамки — це ділянка».
    func switchToArea() {
        guard step == .detecting, !isModeLocked, modes.contains(.area) else { return }
        driver.resetDetection()
        mode = .area
        passes = CapturePasses(mode: .area)
        step = .aiming
        hint = .areaOverlap
        updateManifest { try $0.switchCaptureMode(to: .area) }
        emit(.selection)
        refreshChip()
    }

    func setAutoCapture(_ isOn: Bool) {
        isAutoCapture = isOn
        driver.isAutoCaptureEnabled = isOn
        // Manual shots never stall; back on automatic, the wait for a shot starts over.
        refreshGuidance()
    }

    /// S09 pause.
    func pauseByUser() {
        guard step == .capturing else { return }
        pauses.insert(.user)
        persistProgress()
        announce(String(localized: CaptureL10n.capturePaused), false)
        reconcile()
    }

    /// «Продовжити» on the pause and call screens; also Magic Tap.
    func continueCapture() {
        let wasPaused = pauseScreen != nil
        pauses.continueByUser()
        reconcile()
        if wasPaused, pauseScreen == nil {
            announce(String(localized: CaptureL10n.captureResumed), false)
        }
    }

    /// Magic Tap: pause or continue.
    func togglePause() {
        if pauseScreen == nil { pauseByUser() } else { continueCapture() }
    }

    /// «Спробувати знову» on the busy-camera screen.
    func retryCamera() {
        pauses.remove(.cameraBusy)
        reconcile()
    }

    /// «Завершити прохід» on the pause screen: S10 for an object, the review for an area.
    func endPass() {
        guard mode == .object, step == .capturing else {
            goToReview()
            return
        }
        passes.endCurrent(totalShots: shots, complete: passes.current.isComplete)
        pauses.continueByUser()
        step = .betweenPasses
        persistProgress()
        reconcile()
    }

    /// «Завершити» (HUD), «Завершити зйомку» (S10, low battery, full disk): to the review.
    func goToReview() {
        let canReview = step == .capturing || step == .betweenPasses
            || ((step == .aiming || step == .detecting) && shots > 0)
        guard isSessionAlive, canReview else { return }
        pauses.continueByUser()
        pauses.remove(.storageFull)
        step = .review
        persistProgress()
        reconcile()
    }

    /// S10.
    func choose(_ choice: BetweenPassesPlan.Choice) {
        guard step == .betweenPasses else { return }
        pauses.continueByUser()
        switch choice {
        case .flip:
            passes.begin(.flipped, totalShots: shots)
            driver.beginNewScanPassAfterFlip()
            step = .aiming
            hint = .layOnSide
        case .higher:
            passes.begin(.higher, totalShots: shots)
            driver.beginNewScanPass()
            step = .capturing
            hint = nil
        case .finish:
            step = .review
        }
        filter.reset()
        persistProgress()
        reconcile()
    }

    /// S11 «Доснімати»: another pass after a full dial, else back to the running one.
    func addShots() {
        guard step == .review, canAddShots else { return }
        if mode == .object, passes.current.isComplete, !passes.current.isRunning {
            step = .betweenPasses
        } else {
            passes.reopenCurrent()
            step = sessionState == .capturing ? .capturing : .aiming
        }
        reconcile()
    }

    /// S11 «Обробити» / «Зберегти».
    func save() {
        guard step == .review else { return }
        step = .saving
        guard isSessionAlive else {
            Task { await finalize(failure: failureRecord) }
            return
        }
        isSessionPaused = false
        driver.resume()
        switch sessionState {
        case .capturing:
            driver.finish()
        case .ready, .detecting:
            // After a flip the session waits for a box: shots resume freeform for a moment, then finish.
            finishWhenCapturing = true
            driver.startCapturing()
        default:
            break
        }
    }

    /// The session failed: «Зберегти зняте» goes to the review without the point cloud.
    func keepFramesAfterFailure() {
        guard case .failed = step, framesAtFailure > 0 else { return }
        step = .review
    }

    /// Cancel: the session stops, the bundle is deleted, `onClose(nil)`. Ask first when
    /// `needsCancelConfirmation`.
    func discard() {
        guard !isCancelling, step != .closed else { return }
        isCancelling = true
        guard isSessionAlive else {
            discardBundle()
            return
        }
        driver.cancel()
        // The session confirms with `.failed(.cancelled)`; do not wait for ever.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            self?.discardBundle()
        }
    }

    // MARK: - Tips

    func setTipsVisible(_ isVisible: Bool) {
        guard showsTips != isVisible else { return }
        showsTips = isVisible
        if isVisible { pauses.insert(.tips) } else { pauses.remove(.tips) }
        reconcile()
    }

    private func showTipsTheFirstTime() {
        guard !settings.tipsDismissed, !tipsShown, passes.number == 1 else { return }
        tipsShown = true
        setTipsVisible(true)
    }

    // MARK: - Interruptions (S29)

    func scenePhaseChanged(_ phase: ScenePhase) {
        switch phase {
        case .active:
            isActive = true
            pauses.becameActive(isCapturing: step == .capturing)
            if callSeen, pauses.contains(.background) {
                pauses.remove(.background)
                pauses.insert(.call)
            }
            callSeen = false
        case .inactive:
            isActive = false
            if isSessionAlive { pauses.insert(.inactive) }
        case .background:
            isActive = false
            if isSessionAlive {
                pauses.insert(.inactive)
                pauses.insert(.background)
                persistProgress()
            }
        @unknown default:
            break
        }
        reconcile()
    }

    /// A phone call started (CallKit): back in the app, the call screen offers to continue.
    func callChanged(isActive callIsActive: Bool) {
        guard callIsActive else { return }
        callSeen = true
        if isActive, step == .capturing, isSessionAlive {
            pauses.insert(.call)
            reconcile()
        }
    }

    func thermalStateChanged(_ state: CaptureThermalState) {
        thermalState = state
        switch CaptureLimits.thermal(state, isPausedForHeat: pauses.contains(.overheated)) {
        case .pause:
            pauses.insert(.overheated)
            showsThermalBanner = false
        case .banner:
            pauses.remove(.overheated)
            showsThermalBanner = !thermalBannerDismissed
        case .none:
            pauses.remove(.overheated)
            showsThermalBanner = false
            thermalBannerDismissed = false
        }
        reconcile()
    }

    func dismissThermalBanner() {
        thermalBannerDismissed = true
        showsThermalBanner = false
    }

    func batteryChanged(level: Double, isCharging: Bool) {
        lowBatteryPercent = CaptureLimits.lowBattery(level: level, isCharging: isCharging)
    }

    func freeSpaceChanged(_ bytes: Int64?) {
        storage = CaptureLimits.storage(freeBytes: bytes)
        if case .critical = storage, isSessionAlive, isCameraStep, step != .starting {
            pauses.insert(.storageFull)
            persistProgress()
            reconcile()
        }
    }

    /// The camera was taken (`AVCaptureSession.wasInterruptedNotification`): by another app, or by
    /// system pressure (heat).
    func cameraInterrupted(byOtherApp: Bool, bySystemPressure: Bool) {
        guard isSessionAlive else { return }
        if byOtherApp { pauses.insert(.cameraBusy) }
        if bySystemPressure { pauses.insert(.overheated) }
        reconcile()
    }

    func cameraInterruptionEnded() {
        pauses.cameraBecameAvailable(isCapturing: step == .capturing)
        thermalStateChanged(thermalState)
    }

    // MARK: - Session pause, chips, haptics

    /// Pauses the session while its camera view is not on screen (Apple: `pause()` when the view is
    /// hidden, e.g. help) and resumes it when nothing holds it.
    private func reconcile() {
        let live = isSessionAlive && [.aiming, .detecting, .capturing, .betweenPasses, .review].contains(step)
        if live {
            let shouldPause = pauses.isPaused || step == .betweenPasses || step == .review
            if shouldPause != isSessionPaused {
                isSessionPaused = shouldPause
                if shouldPause { driver.pause() } else { driver.resume() }
            }
        }
        refreshChip()
    }

    private func refreshChip() {
        recheck?.cancel()
        var candidate: CaptureIssue?
        if let stage, !isSessionPaused {
            var issues = sessionIssues
            if !isTrackingNormal { issues.insert(.trackingLost) }
            if maximumShots > 0, shots >= maximumShots { issues.insert(.shotLimitReached) }
            if detectionRefused { issues.insert(.objectNotDetected) }
            candidate = CaptureFeedback.primary(of: issues, stage: stage)
        } else {
            filter.reset()
        }
        let moment = now()
        let change = filter.update(candidate, at: moment)
        chip = filter.shown
        if let issue = change.announced {
            announce(String(localized: CaptureL10n.title(of: issue)), issue.severity == .blocking)
        }
        if let haptic = change.haptic { emit(haptic) }
        if let at = change.recheckAt {
            let delay = max(at.timeIntervalSince(moment), 0.05)
            recheck = Task { [weak self] in
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled else { return }
                self?.refreshChip()
            }
        }
        refreshGuidance()
    }

    /// Feeds the lasting-hint tracker with what the session reports; also runs when its recheck time
    /// comes, since a problem lasting or shots stalling happen with no new feedback.
    func refreshGuidance() {
        guidanceRecheck?.cancel()
        var issues = sessionIssues
        if !isTrackingNormal { issues.insert(.trackingLost) }
        let atLimit = maximumShots > 0 && shots >= maximumShots
        let moment = now()
        let change = guide.update(
            issues: issues,
            stage: isSessionPaused ? nil : stage,
            watchesShots: step == .capturing && isAutoCapture && !atLimit,
            at: moment)
        if change.changed { showGuidance(guide.shown) }
        if let at = change.recheckAt {
            let delay = max(at.timeIntervalSince(moment), 0.05)
            guidanceRecheck = Task { [weak self] in
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled else { return }
                self?.refreshGuidance()
            }
        }
    }

    private func showGuidance(_ next: CaptureGuidance?) {
        let previous = guidance
        guidance = next
        CaptureFlowLog.guidance(next, previous: previous, mode: mode, shots: shots)
        // VoiceOver hears a new problem and the moment shots stall, not a stall ending.
        guard let next, next.issue != previous?.issue || (next.isStalled && previous?.isStalled != true) else { return }
        let text = String(localized: CaptureL10n.title(of: next)) + ". " + String(localized: CaptureL10n.message(of: next))
        announce(text, next.isStalled || next.issue?.severity == .blocking)
    }

    private func emit(_ kind: CaptureHaptic) {
        hapticCount += 1
        haptic = CaptureHapticEvent(id: hapticCount, haptic: kind)
    }

    // MARK: - Bundle

    private var duration: Double? {
        startedCapturingAt.map { max(now().timeIntervalSince($0), 0).rounded() }
    }

    private var currentStats: CaptureStats {
        CaptureStats(frames: shots, passes: passes.countForStats(totalShots: shots), durationSeconds: duration)
    }

    /// While capturing: a crash leaves a bundle that says how much it holds.
    private func persistProgress() {
        let stats = currentStats
        updateManifest { try $0.recordCaptureProgress(stats) }
        lastPersistedShots = shots
    }

    private func updateManifest(_ change: (inout ScanManifest) throws -> Void) {
        guard let bundle, var manifest else { return }
        do {
            try change(&manifest)
            try bundle.write(manifest)
            self.manifest = manifest
        } catch {
            problem = String(describing: error)
        }
    }

    /// The capture is over: thumbnail, final manifest, `onClose(id)`. A failure to write keeps the
    /// bundle in `.capturing`, which the library recovers.
    private func finalize(failure: ScanFailure?) async {
        guard let bundle, let manifest, step != .closed else {
            close(nil)
            return
        }
        passes.endCurrent(totalShots: shots, complete: passes.current.isComplete)
        let images = CaptureFrames.imageFiles(in: bundle.imagesURL)
        let stats = CaptureStats(
            frames: images.count,
            passes: max(passes.countForStats(totalShots: shots), images.isEmpty ? 0 : 1),
            durationSeconds: duration)
        if let index = CaptureFrames.thumbnailIndex(frameCount: images.count) {
            await CaptureThumbnail.write(from: images[index], to: bundle.thumbnailURL)
        }
        if failure != nil {
            // A checkpoint cut short could mislead reconstruction; without it the frames still work.
            try? FileManager.default.removeItem(at: bundle.checkpointURL)
            try? FileManager.default.createDirectory(at: bundle.checkpointURL, withIntermediateDirectories: true)
        }
        let name = CaptureNaming.finalName(entered: reviewName, fallback: manifest.name)
        let choice = reviewChoice
        updateManifest { try $0.finishCapture(as: choice, name: name, stats: stats, failure: failure) }
        close(manifest.id)
    }

    /// Quick LiDAR runs its own camera (ARKit, not Object Capture): this session stops, its empty
    /// bundle goes, and the screen opens the other model. Not a close: `onClose` is not called.
    private func handOff(to newMode: CaptureMode) {
        emit(.selection)
        isCancelling = true
        if isSessionAlive { driver.cancel() }
        if let bundle {
            try? FileManager.default.removeItem(at: bundle.root)
        }
        bundle = nil
        manifest = nil
        isSessionAlive = false
        step = .closed
        tearDown()
        onHandOff(newMode)
    }

    private func discardBundle() {
        guard step != .closed else { return }
        if let bundle {
            try? FileManager.default.removeItem(at: bundle.root)
        }
        close(nil)
    }

    private func close(_ id: UUID?) {
        guard step != .closed else { return }
        step = .closed
        isSessionAlive = false
        tearDown()
        onClose(id)
    }
}
