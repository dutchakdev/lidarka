import CoreGraphics
import Foundation
import ImageIO
import ScanCore
import Testing
import UniformTypeIdentifiers
@testable import Lidarka

/// «Модель із фото» (docs/dev/processing.md): picked files to a queued scan. The reconstruction itself
/// needs a device.
@MainActor
@Suite("Photos to 3D: picking and the scan", .timeLimit(.minutes(1)))
struct PhotoImportTests {
    /// `count` different little JPEGs.
    static func pictures(_ count: Int, in folder: URL, from start: Int = 0) throws -> [URL] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return try (start..<start + count).map { index in
            let context = try #require(CGContext(
                data: nil, width: 40, height: 30, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            context.setFillColor(red: CGFloat(index % 16) / 16, green: CGFloat(index / 16) / 16, blue: 0.5, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
            let image = try #require(context.makeImage())
            let url = folder.appending(path: "IMG_\(1_000 + index).JPG")
            try #require(ImageCoding.encode(image, as: .jpeg)).write(to: url)
            return url
        }
    }

    static func folder() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "photo-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    @Test func aFolderOfPhotosBecomesAQueuedScan() async throws {
        let folder = Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let camera = folder.appending(path: "DCIM", directoryHint: .isDirectory)
        _ = try Self.pictures(12, in: camera)
        try Data("notes".utf8).write(to: camera.appending(path: "notes.txt"))

        let model = PhotoImportModel(limit: 200)
        model.add(files: [camera])
        #expect(model.isBusy && !model.canCreate)
        await model.waitUntilRead()
        #expect(model.photos.count == 12 && model.skipped == PhotoImportModel.Skipped())
        #expect(model.readiness == .few && model.canCreate)
        // Read several at a time, shown and named in the order of the files.
        #expect(model.photos.map(\.url.lastPathComponent) == (1...12).map { String(format: "photo-%04d.jpg", $0) })

        // The same photos again, a file that is no picture, and four new ones.
        let again = try Self.pictures(2, in: camera) + [camera.appending(path: "notes.txt")]
        model.add(files: again + (try Self.pictures(4, in: camera, from: 12)))
        await model.waitUntilRead()
        #expect(model.photos.count == 16 && model.skipped.unusable == 3)

