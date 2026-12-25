import Foundation
import ScanCore
import SwiftUI
import Testing
@testable import Lidarka

/// The photo camera (docs/dev/processing.md#the-photo-camera) over a stand-in: slots, automatic shots, breaks,
/// the draft. `PhotoGuide`'s own rules are tested in ScanCore; the real camera needs a device.
@MainActor
@Suite("Photo camera: shots, slots, breaks and the draft", .timeLimit(.minutes(1)))
struct PhotoCameraTests {
    final class Camera: PhotoCameraDriving {
        var isRunning = false
        var starts = 0
        var failure: PhotoCameraFailure?
        var hasDepth = true
        var compared: [URL] = []
        /// The photo being taken doesn't come yet.
        var isHeld = false
        var lenses = [PhotoLens(zoom: 1, hasDepth: true), PhotoLens(zoom: 2, hasDepth: true), PhotoLens(zoom: 4, hasDepth: false)]
        /// The cameras asked for, in order.
        var used: [Double?] = []
        private var readings: AsyncStream<PhotoReading>.Continuation?

        /// A camera that doesn't work.
        var broken: PhotoLens?

        func use(_ lens: PhotoLens) async -> PhotoLens {
            used.append(lens.zoom)
            return lens == broken ? lenses[0] : lens
        }

        func start(_ subject: PhotoSubject, lens: PhotoLens?) async throws -> AsyncStream<PhotoReading> {
            starts += 1
            used.append(lens?.zoom)
            if let failure { throw failure }
            isRunning = true
            let (stream, continuation) = AsyncStream.makeStream(of: PhotoReading.self)
            readings = continuation
            return stream
        }

        func stop() {
            isRunning = false
            readings?.finish()
        }

        /// The camera stopped by itself.
        func breakDown() { readings?.finish() }

        func takePhoto(to url: URL) async throws -> Bool {
            while isHeld { try await Task.sleep(for: .milliseconds(2)) }
            if let failure { throw failure }
            try Data(UUID().uuidString.utf8).write(to: url)
            return hasDepth
        }

        func compare(with photo: URL) { compared.append(photo) }
        func preview() -> AnyView { AnyView(EmptyView()) }
    }

    @MainActor
    final class Harness {
        let folder = PhotoImportTests.folder()
        let camera = Camera()
        var photos: PhotoImportModel
        var model: PhotoCameraModel
        var heading = 90.0
        var framing: PhotoFraming?
        private let clock = Clock()

        final class Clock { var time = 100.0 }

        init(subject: PhotoSubject = .object, limit: Int = 200) {
            photos = PhotoImportModel(limit: limit, intake: PhotoIntake(folder: folder))
            photos.subject = subject
            model = PhotoCameraModel(photos: photos, driver: camera, now: { [clock] in clock.time })
        }

        /// The sheet and the camera opened again, over the same folder.
        func reopen() async {
            await photos.waitUntilSaved()
            photos = PhotoImportModel(limit: photos.limit, intake: PhotoIntake(folder: folder))
            await photos.restore()
            model = PhotoCameraModel(photos: photos, driver: camera, now: { [clock] in clock.time })
        }

        func open() async {
            model.open()
            await until { self.model.phase == .running }
        }

        /// A second of holding still.
        func hold(overlap: Double? = nil) async {
            for _ in 0..<10 {
                clock.time += 0.1
                model.received(PhotoReading(heading: heading.truncatingRemainder(dividingBy: 360), tilt: 10, overlap: overlap, framing: framing))
            }
            await settled()
        }

        func press() async {
            model.press()
            await settled()
        }

        func step(_ slots: Double = 1) { heading += slots * PhotoGuide.levels[0].step }

        func settled() async { await until { !self.model.isShooting } }

        func until(_ isTrue: () -> Bool) async {
            for _ in 0..<2_000 where !isTrue() { try? await Task.sleep(for: .milliseconds(2)) }
            #expect(isTrue())
        }

