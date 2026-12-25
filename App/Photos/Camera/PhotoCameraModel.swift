import Foundation
import LidarkaUI
import Observation
import ScanCore
import SwiftUI

/// The photo camera of «3D із фото»: feeds the readings to `PhotoGuide`, takes the photos it asks for and
/// puts them into the model's set. Every photo is kept from the moment it is taken (`PhotoDraft`).
@MainActor @Observable
final class PhotoCameraModel {
    enum Phase: Equatable {
        case starting, running
        /// The camera didn't start or stopped by itself.
        case failed
    }

    private(set) var phase = Phase.starting
    private(set) var guide: PhotoGuide
    private(set) var hint: PhotoHint
    /// The slot the phone is at.
    private(set) var slot: PhotoGuide.Slot?
    /// How far round the thing the phone is (`PhotoGuide.turn`).
    private(set) var turn = 0.0
    private(set) var isShooting = false
    /// The camera in use; nil when the phone has no choice to offer.
    private(set) var lens: PhotoLens?
    /// Counts the choices: only the last one's answer counts.
    @ObservationIgnored private var lensChoices = 0
    /// The last photo wasn't saved.
    private(set) var hasFailedShot = false
    private(set) var pauses = CapturePauses()
    private(set) var storage = CaptureLimits.Storage.ok
    private(set) var lowBatteryPercent: Int?
    private(set) var showsThermalBanner = false
    private(set) var haptic: CaptureHapticEvent?

    @ObservationIgnored let photos: PhotoImportModel
    @ObservationIgnored let driver: any PhotoCameraDriving
    @ObservationIgnored private let shotHaptics: Bool
    @ObservationIgnored private let announce: @MainActor (String, Bool) -> Void
    @ObservationIgnored private let now: () -> Double
    @ObservationIgnored private var filter = PhotoHintFilter()
    @ObservationIgnored private var reading: PhotoReading?
    /// The shutter was pressed while the camera was busy: the photo is taken as soon as it can be.
    @ObservationIgnored private var isPressed = false
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var thermalBannerDismissed = false
    @ObservationIgnored private var haptics = 0
    /// The first reading marks the spot (`PhotoCameraEnvironment.startsAtLastPhoto`).
    @ObservationIgnored private var anchorsItself: Bool
    /// The camera's screen is up.
    @ObservationIgnored private var isOpen = false

    init(
        photos: PhotoImportModel, driver: any PhotoCameraDriving, isAutomatic: Bool = true, shotHaptics: Bool = true,
        startsAtLastPhoto: Bool = false, zoom: Double? = nil,
        announce: @escaping @MainActor (String, Bool) -> Void = { _, _ in },
        now: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.photos = photos
        self.driver = driver
        self.shotHaptics = shotHaptics
        anchorsItself = startsAtLastPhoto
        self.announce = announce
        self.now = now
        let taken = photos.photos.filter { $0.shotAs == photos.subject }.compactMap { photo in
            photo.slot.map { (id: photo.id, slot: $0) }
        }
        var guide = PhotoGuide(
            subject: photos.subject, limit: photos.limit, photos: taken, others: photos.photos.count - taken.count)
        guide.isAutomatic = isAutomatic
        self.guide = guide
        lens = PhotoLens.first(for: photos.subject, of: driver.lenses, chosen: zoom)
        hint = guide.isFull ? .full : guide.lastSlot == nil ? .start : .anchor
        slot = guide.lastSlot
        turn = guide.turn(of: PhotoReading(heading: nil, tilt: 0)) ?? 0
    }

    // MARK: What the screen shows

    /// The level of the slots on screen.
    var level: Int { slot?.level ?? 0 }
    var isAutomatic: Bool { guide.isAutomatic }

    private var hintText: String {
        String(localized: PhotosL10n.hint(hint, for: guide.subject, isAutomatic: isAutomatic))
    }

    /// The latest photo of a slot.
    func photo(in slot: PhotoGuide.Slot) -> PhotoIntake.Photo? {
        guard let id = guide.photos[slot]?.last else { return nil }
        return photos.photos.first { $0.id == id }
    }

    /// The last photo over the live picture, to stand where it was taken.
    var ghost: PhotoIntake.Photo? {
        guard hint == .anchor || hint == .goBack else { return nil }
        return guide.lastSlot.flatMap(photo(in:))
    }

    /// The reason whose screen covers the camera.
    var pauseScreen: CapturePauseReason? {
        guard let reason = pauses.screen, reason != .background else { return nil }
        return reason
    }

    var lenses: [PhotoLens] { driver.lenses }

    /// These photos won't know the size, though another camera's would.
    var losesSize: Bool { lens?.hasDepth == false && lenses.contains(where: \.hasDepth) }

    var canShoot: Bool { phase == .running && !guide.isFull && !pauses.isPaused }

    // MARK: Running

    func open() {
        isOpen = true
        reconcile()
        announce(hintText, false)
    }

    func close() {
        isOpen = false
        reconcile()
    }

    /// «Спробувати ще раз» after a failure or when another app had the camera.
    func retry() {
        pauses.remove(.cameraBusy)
        stop()
        phase = .starting
        reconcile()
    }

    func scenePhaseChanged(_ scene: ScenePhase) {
        switch scene {
        case .active:
            pauses.becameActive(isCapturing: false)
            if phase == .failed { phase = .starting }
        case .inactive: pauses.insert(.inactive)
        case .background: pauses.insert(.background)
        @unknown default: break
        }
        reconcile()
    }

    /// A sheet over the camera: nothing is shot by itself behind it.
    func setCovered(_ isCovered: Bool) {
        if isCovered { pauses.insert(.tips) } else { pauses.remove(.tips) }
    }