        model.subject = .place
        let library = ScanLibrary(root: folder.appending(path: "library", directoryHint: .isDirectory))
        let id = try await model.create(library: library, device: CaptureHarness.device)
        let item = try library.item(id)
        #expect(item.manifest.mode == .photos && item.manifest.status == .processing && item.manifest.photoSubject == .place)
        #expect(item.frames == 16 && item.frameCount == 16 && item.hasThumbnail)
        #expect(ScanLibrary.waitingForProcessing([item]).map(\.id) == [id])
        let spec = try library.prepareProcessing(id)
        #expect(!spec.usesObjectMasking && spec.ignoresBoundingBox && spec.frames == 16)
        // The person's file names stay out; their files stay where they are.
        let names = try FileManager.default.contentsOfDirectory(atPath: item.bundle.imagesURL.path(percentEncoded: false))
        #expect(names.allSatisfy { $0.hasPrefix("photo-") })
        #expect(try FileManager.default.contentsOfDirectory(atPath: camera.path(percentEncoded: false)).count == 17)
        model.close()
    }

    /// The reconstruction refuses TIFF and RAW: they go in as JPEG, with the metadata it needs.
    @Test func aTIFFGoesInAsJPEGWithItsMetadata() async throws {
        let folder = Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let picture = try Self.pictures(1, in: folder)[0]
        let tiff = folder.appending(path: "scan.TIFF")
        let source = try #require(CGImageSourceCreateWithURL(picture as CFURL, nil))
        let made = try #require(CGImageDestinationCreateWithURL(tiff as CFURL, UTType.tiff.identifier as CFString, 1, nil))
        CGImageDestinationAddImageFromSource(made, source, 0, [
            kCGImagePropertyOrientation: 6, kCGImagePropertyExifDictionary: [kCGImagePropertyExifFocalLength: 26.0],
        ] as CFDictionary)
        #expect(CGImageDestinationFinalize(made))

        let intake = PhotoIntake(folder: folder.appending(path: "in", directoryHint: .isDirectory))
        guard case .added(let photo) = try await intake.add(tiff, index: 0) else {
            Issue.record("the TIFF was refused")
            return
        }
        #expect(photo.url.lastPathComponent == "photo-0001.jpg")
        let read = try #require(CGImageSourceCreateWithURL(photo.url as CFURL, nil))
        #expect(CGImageSourceGetType(read) as String? == UTType.jpeg.identifier)
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(read, 0, nil) as? [CFString: Any])
        #expect(properties[kCGImagePropertyOrientation] as? Int == 6)
        #expect((properties[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifFocalLength] as? Double == 26)
        #expect(try await intake.add(tiff, index: 1) == .duplicate)

        // A name says TIFF, the bytes don't.
        let fake = folder.appending(path: "broken.tif")
        try Data("not a picture".utf8).write(to: fake)
        #expect(try await intake.add(fake, index: 2) == .unsupported)
        #expect(FileManager.default.fileExists(atPath: tiff.path(percentEncoded: false)))
    }

    @Test func tooFewPhotosDontStartAndTooManyStayOut() async throws {
        let folder = Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = PhotoImportModel(limit: 11)
        model.add(files: try Self.pictures(6, in: folder))
        await model.waitUntilRead()
        #expect(model.readiness == .tooFew(missing: 4) && !model.canCreate)
        model.add(files: try Self.pictures(8, in: folder, from: 6))
        await model.waitUntilRead()
        #expect(model.photos.count == 11 && model.skipped.overLimit == 3 && model.canCreate)
        await model.removeAll()
        // Photos picked twice take no place from the others.
        let some = try Self.pictures(5, in: folder)
        model.add(files: some + some + (try Self.pictures(9, in: folder, from: 5)))
        await model.waitUntilRead()
        #expect(model.photos.count == 11 && model.skipped == PhotoImportModel.Skipped(unusable: 5, overLimit: 3))
        #expect(model.photos.map(\.index) == model.photos.map(\.index).sorted())
        await model.removeAll()
        #expect(model.photos.isEmpty && model.readiness == .empty && !model.canCreate)
        // After «Прибрати всі» the same photos can be picked again.
        model.add(files: try Self.pictures(1, in: folder))
        await model.waitUntilRead()
        #expect(model.photos.count == 1)
        model.close()
    }

    /// Photos taken elsewhere: the app's camera can't add to them.
    @Test func tooLittleOverlapSpeaksOfPhotos() {
        let code = ProcessingFailureCode.notEnoughImages
        #expect(code.reason(for: .photos).key != code.reason(for: .object).key)
        #expect(ProcessingFailureCode.outOfMemory.reason(for: .photos).key == ProcessingFailureCode.outOfMemory.reason(for: .object).key)
    }

    /// The entry is on every device; one that can't reconstruct says so instead of hiding it.
    @Test func everyDeviceIsToldWhetherItCan() {
        let without = DeviceCapabilities(
            hasLiDAR: false, supportsObjectCapture: false, supportsRoomPlan: false, supportsNativeSplatRendering: true)
        #expect(without.availability(of: .photos) == .unavailable(.noPhotogrammetry))
        #expect(without.availability(of: .photos).explanation != nil && without.availability(of: .photos).rowStatus == .unavailable)
        // Asked by itself: a device without LiDAR that can reconstruct is offered it.
        let able = DeviceCapabilities(
            hasLiDAR: false, supportsObjectCapture: false, supportsRoomPlan: false, supportsNativeSplatRendering: true,
            supportsPhotogrammetry: true)
        #expect(able.availability(of: .photos) == .available)
        #expect(ReleaseScope.current.listedModes.contains(.photos))
        #expect(!CaptureModeMenu.modes(for: able).contains(.photos), "photos are picked, not captured")
    }
}
