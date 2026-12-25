import Foundation
import Testing
@testable import ScanCore

@Suite("Photos: the set, its scan and the model's unknown size")
struct PhotoSetTests {
    static let device = CaptureDevice(model: "iPhone19,2", systemVersion: "27.2", tier: .full)

    @Test(arguments: [
        (0, PhotoSet.Readiness.empty), (1, .tooFew(missing: 9)), (9, .tooFew(missing: 1)), (10, .few), (19, .few),
        (20, .good), (200, .good),
    ])
    func readiness(count: Int, expected: PhotoSet.Readiness) {
        #expect(PhotoSet.readiness(count: count) == expected)
    }

    @Test func aSetOfFilesHasOneName() {
        let name = PhotoSet.fingerprint(of: ["photo-0001.heic", "photo-0002.heic"])
        #expect(name == PhotoSet.fingerprint(of: ["photo-0002.heic", "photo-0001.heic"]) && name.count <= 16)
        #expect(name != PhotoSet.fingerprint(of: ["photo-0001.heic"]) && name != PhotoSet.fingerprint(of: ["photo-0001.heic", "photo-0003.heic"]))
        // Checked against another FNV-1a.
        #expect(PhotoSet.fingerprint(of: ["a"]) == "af63dc4c8601ec8c")
    }

    @Test func filesKeepTheirOrderAndLoseTheirNames() {
        #expect(PhotoSet.fileName(index: 0, fileExtension: "HEIC") == "photo-0001.heic")
        #expect(PhotoSet.fileName(index: 199, fileExtension: "jpg") == "photo-0200.jpg")
        #expect(PhotoSet.fileName(index: 12_344, fileExtension: "jpg") == "photo-12345.jpg")
        #expect(PhotoSet.accepts(fileExtension: "JPEG") && PhotoSet.accepts(fileExtension: "dng"))
        // Types the reconstruction refuses never reach it under their own names.
        #expect(PhotoSet.fileName(index: 0, fileExtension: "HEIF") == "photo-0001.heic")
        #expect(PhotoSet.fileName(index: 0, fileExtension: "DNG") == "photo-0001.jpg" && PhotoSet.needsConversion(fileExtension: "Tif"))
        #expect(!PhotoSet.needsConversion(fileExtension: "heif"))
        #expect(!PhotoSet.accepts(fileExtension: "mov") && !PhotoSet.accepts(fileExtension: ""))
        for index in [0, 199, 12_344] {
            #expect(PhotoSet.index(ofFile: PhotoSet.fileName(index: index, fileExtension: "heic")) == index)
        }
        for name in ["thumbnail.jpg", "photo-1.heic", "photo-0000.heic", "photo-0001.HEIC", "photo-0001.heic.jpg", "photo-0001", "draft.json"] {
            #expect(PhotoSet.index(ofFile: name) == nil, "\(name)")
        }
    }

    /// Photos of a place keep everything; photos of an object drop the background.
    @Test(arguments: PhotoSubject.allCases)
    func theSubjectDecidesWhatIsKept(_ subject: PhotoSubject) throws {
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        let photo = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).heic")
        try Data(count: 32).write(to: photo)
        let manifest = PhotoSet.manifest(name: "Facade", subject: subject, count: 1, device: Self.device, now: LibraryFixture.now)
        #expect(manifest.status == .processing && manifest.mode == .photos)
        let bundle = try fixture.library.addScan(manifest, files: [BundleFile(source: photo, path: "capture/images/photo-0001.heic")])
        #expect(try bundle.readManifest() == manifest)
        #expect(ScanLibrary.waitingForProcessing(try fixture.library.load().items).map(\.id) == [manifest.id])

        let spec = try fixture.library.prepareProcessing(manifest.id)
        #expect(spec.frames == 1)
        #expect(spec.usesObjectMasking == (subject == .object))
        #expect(spec.ignoresBoundingBox == (subject == .place))
        #expect(spec.isolatesObject == (subject == .object))

