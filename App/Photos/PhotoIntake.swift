import AVFoundation
import CoreTransferable
import CryptoKit
import Foundation
import ImageIO
import ScanCore
import UniformTypeIdentifiers

/// The photos taken and picked for a model, in a folder of their own until the scan is made from them. The
/// list lies beside them (`PhotoDraft`), so they can be gone on with later. The person's library and files
/// are only read. A photo picked twice is kept once (by its bytes).
actor PhotoIntake {
    struct Photo: Identifiable, Equatable, Sendable {
        /// The content's SHA-256.
        let id: String
        /// Its place among everything picked: several are read at once and finish in any order.
        let index: Int
        let url: URL
        /// The camera's part (`PhotoDraft.Photo`): nothing for a picked one.
        var shotAs: PhotoSubject?
        var slot: PhotoGuide.Slot?
        /// It carries distances in metres.
        var hasDepth = false
    }

    enum Outcome: Equatable, Sendable {
        case added(Photo)
        case duplicate
        /// Not an image the reconstruction reads.
        case unsupported
    }

    nonisolated let folder: URL
    private var seen: Set<String> = []
    private var savedRevision = 0
    /// The sheet is closed: a photo still being read comes too late.
    private var isFinished = false

    /// Where the app keeps the photos of a model that isn't made yet.
    static let draftFolder = URL.applicationSupportDirectory.appending(path: "PhotoDraft", directoryHint: .isDirectory)

    init(folder: URL = FileManager.default.temporaryDirectory.appending(path: "photos-\(UUID().uuidString)", directoryHint: .isDirectory)) {
        self.folder = folder
    }

    /// Takes a copy of `file` (`moving`: the file itself, when it is already a copy). `index` names it
    /// and is used once.
    func add(_ file: URL, index: Int, moving: Bool = false) throws -> Outcome {
        guard !isFinished else { throw CancellationError() }
        guard PhotoSet.accepts(fileExtension: file.pathExtension) else { return .unsupported }
        let digest = try Self.digest(of: file)
        guard !seen.contains(digest) else { return .duplicate }
        try makeFolder()
        let target = folder.appending(path: PhotoSet.fileName(index: index, fileExtension: file.pathExtension))
        if PhotoSet.needsConversion(fileExtension: file.pathExtension) {
            guard Self.convert(file, to: target) else { return .unsupported }
        } else if moving {
            try FileManager.default.moveItem(at: file, to: target)
        } else {
            try FileManager.default.copyItem(at: file, to: target)
        }
        seen.insert(digest)
        return .added(Photo(id: digest, index: index, url: target, hasDepth: Self.hasDistances(target)))
    }

    func remove(_ photo: Photo) {
        try? FileManager.default.removeItem(at: photo.url)
        seen.remove(photo.id)
    }

    func removeAll() {
        try? FileManager.default.removeItem(at: folder)
        seen = []
    }

    // MARK: The draft

    /// The photos left from last time, and what they show; nil when there are none. A photo that is there but
    /// not in the list (the app was stopped between the two) is kept, only without its slot.
    func restore() -> (subject: PhotoSubject, photos: [Photo])? {
        let draft = PhotoDraft.read(from: folder)
        var photos = (draft?.photos ?? []).map {
            Photo(
                id: $0.id, index: $0.index, url: folder.appending(path: $0.file), shotAs: $0.shotAs, slot: $0.slot,
                hasDepth: $0.hasDepth)
        }
        seen = Set(photos.map(\.id))
        let listed = Set(photos.map(\.url.lastPathComponent) + [PhotoDraft.fileName])
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []
        where !listed.contains(name) {
            let file = folder.appending(path: name)
            if let index = PhotoSet.index(ofFile: name), Self.isWhole(file), let digest = try? Self.digest(of: file),
               seen.insert(digest).inserted {
                photos.append(Photo(id: digest, index: index, url: file, hasDepth: Self.hasDistances(file)))
            } else {
                try? FileManager.default.removeItem(at: file)
            }
        }
        guard !photos.isEmpty else {
            removeAll()
            return nil
        }
        return (draft?.subject ?? .object, photos.sorted { $0.index < $1.index })
    }

    /// The sheet closed: the last list, or nothing at all, and no photo after it.
    func finish(keeping photos: [Photo], of subject: PhotoSubject) {
        isFinished = true
        if photos.isEmpty { removeAll() } else { save(photos, of: subject, revision: savedRevision + 1) }
    }

    /// Writes the list; an older `revision` that comes late changes nothing.
    func save(_ photos: [Photo], of subject: PhotoSubject, revision: Int) {
        guard revision > savedRevision else { return }
        savedRevision = revision
        guard !photos.isEmpty else { return removeAll() }
        do {
            try makeFolder()
            try PhotoDraft(subject: subject, photos: photos.map {
                PhotoDraft.Photo(
                    id: $0.id, file: $0.url.lastPathComponent, index: $0.index, shotAs: $0.shotAs, slot: $0.slot,
                    hasDepth: $0.hasDepth)
            }).write(to: folder)
        } catch {
            Log.importing.error("photo_draft_not_saved", error: error)
        }
    }

    /// Photos can take a gigabyte: they stay out of the backup until they are a scan.
    private func makeFolder() throws {
        guard !FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) else { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var folder = folder, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
    }

    /// A JPEG of `file` with its metadata: the focal length and the orientation matter here.
    private static func convert(_ file: URL, to target: URL) -> Bool {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil), CGImageSourceGetCount(source) > 0,
              let destination = CGImageDestinationCreateWithURL(target as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        else { return false }
        CGImageDestinationAddImageFromSource(
            destination, source, CGImageSourceGetPrimaryImageIndex(source),
            [kCGImageDestinationLossyCompressionQuality: 0.95] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            try? FileManager.default.removeItem(at: target)
            return false
        }
        return true
    }

    /// An image that can be read to its end.
    private static func isWhole(_ file: URL) -> Bool {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil), CGImageSourceGetStatus(source) == .statusComplete
        else { return false }
        return CGImageSourceCreateThumbnailAtIndex(source, CGImageSourceGetPrimaryImageIndex(source), [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 64,
        ] as CFDictionary) != nil
    }

    /// Whether a photo carries distances in metres, as LiDAR measures them. A portrait's blur map says only
    /// what is nearer than what: it gives no size.
    static func hasDistances(_ file: URL) -> Bool {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return false }
        let image = CGImageSourceGetPrimaryImageIndex(source)
        return [kCGImageAuxiliaryDataTypeDepth, kCGImageAuxiliaryDataTypeDisparity].contains { type in
            guard let map = CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, image, type) as? [AnyHashable: Any],
                  let depth = try? AVDepthData(fromDictionaryRepresentation: map)
            else { return false }
            return depth.depthDataAccuracy == .absolute
        }
    }

    private static func digest(of file: URL) throws -> String {
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// A copy of a file from the Files app, made while its provider holds it still (and has it downloaded).
    static func coordinatedCopy(of url: URL) throws -> URL {
        let copy = FileManager.default.temporaryDirectory
            .appending(path: "picked-\(UUID().uuidString)")
            .appendingPathExtension(url.pathExtension)
        var coordinationError: NSError?, copyError: (any Error)?
        NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &coordinationError) { file in
            do { try FileManager.default.copyItem(at: file, to: copy) } catch { copyError = error }
        }
        if let error = coordinationError ?? copyError { throw error }
        return copy
    }

    /// The files behind a pick in Files: folders give the images in them (a drone's or a camera's
    /// folder), by name.
    static func images(in urls: [URL]) -> [URL] {
        urls.flatMap { url -> [URL] in
            guard url.hasDirectoryPath else { return [url] }
            let files = FileManager.default.enumerator(
                at: url, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles, .skipsPackageDescendants])
            return (files?.compactMap { $0 as? URL } ?? [])
                .filter { PhotoSet.accepts(fileExtension: $0.pathExtension) }
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        }
    }
}

/// A photo from the system picker, as the original file with its metadata: the focal length in it helps
/// the reconstruction. The picker's file goes away after the closure, so a copy stays.
struct PickedPhoto: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            let copy = FileManager.default.temporaryDirectory
                .appending(path: "picked-\(UUID().uuidString)")
                .appendingPathExtension(received.file.pathExtension)
            try FileManager.default.copyItem(at: received.file, to: copy)
            return PickedPhoto(url: copy)
        }
    }
}
