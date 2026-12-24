import Foundation
import Testing
@testable import ScanCore

@Suite("Scan origin in the manifest")
struct ScanOriginTests {
    @Test func capturedScansHaveNoOriginAndWriteNoKey() throws {
        let manifest = ScanManifestTests.sample()
        #expect(manifest.origin == nil)
        let json = try #require(String(data: manifest.encoded(), encoding: .utf8))
        #expect(!json.contains("origin"))
    }

    @Test func importedOriginRoundTrips() throws {
        var manifest = ScanManifestTests.sample()
        manifest.origin = .imported(fileName: "chair_oak.zip", format: "obj", fileBytes: 12_345)
        let json = try #require(String(data: manifest.encoded(), encoding: .utf8))
        #expect(json.contains(#""kind" : "imported""#))
        #expect(try ScanManifest.decode(from: manifest.encoded()) == manifest)
    }

    @Test func demoOriginRoundTrips() throws {
        var manifest = ScanManifestTests.sample()
        manifest.origin = .demo
        #expect(try ScanManifest.decode(from: manifest.encoded()).origin?.kind == .demo)
    }

    /// A manifest written before the key existed still reads (as captured).
    @Test func readsManifestsWithoutTheKey() throws {
        var object = try #require(
            JSONSerialization.jsonObject(with: ScanManifestTests.sample().encoded()) as? [String: Any])
        object.removeValue(forKey: "origin")
        let data = try JSONSerialization.data(withJSONObject: object)
        #expect(try ScanManifest.decode(from: data).origin == nil)
    }

    /// A kind a newer build invents doesn't make the scan unreadable here.
    @Test func keepsAnUnknownKind() throws {
        var object = try #require(
            JSONSerialization.jsonObject(with: ScanManifestTests.sample().encoded()) as? [String: Any])
        object["origin"] = ["kind": "shared-link", "fileName": "x.usdz", "future": 1]
        let data = try JSONSerialization.data(withJSONObject: object)
        let origin = try #require(try ScanManifest.decode(from: data).origin)
        #expect(origin.kind.rawValue == "shared-link")
        #expect(origin.fileName == "x.usdz")
    }

    /// The previous build's decoder (no `origin` property) ignores the key: unknown keys are
    /// ignored within a schema, as `ignoresUnknownKeysOfTheSameSchema` checks.
    @Test func olderReadersIgnoreTheKey() throws {
        struct PreviousManifest: Decodable {
            let schemaVersion: Int
            let name: String
            let models: [ModelEntry]
        }
        var manifest = ScanManifestTests.sample()
        manifest.origin = .imported(fileName: "a.glb", format: "glb")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let old = try decoder.decode(PreviousManifest.self, from: manifest.encoded())
        #expect(old.name == "Mug")
    }
}

@Suite("Scan library: adding scans and models")
struct ScanLibraryAddTests {
    static func temporaryFile(_ name: String, bytes: Int) throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("lk-add-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        try Data(count: bytes).write(to: url)
        return url
    }

    static func importedManifest(id: UUID = UUID(), modelPath: String = "models/imported.usdz") -> ScanManifest {
        ScanManifest(
            id: id, name: "chair_oak", createdAt: LibraryFixture.now, mode: .object,
            device: CaptureDevice(model: "iPhone19,2", systemVersion: "27.3", tier: .full), status: .ready,
            models: [ModelEntry(path: modelPath, quality: .onDevice, pipelineVersion: "import-obj", createdAt: LibraryFixture.now)],
            origin: .imported(fileName: "chair_oak.zip", format: "obj"))
    }

    @Test func addsAnImportedScanThatListsAsReady() throws {
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        let model = try Self.temporaryFile("m.usdz", bytes: 500)
        let thumbnail = try Self.temporaryFile("t.jpg", bytes: 40)
        let manifest = Self.importedManifest()
        let bundle = try fixture.library.addScan(manifest, files: [
            BundleFile(source: model, path: "models/imported.usdz"),
            BundleFile(source: thumbnail, path: "thumbnail.jpg"),
        ])
        #expect(!fixture.exists(model))
        let items = try fixture.library.load().items
        #expect(items.count == 1)
        let item = try #require(items.first)
        // The same folder (macOS lists the temporary directory under /private, so URLs differ).
        #expect(item.bundle.root.lastPathComponent == bundle.root.lastPathComponent)
        #expect(item.id == manifest.id)
        #expect(item.manifest.origin?.kind == .imported)
        #expect(item.manifest.status == .ready)
        #expect(item.availableModel?.path == "models/imported.usdz")
        #expect(item.hasThumbnail)
        #expect(item.usage.models == 500)
        #expect(!item.hasRawData)
        #expect(!item.canReprocess)
        // Nothing is left in staging.
        let staged = try FileManager.default.contentsOfDirectory(atPath: fixture.library.stagingRoot.path)
        #expect(staged.isEmpty)
    }

