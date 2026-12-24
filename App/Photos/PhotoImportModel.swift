import Foundation
import Observation
import PhotosUI
import ScanCore
import SwiftUI
#if !targetEnvironment(simulator)
import RealityKit
#endif

/// «Модель із фото»: the photos taken and picked so far, what they show, and the scan they become. Every
/// change is saved (`PhotoIntake.save`), so an unfinished set waits for the next time. The processing is the
/// queue's, like any capture's (`ProcessingRunner`).
@MainActor @Observable
final class PhotoImportModel {
    struct Loading: Equatable {
        var done: Int
        var total: Int
    }

    /// Photos left out, by reason.
    struct Skipped: Equatable {
        /// Picked twice, not an image, or impossible to read.
        var unusable = 0
        /// More than the device takes in one model.
        var overLimit = 0
    }

    private(set) var photos: [PhotoIntake.Photo] = []
    private(set) var loading: Loading?
    private(set) var skipped = Skipped()
    private(set) var isCreating = false
    private(set) var isRestoring = false
    /// Photos the camera is taking: the set waits for them.
    private(set) var shotsUnderway = 0
    var subject: PhotoSubject = .object {
        didSet { if subject != oldValue { save() } }
    }
    /// The most photos one model takes here (`PhotogrammetrySession.limits`).
    let limit: Int

    @ObservationIgnored private let intake: PhotoIntake
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var creation: Task<Void, any Error>?
    @ObservationIgnored private var shot: Task<PhotoIntake.Photo, any Error>?
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private var revision = 0
    /// The photos went into a scan.
    @ObservationIgnored private var isDone = false
    @ObservationIgnored private var isClosed = false
    /// The sheets closed before, until their folder is settled: the next one reads it after that.
    private static var closing: Task<Void, Never>?
    /// The next photo's place (`PhotoIntake.Photo.index`): every pick counts, the skipped ones too.
    @ObservationIgnored private var nextIndex = 0
    /// How many photos are read at once: iCloud ones are downloaded.
    private static let parallelReads = 4

    init(limit: Int = PhotoImportModel.systemLimit, intake: PhotoIntake = PhotoIntake()) {
        self.limit = limit
        self.intake = intake
    }

    static var systemLimit: Int {
        #if targetEnvironment(simulator)
        return 200
        #else
        return max(PhotogrammetrySession.limits.maximumNumberOfInputImages, PhotoSet.minimumCount)
        #endif
    }

    var isBusy: Bool { loading != nil || isCreating || isRestoring || shotsUnderway > 0 }
    var readiness: PhotoSet.Readiness { PhotoSet.readiness(count: photos.count) }

    var canCreate: Bool {
        guard !isBusy else { return false }
        return switch readiness {
        case .few, .good: true
        case .empty, .tooFew: false
        }
    }

    /// How many of the photos carry distances: they decide whether the model has its real size.
    var withDepth: Int { photos.count { $0.hasDepth } }

    // MARK: The draft

    /// The photos left from last time.
    func restore() async {
        guard photos.isEmpty, !isBusy else { return }
        isRestoring = true
        defer { isRestoring = false }
        await Self.closing?.value
        guard let (subject, photos) = await intake.restore() else { return }
        self.photos = photos
        self.subject = subject
        nextIndex = (photos.map(\.index).max() ?? -1) + 1
        Log.importing.info("photo_draft_restored", "", ["photos": .int(photos.count)])
    }

    private func save() {
        guard !isDone, !isClosed, !isRestoring else { return }
        revision += 1
        let (photos, subject, revision, intake) = (photos, subject, revision, intake)
        saving = Task { await intake.save(photos, of: subject, revision: revision) }
    }

    /// Tests: waits for the list to be on disk.
    func waitUntilSaved() async {
        await saving?.value
        await Self.closing?.value
    }

    // MARK: The camera

    /// Takes a photo with the app's camera. It belongs to the set from this moment: what the photos show stays
    /// as it is, and neither a scan nor a closed sheet leaves it behind.
    func takeShot(to slot: PhotoGuide.Slot?, with camera: any PhotoCameraDriving) -> Task<PhotoIntake.Photo, any Error> {
        shotsUnderway += 1
        let (index, subject) = (nextIndex, subject)
        nextIndex += 1
        let shot = Task {
            defer { shotsUnderway -= 1 }
            let file = FileManager.default.temporaryDirectory.appending(path: "shot-\(UUID().uuidString).heic")
            defer { try? FileManager.default.removeItem(at: file) }
            let hasDepth = try await camera.takePhoto(to: file)
            return try await add(file, index: index, as: subject, to: slot, hasDepth: hasDepth)
        }
        self.shot = shot
        return shot
    }

    /// The screenshot mode: a photo in a slot without a camera; `file` is moved.
    func addSample(_ file: URL, to slot: PhotoGuide.Slot) async throws {
        nextIndex += 1
        _ = try await add(file, index: nextIndex - 1, as: subject, to: slot, hasDepth: true)
    }

    private func add(
        _ file: URL, index: Int, as subject: PhotoSubject, to slot: PhotoGuide.Slot?, hasDepth: Bool
    ) async throws -> PhotoIntake.Photo {
        guard case .added(var photo) = try await intake.add(file, index: index, moving: true) else {
            throw PhotoCameraFailure.noPhoto
        }
        (photo.shotAs, photo.slot, photo.hasDepth) = (subject, slot, hasDepth)
        insert(photo)
        save()
        return photo
    }