    /// The camera runs while its screen is up, except away from the app, when too hot and without room.
    /// One another app took comes back by itself.
    private func reconcile() {
        let isNeeded = isOpen && pauses.reasons.isDisjoint(with: [.background, .overheated, .storageFull])
        if isNeeded, running == nil, phase != .failed { start() }
        if !isNeeded, running != nil { stop() }
    }

    private func start() {
        phase = .starting
        if guide.subject == .place, let last = guide.lastSlot.flatMap(photo(in:)) { driver.compare(with: last.url) }
        running = Task { [weak self, driver, lens, subject = guide.subject] in
            guard !Task.isCancelled else { return }
            do {
                let readings = try await driver.start(subject, lens: lens)
                guard !Task.isCancelled else { return }
                self?.phase = .running
                for await reading in readings {
                    guard !Task.isCancelled, let self else { return }
                    received(reading)
                }
                guard !Task.isCancelled else { return }
            } catch {
                guard !Task.isCancelled else { return }
                Log.capture.error("photo_camera_failed", error: error)
            }
            self?.failed()
        }
    }

    private func stop() {
        running?.cancel()
        running = nil
        driver.stop()
        reading = nil
        isPressed = false
        // The sensors count afresh next time.
        guide.pause()
        filter = PhotoHintFilter()
        if !guide.isFull { show(guide.lastSlot == nil ? .start : .anchor) }
        slot = guide.lastSlot
    }

    private func failed() {
        stop()
        phase = .failed
    }

    // MARK: Readings and photos

    func received(_ reading: PhotoReading) {
        self.reading = reading
        let time = now()
        var next = guide
        if anchorsItself {
            anchorsItself = false
            _ = next.shutter(reading, at: time)
        }
        let advice = next.update(reading, at: time)
        if next != guide { guide = next }
        show(filter.show(advice.hint, at: time))
        if let at = advice.slot, at != slot { slot = at }
        if let turn = guide.turn(of: reading), abs(turn - self.turn) > 0.5 { self.turn = turn }
        if advice.shoots || isPressed { shootIfReady() }
    }

    /// The shutter. A press is never lost while it is shown as active.
    func press() {
        guard canShoot else { return }
        isPressed = true
        shootIfReady()
    }

    private func shootIfReady() {
        guard canShoot, !isShooting, let reading, reading.isReady else { return }
        isPressed = false
        shoot(reading)
    }

    private func shoot(_ reading: PhotoReading) {
        let (takes, slot) = guide.shutter(reading, at: now())
        guard takes else { return emit(.selection) }
        isShooting = true
        hasFailedShot = false
        let shot = photos.takeShot(to: slot, with: driver)
        Task {
            defer { isShooting = false }
            do {
                add(try await shot.value, to: slot)
            } catch {
                // Away from the app the photo is simply not taken.
                guard running != nil else { return }
                Log.capture.error("photo_shot_failed", error: error)
                hasFailedShot = true
                emit(.error)
            }
        }
    }

    private func add(_ photo: PhotoIntake.Photo, to slot: PhotoGuide.Slot?) {
        let wasComplete = slot.map { guide.isComplete($0.level) } ?? true
        guide.add(photo.id, to: slot)
        if guide.subject == .object, let slot, !wasComplete, guide.isComplete(slot.level) {
            emit(.passCompleted)
        } else if shotHaptics {
            emit(.shot)
        }
    }

    /// «Видалити й перезняти»: the slot is empty again.
    func delete(_ photo: PhotoIntake.Photo) {
        guide.remove(photo.id)
        photos.remove(photo.id)
        if guide.subject == .place, let last = guide.lastSlot.flatMap(self.photo(in:)) { driver.compare(with: last.url) }
    }

    func use(_ lens: PhotoLens) {
        guard lens != self.lens, lenses.contains(lens) else { return }
        self.lens = lens
        // While the camera is still starting it starts with the old one and changes at once.
        if running != nil {
            lensChoices += 1
            Task { [choice = lensChoices] in
                let used = await driver.use(lens)
                if choice == lensChoices { self.lens = used }
            }
        }
        emit(.selection)
        if losesSize { announce(String(localized: PhotosL10n.lensLosesSize), false) }
    }

    func setAutomatic(_ isOn: Bool) {
        guide.isAutomatic = isOn
        emit(.selection)
    }

    private func show(_ hint: PhotoHint) {
        guard hint != self.hint else { return }
        self.hint = hint
        announce(hintText, hint == .tooDark || hint == .tooFast)
    }

    private func emit(_ haptic: CaptureHaptic) {
        haptics += 1
        self.haptic = CaptureHapticEvent(id: haptics, haptic: haptic)
    }
}

// MARK: - The device

extension PhotoCameraModel: CaptureMonitorReporting {
    func thermalStateChanged(_ state: CaptureThermalState) {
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

    func cameraInterrupted(byOtherApp: Bool, bySystemPressure: Bool) {
        // The system's own pressure ends by itself, with the same notification.
        pauses.insert(byOtherApp ? .cameraBusy : .inactive)
    }

    func cameraInterruptionEnded() {
        pauses.remove(.cameraBusy)
        pauses.remove(.inactive)
        reconcile()
    }

    /// A call takes no camera; the app leaves the screen when the person goes to it.
    func callChanged(isActive: Bool) {}

    func batteryChanged(level: Double, isCharging: Bool) {
        lowBatteryPercent = CaptureLimits.lowBattery(level: level, isCharging: isCharging)
    }

    func freeSpaceChanged(_ bytes: Int64?) {
        storage = CaptureLimits.storage(freeBytes: bytes)
        if case .critical = storage { pauses.insert(.storageFull) } else { pauses.remove(.storageFull) }
        reconcile()
    }
}