        func cleanUp() { try? FileManager.default.removeItem(at: folder) }

        var files: Set<String> {
            Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? [])
        }
    }

    @Test func thePersonTakesTheFirstPhotoAndTheCameraTheRest() async throws {
        let harness = Harness()
        defer { harness.cleanUp() }
        await harness.open()
        await harness.hold()
        #expect(harness.model.hint == .start && harness.photos.photos.isEmpty)
        await harness.press()
        #expect(harness.photos.photos.map(\.slot) == [.init(level: 0, place: 0)] && harness.model.haptic?.haptic == .shot)
        await harness.hold()
        #expect(harness.model.hint == .right && harness.photos.photos.count == 1)
        for _ in 0..<2 {
            harness.step()
            await harness.hold()
        }
        #expect(harness.photos.photos.map(\.slot?.place) == [0, 1, 2])
        #expect(harness.photos.photos.allSatisfy { $0.hasDepth && $0.shotAs == .object })
        #expect(harness.photos.withDepth == 3 && harness.model.guide.count == 3)
        #expect(abs(harness.model.turn - 2 * PhotoGuide.levels[0].step) < 1)

        // By hand: a photo only when asked, and none by themselves behind a sheet.
        harness.model.setAutomatic(false)
        harness.step()
        await harness.hold()
        #expect(harness.model.hint == .hold && harness.photos.photos.count == 3)
        await harness.press()
        #expect(harness.photos.photos.count == 4)
        harness.model.setAutomatic(true)
        harness.model.setCovered(true)
        harness.step()
        await harness.hold()
        #expect(harness.photos.photos.count == 4)
        harness.model.setCovered(false)
        await harness.hold()
        #expect(harness.photos.photos.count == 5)
    }

    @Test func aDeletedPhotoLeavesItsSlotEmpty() async throws {
        let harness = Harness()
        defer { harness.cleanUp() }
        await harness.open()
        await harness.hold()
        await harness.press()
        harness.step()
        await harness.hold()
        let slot = PhotoGuide.Slot(level: 0, place: 1)
        let photo = try #require(harness.model.photo(in: slot))
        harness.model.delete(photo)
        #expect(harness.model.photo(in: slot) == nil && harness.photos.photos.count == 1)
        // Still standing there: it is taken again at once.
        await harness.hold()
        #expect(harness.model.photo(in: slot).map { $0.id != photo.id } == true)
        await harness.photos.waitUntilSaved()
        await harness.until { harness.files == ["draft.json", "photo-0001.heic", "photo-0003.heic"] }
    }

    @Test func photosOutliveAClosedSheet() async throws {
        let harness = Harness()
        defer { harness.cleanUp() }
        await harness.open()
        await harness.hold()
        await harness.press()
        harness.step()
        await harness.hold()
        harness.model.close()
        #expect(!harness.camera.isRunning)
        harness.photos.close(keeping: true)
        await harness.photos.waitUntilSaved()
        // A file that is no whole picture goes.
        try Data("half".utf8).write(to: harness.folder.appending(path: "photo-0009.heic"))

        await harness.reopen()
        #expect(harness.photos.photos.map(\.slot?.place) == [0, 1] && harness.photos.withDepth == 2)
        #expect(!harness.files.contains("photo-0009.heic"))
        #expect(harness.model.hint == .anchor && harness.model.ghost?.slot?.place == 1)
        // The sensors have a new zero: the press marks the spot, then the slots go on from there.
        harness.heading = 300
        await harness.open()
        await harness.hold()
        #expect(harness.photos.photos.count == 2)
        await harness.press()
        #expect(harness.photos.photos.count == 2 && harness.model.haptic?.haptic == .selection)
        harness.step()
        await harness.hold()
        #expect(harness.photos.photos.map(\.slot?.place) == [0, 1, 2])
        #expect(harness.photos.photos.last?.url.lastPathComponent == "photo-0003.heic")

        // The slots are an object's: as a place the photos stay, without them.
        harness.photos.subject = .place
        await harness.reopen()
        #expect(harness.photos.subject == .place && harness.model.guide.count == 3)
        #expect(harness.model.guide.photos.isEmpty && harness.model.hint == .start)
        harness.photos.subject = .object
        await harness.reopen()
        #expect(harness.model.guide.photos.count == 3)

        // Given up: nothing is left, and nothing comes back.
        harness.photos.close()
        harness.photos.subject = .place
        await harness.until { harness.files.isEmpty }
        await harness.reopen()
        #expect(harness.photos.photos.isEmpty)
    }

    @Test func theCameraRestsWhenItCantOrNeedntRun() async {
        let harness = Harness()
        defer { harness.cleanUp() }
        await harness.open()
        await harness.hold()
        await harness.press()
        for (stop, resume) in [
            ({ $0.scenePhaseChanged(.background) }, { $0.scenePhaseChanged(.active) }),
            ({ $0.thermalStateChanged(.critical) }, { $0.thermalStateChanged(.fair) }),
            ({ $0.freeSpaceChanged(1_000_000) }, { $0.freeSpaceChanged(50_000_000_000) }),
        ] as [((PhotoCameraModel) -> Void, (PhotoCameraModel) -> Void)] {
            stop(harness.model)
            #expect(!harness.camera.isRunning && !harness.model.canShoot)
            resume(harness.model)
            await harness.until { harness.model.phase == .running }
            #expect(harness.camera.isRunning && harness.model.hint == .anchor && harness.model.pauseScreen == nil)
            await harness.hold()
            await harness.press()
            #expect(harness.photos.photos.count == 1, "the press finds the slots again")
        }
        // Another app's camera: the session waits for it and comes back by itself.
        let starts = harness.camera.starts
        harness.model.cameraInterrupted(byOtherApp: true, bySystemPressure: false)
        #expect(harness.model.pauseScreen == .cameraBusy && !harness.model.canShoot && harness.camera.isRunning)
        harness.model.cameraInterruptionEnded()
        #expect(harness.model.canShoot && harness.camera.starts == starts)
        // A brief look at Control Center stops nothing but the shots.
        harness.model.scenePhaseChanged(.inactive)
        #expect(harness.camera.isRunning && !harness.model.canShoot && harness.model.pauseScreen == nil)
        harness.model.scenePhaseChanged(.active)
        #expect(harness.model.canShoot && harness.camera.starts == starts)
        // Closed at once after opening: the camera doesn't come on behind the sheet.
        harness.model.close()
        harness.model.open()
        harness.model.close()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(!harness.camera.isRunning)
    }

    @Test func failuresAreSaidAndCanBeTriedAgain() async {
        let harness = Harness()
        defer { harness.cleanUp() }
        harness.camera.failure = .unavailable
        harness.model.open()
        await harness.until { harness.model.phase == .failed }
        // Sampled every few seconds: no new try without the person.
        harness.model.freeSpaceChanged(50_000_000_000)
        #expect(harness.model.phase == .failed && harness.camera.starts == 1)
        harness.camera.failure = nil
        harness.model.retry()
        await harness.until { harness.model.phase == .running }

        await harness.hold()
        harness.camera.failure = .noPhoto
        await harness.press()
        #expect(harness.model.hasFailedShot && harness.photos.photos.isEmpty && harness.model.haptic?.haptic == .error)
        harness.camera.failure = nil
        await harness.hold()
        #expect(!harness.model.hasFailedShot && harness.photos.photos.count == 1, "still there: it is taken again")

        harness.camera.breakDown()
        await harness.until { harness.model.phase == .failed }
    }

    @Test func aPlaceIsComparedWithItsLastPhoto() async throws {
        let harness = Harness(subject: .place)
        defer { harness.cleanUp() }
        await harness.open()
        await harness.hold()
        await harness.press()
        await harness.hold(overlap: 0.95)
        #expect(harness.model.hint == .moveOn && harness.model.ghost == nil)
        await harness.hold(overlap: 0.6)
        #expect(harness.photos.photos.map(\.slot?.place) == [0, 1])
        await harness.hold(overlap: nil)
        #expect(harness.model.hint == .goBack && harness.model.ghost?.slot?.place == 1)
        // Without the last photo the one before is the last.
        let photo = try #require(harness.model.photo(in: .init(level: 0, place: 1)))
        harness.model.delete(photo)
        #expect(harness.camera.compared.map(\.lastPathComponent) == ["photo-0001.heic"])
    }

    /// «Готово» or × while the shutter is still at work: the photo gets where it belongs.
    @Test func aPhotoStillBeingTakenIsNotLost() async throws {
        let harness = Harness()
        defer { harness.cleanUp() }
        await harness.open()
        harness.model.received(PhotoReading(heading: 90, tilt: 10))
        harness.camera.isHeld = true
        harness.model.press()
        #expect(harness.photos.isBusy && !harness.photos.canCreate, "no scan without it, and the subject stays")
        harness.model.close()
        harness.photos.close(keeping: true)
        harness.camera.isHeld = false
        await harness.reopen()
        #expect(harness.photos.photos.map(\.slot) == [.init(level: 0, place: 0)] && harness.photos.subject == .object)

        // A second press while the first photo is being taken waits for its turn.
        await harness.open()
        await harness.hold()
        await harness.press()
        harness.camera.isHeld = true
        harness.model.press()
        harness.model.press()
        harness.camera.isHeld = false
        await harness.settled()
        #expect(harness.photos.photos.count == 2)
        await harness.hold()
        #expect(harness.photos.photos.count == 3)
    }

    /// The app was stopped after a photo was written and before the list was.
    @Test func aPhotoMissingFromTheListIsKept() async throws {
        let folder = PhotoImportTests.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let pictures = try PhotoImportTests.pictures(3, in: folder.appending(path: "from", directoryHint: .isDirectory))
        let drafts = folder.appending(path: "draft", directoryHint: .isDirectory)
        let first = PhotoImportModel(limit: 200, intake: PhotoIntake(folder: drafts))
        first.subject = .place
        first.add(files: Array(pictures.prefix(2)))
        await first.waitUntilRead()
        first.close(keeping: true)
        await first.waitUntilSaved()
        try FileManager.default.copyItem(at: pictures[2], to: drafts.appending(path: "photo-0005.jpg"))
        try FileManager.default.copyItem(at: pictures[2], to: drafts.appending(path: "thumbnail.jpg"))

        let second = PhotoImportModel(limit: 200, intake: PhotoIntake(folder: drafts))
        await second.restore()
        #expect(second.photos.map(\.url.lastPathComponent) == ["photo-0001.jpg", "photo-0002.jpg", "photo-0005.jpg"])
        #expect(second.subject == .place && second.withDepth == 0)
        #expect(!FileManager.default.fileExists(atPath: drafts.appending(path: "thumbnail.jpg").path(percentEncoded: false)))
        // The list itself lost: the photos are still there.
        await second.waitUntilSaved()
        second.close(keeping: true)
        await second.waitUntilSaved()
        try Data("{".utf8).write(to: drafts.appending(path: PhotoDraft.fileName))
        let third = PhotoImportModel(limit: 200, intake: PhotoIntake(folder: drafts))
        await third.restore()
        #expect(third.photos.count == 3)
        third.close()
        await third.waitUntilSaved()
        #expect(!FileManager.default.fileExists(atPath: drafts.path(percentEncoded: false)))
    }

    /// Distances in the photos are the model's real size; the draft goes with the scan.
    @Test func theScanKnowsItsDistances() async throws {
        let harness = Harness()
        defer { harness.cleanUp() }
        await harness.open()
        await harness.hold()
        await harness.press()
        for index in 1..<12 {
            harness.camera.hasDepth = index % 3 != 0
            harness.step()
            await harness.hold()
        }
        #expect(harness.photos.photos.count == 12 && harness.photos.withDepth == 9 && harness.photos.canCreate)
        let root = PhotoImportTests.folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = ScanLibrary(root: root)
        let id = try await harness.photos.create(library: library, device: CaptureHarness.device)
        let manifest = try library.item(id).manifest
        #expect(manifest.photosWithDepth == 9 && manifest.capture?.frames == 12)
        #expect(PhotoSet.knowsSize(photos: 12, withDepth: 9))
        harness.photos.close(keeping: true)
        await harness.until { harness.files.isEmpty }
    }

    @Test func theCameraIsThePersonsChoice() async {
        let harness = Harness()
        defer { harness.cleanUp() }
        let (main, close, far) = (harness.camera.lenses[0], harness.camera.lenses[1], harness.camera.lenses[2])
        #expect(harness.model.lens == close, "a thing begins at 2×")
        // Chosen before the camera runs: it starts with it.
        harness.model.use(main)
        await harness.open()
        #expect(harness.camera.used == [1])
        harness.model.use(main)
        #expect(harness.camera.used == [1], "it is that one already")
        harness.model.use(far)
        await harness.until { harness.camera.used == [1, 4] }
        #expect(harness.model.lens == far && harness.model.losesSize && harness.model.haptic?.haptic == .selection)
        harness.model.use(PhotoLens(zoom: 8, hasDepth: false))
        #expect(harness.model.lens == far, "the phone has no such camera")
        harness.model.use(close)
        #expect(!harness.model.losesSize)
        await harness.until { harness.camera.used == [1, 4, 2] }
        // Back from another app: the same camera.
        harness.model.scenePhaseChanged(.background)
        harness.model.scenePhaseChanged(.active)
        await harness.until { harness.model.phase == .running }
        #expect(harness.camera.used == [1, 4, 2, 2])

        // One that doesn't work: the row shows the camera in use.
        harness.camera.broken = far
        harness.model.use(far)
        await harness.until { harness.model.lens == main }

        // The next time the choice is remembered; a place begins with the main camera.
        let again = PhotoCameraModel(photos: harness.photos, driver: harness.camera, zoom: 4)
        #expect(again.lens == far)
        let place = Harness(subject: .place)
        defer { place.cleanUp() }
        #expect(place.model.lens == main)
        // Without LiDAR nothing is lost, and nothing is said.
        place.camera.lenses = [PhotoLens(zoom: 1, hasDepth: false), PhotoLens(zoom: 2, hasDepth: false)]
        #expect(!PhotoCameraModel(photos: place.photos, driver: place.camera).losesSize)
    }

    @Test func aPhotoBesideTheThingIsNotTaken() async {
        let harness = Harness()
        defer { harness.cleanUp() }
        await harness.open()
        harness.framing = PhotoFraming(offset: 0.1, size: 0.6)
        await harness.hold()
        await harness.press()
        harness.step()
        harness.framing = nil
        await harness.hold()
        #expect(harness.model.hint == .aim && harness.photos.photos.count == 1)
        harness.framing = PhotoFraming(offset: 0.1, size: 0.2)
        await harness.hold()
        #expect(harness.model.hint == .closer && harness.photos.photos.count == 1)
        harness.framing = PhotoFraming(offset: 0.1, size: 0.6)
        await harness.hold()
        #expect(harness.photos.photos.count == 2)
    }

    @Test func everyHintHasWordsAndASymbol() {
        for hint in PhotoHint.allCases {
            for subject in PhotoSubject.allCases {
                #expect(!String(localized: PhotosL10n.hint(hint, for: subject, isAutomatic: true)).isEmpty)
            }
            #expect(UIImage(systemName: hint.symbol) != nil, "\(hint.symbol)")
        }
        #expect(PhotosL10n.hint(.hold, for: .object, isAutomatic: true).key != PhotosL10n.hint(.hold, for: .object, isAutomatic: false).key)
        #expect(PhotoCameraStage.tips.allSatisfy { UIImage(systemName: $0.symbol) != nil })
    }
}