    func remove(_ id: String) {
        guard let index = photos.firstIndex(where: { $0.id == id }) else { return }
        let photo = photos.remove(at: index)
        Task { [intake] in await intake.remove(photo) }
        save()
    }

    private func insert(_ photo: PhotoIntake.Photo) {
        photos.insert(photo, at: photos.firstIndex { $0.index > photo.index } ?? photos.endIndex)
    }

    // MARK: Picking

    func add(_ items: [PhotosPickerItem]) {
        read(items) { item in
            guard let picked = try await item.loadTransferable(type: PickedPhoto.self) else { return nil }
            return (picked.url, true)
        }
    }

    /// Files and folders from the Files app.
    func add(files urls: [URL]) {
        // Access lasts until every file is copied.
        let scoped = urls.filter { $0.startAccessingSecurityScopedResource() }
        read(PhotoIntake.images(in: urls), finally: { scoped.forEach { $0.stopAccessingSecurityScopedResource() } }) { url in
            (try PhotoIntake.coordinatedCopy(of: url), true)
        }
    }

    /// Reads `sources` a few at a time and adds what they give: a file and whether it may be moved.
    private func read<Source: Sendable>(
        _ sources: [Source], finally: @escaping @MainActor () -> Void = {},
        _ file: @escaping @Sendable (Source) async throws -> (url: URL, isCopy: Bool)?
    ) {
        guard !isBusy, !sources.isEmpty else { return finally() }
        skipped = Skipped()
        loading = Loading(done: 0, total: sources.count)
        let intake = intake
        let numbered = zip(nextIndex..., sources).map { (index: $0, source: $1) }
        nextIndex += sources.count
        task = Task {
            defer {
                loading = nil
                finally()
                save()
            }
            await withTaskGroup(of: PhotoIntake.Outcome?.self) { group in
                var waiting = numbered[...]
                var reading = 0
                while true {
                    // Photos picked twice take no place: reading goes on until the device's limit is full.
                    while reading < Self.parallelReads, photos.count + reading < limit, let (index, source) = waiting.popFirst() {
                        reading += 1
                        group.addTask {
                            guard !Task.isCancelled, let (url, isCopy) = try? await file(source) else { return nil }
                            defer { if isCopy { try? FileManager.default.removeItem(at: url) } }
                            return try? await intake.add(url, index: index, moving: isCopy)
                        }
                    }
                    guard let outcome = await group.next() else { break }
                    guard !Task.isCancelled else { return }
                    reading -= 1
                    if case .added(let photo)? = outcome {
                        insert(photo)
                    } else {
                        skipped.unusable += 1
                    }
                    loading?.done += 1
                }
                skipped.overLimit = waiting.count
            }
            Log.importing.info("photos_added", "", [
                "photos": .int(photos.count), "unusable": .int(skipped.unusable), "over_limit": .int(skipped.overLimit),
            ])
        }
    }

    func removeAll() async {
        guard !isBusy else { return }
        photos = []
        skipped = Skipped()
        await intake.removeAll()
        save()
    }

    /// Tests and the screenshot mode: waits for the photos being read.
    func waitUntilRead() async {
        await task?.value
    }

    // MARK: The scan

    /// Makes the scan, queued for processing, and returns its id.
    func create(library: ScanLibrary, device: CaptureDevice, now: Date = AppClock.now) async throws -> UUID {
        isCreating = true
        defer { isCreating = false }
        let photos = photos
        let manifest = PhotoSet.manifest(
            name: CaptureNaming.defaultName(prefix: String(localized: PhotosL10n.namePrefix), date: now, locale: .current),
            subject: subject, count: photos.count, withDepth: withDepth, device: device, now: now)
        let folder = intake.folder
        let work = Task.detached(priority: .userInitiated) {
            var files = photos.map { BundleFile(source: $0.url, path: "capture/images/\($0.url.lastPathComponent)") }
            if let first = photos.first, let data = try? Data(contentsOf: first.url, options: .mappedIfSafe),
               let image = ImageCoding.cgImage(from: data, maxPixelSide: 720),
               let jpeg = ImageCoding.encode(image, as: .jpeg, quality: 0.85) {
                let thumbnail = folder.appending(path: "thumbnail.jpg")
                try jpeg.write(to: thumbnail, options: .atomic)
                files.append(BundleFile(source: thumbnail, path: "thumbnail.jpg"))
            }
            _ = try library.addScan(manifest, files: files)
        }
        creation = work
        try await work.value
        isDone = true
        Log.importing.notice("photos_scan", "", [
            "scan": .string(manifest.id.uuidString), "photos": .int(photos.count), "subject": .string(subject.rawValue),
            "shot": .int(photos.count { $0.shotAs != nil }), "with_depth": .int(withDepth),
        ])
        return manifest.id
    }

    /// The sheet closed: stops reading. The photos wait for the next time (`keeping`), unless they went into
    /// a scan (whose files have moved out). Closing again changes nothing.
    func close(keeping: Bool = false) {
        guard !isClosed else { return }
        isClosed = true
        task?.cancel()
        let (creation, shot, intake, before) = (creation, shot, intake, Self.closing)
        Self.closing = Task {
            await before?.value
            // A photo on its way into a scan or out of the camera is still needed.
            _ = await creation?.result
            _ = await shot?.result
            await intake.finish(keeping: keeping && !isDone ? photos : [], of: subject)
        }
    }
}