        // The model's size is not real, and says so; the pipeline names the photos.
        try Data(count: 64).write(to: spec.outputURL)
        let done = try fixture.library.completeProcessing(
            manifest.id, modelPath: spec.outputPath, metrics: ProcessedModelMetrics(extentsMetres: [1, 1, 1]),
            systemMajorVersion: 27, now: LibraryFixture.now)
        let model = try #require(done.models.last)
        #expect(model.pipelineVersion == "photos-reduced-ios27")
        #expect(model.scale == .unknown && !model.hasRealSize)
        #expect(try fixture.manifest(manifest.id) == done)
    }

    /// The app's camera measures distances: with enough of them the model has its real size.
    @Test(arguments: [(20, 20, true), (20, 10, true), (20, 9, false), (20, 0, false), (0, 0, false)])
    func distancesGiveTheRealSize(photos: Int, withDepth: Int, isKnown: Bool) throws {
        #expect(PhotoSet.knowsSize(photos: photos, withDepth: withDepth) == isKnown)
        // Photos the reconstruction turned down may have been the measured ones.
        #expect(PhotoSet.knowsSize(photos: photos, withDepth: withDepth, unused: 3) == (withDepth == 20))
        guard photos > 0 else { return }
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        let manifest = PhotoSet.manifest(
            name: "Vase", subject: .object, count: photos, withDepth: withDepth, device: Self.device, now: LibraryFixture.now)
        let files = try (0..<photos).map { index in
            let photo = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).heic")
            try Data(count: 8).write(to: photo)
            return BundleFile(source: photo, path: "capture/images/" + PhotoSet.fileName(index: index, fileExtension: "heic"))
        }
        let bundle = try fixture.library.addScan(manifest, files: files)
        #expect(try bundle.readManifest().photosWithDepth == (withDepth > 0 ? withDepth : nil))
        let spec = try fixture.library.prepareProcessing(manifest.id)
        try Data(count: 64).write(to: spec.outputURL)
        let done = try fixture.library.completeProcessing(
            manifest.id, modelPath: spec.outputPath, metrics: ProcessedModelMetrics(extentsMetres: [0.2, 0.3, 0.2]),
            systemMajorVersion: 27, unusedFrames: 0, now: LibraryFixture.now)
        #expect(done.models.last?.hasRealSize == isKnown && done.models.last?.scale == (isKnown ? nil : .unknown))
    }

    /// Photos taken with the app's camera outlive a closed sheet and a crash.
    @Test func aDraftIsReadBackWithoutLostFiles() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("draft-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(PhotoDraft.read(from: folder) == nil)
        let photos = [
            PhotoDraft.Photo(id: "b", file: "photo-0002.heic", index: 1, shotAs: .object, slot: .init(level: 1, place: 4), hasDepth: true),
            PhotoDraft.Photo(id: "a", file: "photo-0001.jpg", index: 0),
            PhotoDraft.Photo(id: "gone", file: "photo-0003.heic", index: 2),
            PhotoDraft.Photo(id: "outside", file: "../secret.heic", index: 3),
        ]
        for photo in photos where photo.id != "gone" {
            try Data(count: 4).write(to: folder.appendingPathComponent(photo.file))
        }
        defer { try? FileManager.default.removeItem(at: folder.appendingPathComponent("../secret.heic")) }
        try PhotoDraft(subject: .place, photos: photos).write(to: folder)
        let read = try #require(PhotoDraft.read(from: folder))
        #expect(read.subject == .place && read.photos == [photos[1], photos[0]])
        try Data("{".utf8).write(to: folder.appendingPathComponent(PhotoDraft.fileName))
        #expect(PhotoDraft.read(from: folder) == nil)
    }

    @Test func otherModesKeepTheirRealSize() {
        let entry = ModelEntry(path: "models/a.usdz", quality: .onDevice, pipelineVersion: "oc-reduced-ios27", createdAt: Date())
        #expect(entry.scale == nil && entry.hasRealSize)
        var measured = entry
        measured.scale = .reference
        #expect(measured.hasRealSize)
    }

    /// Any device lists the mode; only one that reconstructs offers it. LiDAR alone doesn't decide.
    @Test func photosFollowPhotogrammetryNotLiDAR() {
        let phone = DeviceCapabilitiesTests.iPhoneWithoutLiDAR
        #expect(phone.availability(of: .photos) == .unavailable(.noPhotogrammetry))
        var able = phone
        able.supportsPhotogrammetry = true
        #expect(able.availability(of: .photos) == .available)
        #expect(able.tier == .limited && able.availability(of: .object) == .unavailable(.noLiDAR))
        #expect(DeviceCapabilitiesTests.iPhoneProWithLiDAR.availability(of: .photos) == .available)
        #expect(DeviceCapabilitiesTests.iPadPro2020.availability(of: .photos) == .unavailable(.noPhotogrammetry))
        // It isn't a camera mode.
        #expect(!CaptureModeMenu.modes(for: DeviceCapabilitiesTests.iPhoneProWithLiDAR).contains(.photos))
    }
}
