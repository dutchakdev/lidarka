import Foundation
import Testing
@testable import ScanCore

@Suite("Scan bundle on disk")
struct ScanBundleTests {
    let library: URL

    init() throws {
        library = FileManager.default.temporaryDirectory
            .appendingPathComponent("lk-bundle-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
    }

    @Test func createsTheLayoutAndReadsTheManifestBack() throws {
        let manifest = ScanManifestTests.sample()
        let bundle = try ScanBundle.create(in: library, manifest: manifest)
        defer { try? FileManager.default.removeItem(at: library) }

        #expect(bundle.root.lastPathComponent == "6F1C2A3B-4D5E-4F60-8A9B-0C1D2E3F4A5B.scan")
        for folder in [bundle.imagesURL, bundle.checkpointURL, bundle.modelsURL] {
            var isDirectory: ObjCBool = false
            #expect(FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory))
            #expect(isDirectory.boolValue)
        }
        #expect(try bundle.readManifest() == manifest)
    }

    @Test func refusesToOverwriteABundle() throws {
        let manifest = ScanManifestTests.sample()
        try ScanBundle.create(in: library, manifest: manifest)
        defer { try? FileManager.default.removeItem(at: library) }
        #expect(throws: ScanBundleError.alreadyExists("6F1C2A3B-4D5E-4F60-8A9B-0C1D2E3F4A5B.scan")) {
            try ScanBundle.create(in: library, manifest: manifest)
        }
    }

    @Test func refusesAManifestWhoseIdDoesNotMatchTheFolder() throws {
        let bundle = try ScanBundle.create(in: library, manifest: ScanManifestTests.sample())
        defer { try? FileManager.default.removeItem(at: library) }
        var other = ScanManifestTests.sample()
        other.id = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        try bundle.write(other)
        #expect(throws: ScanBundleError.self) { try bundle.readManifest() }
    }

    @Test func updatesTheManifestInPlace() throws {
        let bundle = try ScanBundle.create(in: library, manifest: ScanManifestTests.sample())
        defer { try? FileManager.default.removeItem(at: library) }
        var manifest = try bundle.readManifest()
        manifest.status = .ready
        manifest.capture = CaptureStats(frames: 186, passes: 3, durationSeconds: 312)
        manifest.models.append(ModelEntry(
            path: bundle.newModelPath(quality: .onDevice, fileExtension: "usdz", existing: manifest.models),
            quality: .onDevice, pipelineVersion: "oc-reduced-1", createdAt: ScanManifestTests.created,
            triangles: 48_210, dimensionsMillimetres: Dimensions(x: 144, y: 246, z: 144),
            accuracyMillimetres: 2, textureSize: 2048
        ))
        try bundle.write(manifest)
        #expect(try bundle.readManifest() == manifest)
        #expect(bundle.url(of: manifest.models[0]).lastPathComponent == "on-device.usdz")
    }

    @Test func namesNewModelsWithoutClashing() {
        let bundle = ScanBundle(root: library)
        let first = ModelEntry(path: "models/on-device.usdz", quality: .onDevice, pipelineVersion: "a", createdAt: .distantPast)
        let second = ModelEntry(path: "models/on-device-2.usdz", quality: .onDevice, pipelineVersion: "a", createdAt: .distantPast)
        #expect(bundle.newModelPath(quality: .onDevice, fileExtension: "usdz", existing: []) == "models/on-device.usdz")
        #expect(bundle.newModelPath(quality: .onDevice, fileExtension: "usdz", existing: [first]) == "models/on-device-2.usdz")
        #expect(bundle.newModelPath(quality: .onDevice, fileExtension: "usdz", existing: [first, second]) == "models/on-device-3.usdz")
        #expect(bundle.newModelPath(quality: .max, fileExtension: "usdz", existing: [first]) == "models/max.usdz")
    }

    @Test func measuresUsageByPart() throws {
        let bundle = try ScanBundle.create(in: library, manifest: ScanManifestTests.sample())
        defer { try? FileManager.default.removeItem(at: library) }
        try Data(count: 1_000).write(to: bundle.imagesURL.appendingPathComponent("0001.heic"))
        try Data(count: 500).write(to: bundle.checkpointURL.appendingPathComponent("state.bin"))
        try Data(count: 300).write(to: bundle.modelsURL.appendingPathComponent("on-device.usdz"))
        try Data(count: 20).write(to: bundle.thumbnailURL)
        let usage = bundle.usage()
        #expect(usage.raw == 1_500)
        #expect(usage.models == 300)
        let manifestBytes = Int64(try Data(contentsOf: bundle.manifestURL).count)
        #expect(usage.other == 20 + manifestBytes)
        #expect(usage.total == 1_820 + manifestBytes)
    }
}

@Suite("scan.json manifest: status and models")
struct ScanManifestStatusTests {
    @Test func readsAnEarlyManifestWithoutStatusAsCaptured() throws {
        let early = """
        {"schemaVersion":1,"id":"6F1C2A3B-4D5E-4F60-8A9B-0C1D2E3F4A5B","name":"Mug",
         "createdAt":"2026-12-05T10:00:00Z","mode":"object",
         "device":{"model":"iPhone19,7","systemVersion":"27.3","tier":"full"},"models":[]}
        """
        let manifest = try ScanManifest.decode(from: Data(early.utf8))
        #expect(manifest.status == .captured)
        #expect(manifest.capture == nil)
        #expect(manifest.failure == nil)
    }

    @Test func roundTripsStatusStatsAndFailure() throws {
        var manifest = ScanManifestTests.sample()
        manifest.status = .failed
        manifest.capture = CaptureStats(frames: 92, passes: 1)
        manifest.failure = ScanFailure(code: "reconstruction-failed", message: "out of memory", at: ScanManifestTests.created)
        #expect(try ScanManifest.decode(from: manifest.encoded()) == manifest)
    }

    @Test func picksTheBestNewestModel() {
        let at = ScanManifestTests.created
        let preview = ModelEntry(path: "models/preview.usdz", quality: .preview, pipelineVersion: "a", createdAt: at)
        let device1 = ModelEntry(path: "models/on-device.usdz", quality: .onDevice, pipelineVersion: "a", createdAt: at)
        let device2 = ModelEntry(path: "models/on-device-2.usdz", quality: .onDevice, pipelineVersion: "b", createdAt: at)
        let max = ModelEntry(path: "models/max.usdz", quality: .max, pipelineVersion: "a", createdAt: at)
        #expect(ScanManifestTests.sample(models: []).bestModel == nil)
        #expect(ScanManifestTests.sample(models: [preview, device1, device2]).bestModel == device2)
        #expect(ScanManifestTests.sample(models: [max, device1, device2]).bestModel == max)
    }
}