    @Test func refusesAManifestWhoseModelIsNotAmongTheFiles() throws {
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        let other = try Self.temporaryFile("x.usdz", bytes: 10)
        #expect(throws: BundleFileError.missing("models/imported.usdz")) {
            try fixture.library.addScan(Self.importedManifest(), files: [BundleFile(source: other, path: "models/other.usdz")])
        }
        #expect(try fixture.library.load().items.isEmpty)
    }

    @Test(arguments: ["../escape.usdz", "/tmp/x", "models/../../x"])
    func refusesUnsafeFilePaths(_ path: String) throws {
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        let model = try Self.temporaryFile("m.usdz", bytes: 10)
        #expect(throws: ScanManifestError.invalidModelPath(path)) {
            try fixture.library.addScan(Self.importedManifest(), files: [
                BundleFile(source: model, path: "models/imported.usdz"), BundleFile(source: model, path: path),
            ])
        }
    }

    /// Photos picked for a model are asked for only once: a failed scan gives them back.
    @Test func whatWasMovedGoesBackWhenAScanFails() throws {
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        let model = try Self.temporaryFile("m.usdz", bytes: 10)
        let gone = model.deletingLastPathComponent().appendingPathComponent("gone.jpg")
        #expect(throws: (any Error).self) {
            try fixture.library.addScan(Self.importedManifest(), files: [
                BundleFile(source: model, path: "models/imported.usdz"), BundleFile(source: gone, path: "thumbnail.jpg"),
            ])
        }
        #expect(fixture.exists(model))
        #expect(try fixture.library.load().items.isEmpty)
    }

    @Test func refusesAnExistingId() throws {
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        let id = UUID()
        try fixture.scan("Existing", id: id)
        let model = try Self.temporaryFile("m.usdz", bytes: 10)
        #expect(throws: ScanBundleError.self) {
            try fixture.library.addScan(Self.importedManifest(id: id), files: [BundleFile(source: model, path: "models/imported.usdz")])
        }
        #expect(fixture.exists(model))
        #expect(try fixture.manifest(id).name == "Existing")
    }

    @Test func addsAnEditedModelAsANewVersion() throws {
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        let bundle = try fixture.scan("Vase", frames: 3, model: .onDevice)
        let id = try bundle.readManifest().id
        let edited = try Self.temporaryFile("edit.usdz", bytes: 700)
        let entry = ModelEntry(
            path: "ignored", quality: .onDevice, pipelineVersion: "1.0.0+edit", createdAt: LibraryFixture.now,
            triangles: 1_000, dimensionsMillimetres: Dimensions(x: 1, y: 2, z: 3))
        let added = try fixture.library.addModel(to: id, moving: edited, entry: entry)
        #expect(added.path == "models/on-device-2.usdz")
        #expect(!fixture.exists(edited))
        let manifest = try fixture.manifest(id)
        #expect(manifest.models.count == 2)
        #expect(manifest.models.first?.path == "models/on-device.usdz")
        #expect(manifest.models.last == added)
        #expect(manifest.bestModel == added)
        #expect(try fixture.library.item(id).availableModel == added)
        #expect(try fixture.library.item(id).usage.models == 1_000)
    }

    @Test func skipsAPathTakenByAnOrphanFile() throws {
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        let bundle = try fixture.scan("Vase", model: .max)
        let id = try bundle.readManifest().id
        try Data(count: 5).write(to: bundle.modelsURL.appendingPathComponent("max-2.usdz"))
        let edited = try Self.temporaryFile("edit.usdz", bytes: 7)
        let added = try fixture.library.addModel(
            to: id, moving: edited,
            entry: ModelEntry(path: "", quality: .max, pipelineVersion: "x+edit", createdAt: LibraryFixture.now))
        #expect(added.path == "models/max-3.usdz")
    }

    @Test func refusesToAddAModelWhileBusy() throws {
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        let bundle = try fixture.scan("Busy", status: .processing, frames: 2, model: .onDevice)
        let id = try bundle.readManifest().id
        let edited = try Self.temporaryFile("edit.usdz", bytes: 7)
        #expect(throws: ScanLibraryError.busy(.processing)) {
            try fixture.library.addModel(
                to: id, moving: edited,
                entry: ModelEntry(path: "", quality: .onDevice, pipelineVersion: "x", createdAt: LibraryFixture.now))
        }
        #expect(fixture.exists(edited))
    }
}
