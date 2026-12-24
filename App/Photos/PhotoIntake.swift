import CoreTransferable
import CryptoKit
import Foundation
import ImageIO
import ScanCore
import UniformTypeIdentifiers

/// The photos picked for a model, copied into a folder of their own until the scan is made from them.
/// The person's library and files are only read. A photo picked twice is kept once (by its bytes).
actor PhotoIntake {
    struct Photo: Identifiable, Equatable, Sendable {
        /// The content's SHA-256.
        let id: String
        /// Its place among everything picked: several are read at once and finish in any order.
        let index: Int
        let url: URL
    }

    enum Outcome: Equatable, Sendable {
        case added(Photo)
        case duplicate
        /// Not an image the reconstruction reads.
        case unsupported
    }

    nonisolated let folder: URL
    private var seen: Set<String> = []

    init(folder: URL = FileManager.default.temporaryDirectory.appending(path: "photos-\(UUID().uuidString)", directoryHint: .isDirectory)) {
        self.folder = folder
    }

    /// Takes a copy of `file` (`moving`: the file itself, when it is already a copy). `index` names it
    /// and is used once.
    func add(_ file: URL, index: Int, moving: Bool = false) throws -> Outcome {
        guard PhotoSet.accepts(fileExtension: file.pathExtension) else { return .unsupported }
        let digest = try Self.digest(of: file)
        guard !seen.contains(digest) else { return .duplicate }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appending(path: PhotoSet.fileName(index: index, fileExtension: file.pathExtension))
        if PhotoSet.needsConversion(fileExtension: file.pathExtension) {
            guard Self.convert(file, to: target) else { return .unsupported }
        } else if moving {
            try FileManager.default.moveItem(at: file, to: target)
        } else {
            try FileManager.default.copyItem(at: file, to: target)
        }
        seen.insert(digest)
        return .added(Photo(id: digest, index: index, url: target))
    }

    func removeAll() {
        try? FileManager.default.removeItem(at: folder)
        seen = []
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
