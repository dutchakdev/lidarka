import Foundation
import Observation
import PhotosUI
import ScanCore
import SwiftUI
#if !targetEnvironment(simulator)
import RealityKit
#endif

/// «Модель із фото»: the photos picked so far, what they show, and the scan they become. Its processing
/// is the queue's, like any capture's (`ProcessingRunner`).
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
    var subject: PhotoSubject = .object
    /// The most photos one model takes here (`PhotogrammetrySession.limits`).
    let limit: Int

    @ObservationIgnored private let intake: PhotoIntake
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var creation: Task<Void, any Error>?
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

    var isBusy: Bool { loading != nil || isCreating }
    var readiness: PhotoSet.Readiness { PhotoSet.readiness(count: photos.count) }

    var canCreate: Bool {
        guard !isBusy else { return false }
        return switch readiness {
        case .few, .good: true
        case .empty, .tooFew: false
        }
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
                        photos.insert(photo, at: photos.firstIndex { $0.index > photo.index } ?? photos.endIndex)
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
            subject: subject, count: photos.count, device: device, now: now)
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
        Log.importing.notice("photos_scan", "", [
            "scan": .string(manifest.id.uuidString), "photos": .int(photos.count), "subject": .string(subject.rawValue),
        ])
        return manifest.id
    }

    /// The sheet closed: stops reading and deletes the copies (the scan's own files have moved out).
    func close() {
        task?.cancel()
        let (task, creation, intake) = (task, creation, intake)
        Task {
            // A photo still being copied would bring the folder back; one on its way into a scan is needed.
            await task?.value
            _ = await creation?.result
            await intake.removeAll()
        }
    }
}
