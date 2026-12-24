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
