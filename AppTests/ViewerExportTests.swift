import CoreGraphics
import Foundation
import MeshCore
import ModelIO
import ScanCore
import simd
import Testing
@testable import Lidarka

/// MVP step 5 on the Simulator: export to files, loading back through Model I/O, import into a
/// library, the orbit camera's math, the edit's manifest entry, the licences.
@Suite("Viewer, editing, export and import: the app layer", .timeLimit(.minutes(1)))
struct ViewerExportTests {
    static let vase = DemoModel.vase()

    static func folder(_ name: String) -> URL {
        FileManager.default.temporaryDirectory.appending(path: "\(name)-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    static func request(_ formats: [ExportFormat], preset: ExportPreset = .arWeb, asPointCloud: Bool = false) -> ExportRequest {
        ExportRequest(
            formats: formats, options: preset.defaultOptions, title: "Керамічна ваза", fileBaseName: "Керамічна ваза",
            asPointCloud: asPointCloud)
    }

    // MARK: Export (S20)

    @Test func sharingWritesOneFilePerFormatWithTheOBJZipped() throws {
        let folder = Self.folder("export-share")
        defer { try? FileManager.default.removeItem(at: folder) }
        let urls = try ExportPipeline.export(
            .mesh(Self.vase), request: Self.request(ExportFormat.allCases), to: folder, zipMultiFile: true)

        #expect(urls.count == ExportFormat.allCases.count)
        for url in urls {
            let size = try #require(try url.resourceValues(forKeys: [.fileSizeKey]).fileSize)
            #expect(size > 0, "\(url.lastPathComponent)")
        }
        let obj = try #require(urls.first { $0.lastPathComponent.hasSuffix("-obj.zip") })
        let entries = try ZipReader.entries(in: Data(contentsOf: obj)).map(\.path)
        #expect(entries.contains { $0.hasSuffix(".obj") })
        #expect(entries.contains { $0.hasSuffix(".mtl") })
        #expect(entries.count == 3, "OBJ, MTL and the texture: \(entries)")
    }

    @Test func savingToFilesKeepsTheOBJFilesApart() throws {
        let folder = Self.folder("export-files")
        defer { try? FileManager.default.removeItem(at: folder) }
        let urls = try ExportPipeline.export(.mesh(Self.vase), request: Self.request([.obj]), to: folder, zipMultiFile: false)
        #expect(Set(urls.map(\.pathExtension)).isSuperset(of: ["obj", "mtl"]))
        #expect(!urls.contains { $0.pathExtension == "zip" })
    }

    @Test func aMeshAsAPointCloudGoesOutAsPLYOnly() throws {
        let folder = Self.folder("export-cloud")
        defer { try? FileManager.default.removeItem(at: folder) }
        let urls = try ExportPipeline.export(
            .mesh(Self.vase), request: Self.request([.ply, .stl], preset: .pointCloud, asPointCloud: true), to: folder,
            zipMultiFile: true)
        let ply = try #require(urls.first)
        #expect(urls.count == 1)
        #expect(ply.pathExtension == "ply")
        guard case .pointCloud(let cloud) = try PLYReader.read(Data(contentsOf: ply)) else {
            Issue.record("the PLY holds a mesh")
            return
        }
        // One point per distinct position: the UV seam's copies become one point.
        let expected = PointCloud(vertices: Self.vase, texture: nil).count
        #expect(expected < Self.vase.vertexCount)
        #expect(cloud.count == expected)
        #expect(cloud.colors != nil)
    }

    @Test func rawDataIsAZipOfTheFrames() throws {
        let folder = Self.folder("export-raw")
        defer { try? FileManager.default.removeItem(at: folder) }
        let bundle = ScanBundle(root: folder.appending(path: "scan", directoryHint: .isDirectory))
        try FileManager.default.createDirectory(at: bundle.imagesURL, withIntermediateDirectories: true)
        for index in 1...3 {
            try Data(repeating: UInt8(index), count: 1_000).write(to: bundle.imagesURL.appending(path: "frame-\(index).heic"))
        }

        let zip = try ExportPipeline.exportRawData(of: bundle, fileBaseName: "Ваза", to: folder.appending(path: "out"))
        let entries = try ZipReader.entries(in: Data(contentsOf: zip))
        let base = ExportFileName.make(from: "Ваза")
        #expect(zip.lastPathComponent == "\(base)-frames.zip")
        #expect(entries.map(\.path) == (1...3).map { "\(base)-frames/frame-\($0).heic" })
        #expect(ExportPipeline.rawDataBytes(of: bundle) == 3_000)
        #expect(!ExportPipeline.rawDataHasCameraPoses(bundle))
    }

    @Test func quickLidarRawDataCarriesTheCameras() throws {
        let folder = Self.folder("export-raw-lidar")
        defer { try? FileManager.default.removeItem(at: folder) }
        let bundle = ScanBundle(root: folder.appending(path: "scan", directoryHint: .isDirectory))
        try LidarReplayEngineTests.writeCapture(into: bundle.captureURL, frames: 6)
        #expect(ExportPipeline.rawDataHasCameraPoses(bundle))

        let zip = try ExportPipeline.exportRawData(of: bundle, fileBaseName: "Кімната", to: folder.appending(path: "out"))
        let data = try Data(contentsOf: zip)
        let entries = try ZipReader.entries(in: data)
        let base = ExportFileName.make(from: "Кімната")
        let paths = Set(entries.map(\.path))
        #expect(paths == [
            "\(base)-frames/images/kf-000001.jpg", "\(base)-frames/images/kf-000002.jpg",
            "\(base)-frames/transforms.json",
            "\(base)-frames/sparse/0/cameras.txt", "\(base)-frames/sparse/0/images.txt", "\(base)-frames/sparse/0/points3D.txt",
            "\(base)-frames/lidar/session.json", "\(base)-frames/lidar/frames.jsonl", "\(base)-frames/lidar/depth.bin",
        ])
        // Nerfstudio's paths are relative to transforms.json and point at the images in the ZIP.
        let transforms = try #require(entries.first { $0.path.hasSuffix("transforms.json") })
        let json = try #require(try JSONSerialization.jsonObject(with: ZipReader.contents(of: transforms, in: data)) as? [String: Any])
        let frames = try #require(json["frames"] as? [[String: Any]])
        #expect(frames.count == 2)
        for frame in frames {
            let path = try #require(frame["file_path"] as? String)
            #expect(paths.contains("\(base)-frames/\(path)"))
        }
        // COLMAP: one image line pair per keyframe, named as in images/.
        let images = try #require(entries.first { $0.path.hasSuffix("sparse/0/images.txt") })
        let text = String(decoding: try ZipReader.contents(of: images, in: data), as: UTF8.self)
        #expect(text.contains(" kf-000001.jpg") && text.contains(" kf-000002.jpg"))
        // The camera files were written beside the ZIP only for the copy.
        #expect(try FileManager.default.contentsOfDirectory(atPath: zip.deletingLastPathComponent().path) == [zip.lastPathComponent])

        let lidar = bundle.captureURL.appending(path: "lidar")
        #expect(ExportPipeline.rawDataBytes(of: bundle) == ScanLibrary.bytes(under: bundle.imagesURL) + ScanLibrary.bytes(under: lidar))
        #expect(ViewerL10n.presetDetail(.rawData, cameraPoses: true) == String(localized: ViewerL10n.presetRawPosesDetail))
    }

    @Test func noFramesNoRawData() throws {
        let folder = Self.folder("export-raw-empty")
        defer { try? FileManager.default.removeItem(at: folder) }
        let bundle = ScanBundle(root: folder)
        #expect(throws: ExportPipelineError.noRawData) {
            try ExportPipeline.exportRawData(of: bundle, fileBaseName: "x", to: folder)
        }
    }

    // MARK: Loading (S16, S28)

    /// MeshCore's USDZ read back by Model I/O: the editor's and the export's route for USDZ.
    @Test func theUSDZWriterRoundTripsThroughModelIO() throws {
        let folder = Self.folder("load-usdz")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "vase.usdz")
        try USDZWriter.archive(Self.vase, name: "Vase", baseName: "vase").write(to: url)

        let loaded = try ModelFileLoader.load(url, workDirectory: folder)
        guard case .mesh(let mesh) = loaded.geometry else {
            Issue.record("a USDZ loads as a mesh")
            return
        }
        #expect(loaded.format == .usdz)
        #expect(loaded.originalUSDZ == url)
        #expect(mesh.triangleCount == Self.vase.triangleCount)
        let size = try #require(mesh.bounds?.size)
        let expected = try #require(Self.vase.bounds?.size)
        #expect(simd_length(size - expected) < 0.001, "\(size) vs \(expected)")
        #expect(mesh.material?.baseColorTexture != nil, "the glaze texture inside the package")
    }

    @Test func formatsAreDetectedByExtensionThenByContent() throws {
        let folder = Self.folder("detect")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func file(_ name: String, _ head: String) throws -> URL {
            let url = folder.appending(path: name)
            try Data(head.utf8).write(to: url)
            return url
        }
        #expect(ModelFileFormat.detect(try file("Chair.OBJ", "v 0 0 0")) == .obj)
        #expect(ModelFileFormat.detect(try file("inbox-1", "glTF\u{2}")) == .glb)
        #expect(ModelFileFormat.detect(try file("inbox-2", "ply\nformat ascii 1.0")) == .ply)
        #expect(ModelFileFormat.detect(try file("inbox-3", "solid cube")) == .stl)
        #expect(ModelFileFormat.detect(try file("model.fbx", "Kaydara FBX Binary")) == nil)
    }

    /// Why Lidarka writes USDZ itself: Model I/O can't on iOS (and `Entity.write(to:)` makes
    /// `.reality` files only). Should this start passing, Model I/O may take over.
    @Test func modelIOCannotExportUSDZOnIOS() {
        #expect(!MDLAsset.canExportFileExtension("usdz"))
    }

    // MARK: Import (S28)

    @Test func anSTLBecomesAReadyImportedScan() async throws {
        let folder = Self.folder("import-stl")
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = ScanLibrary(root: folder.appending(path: "library", directoryHint: .isDirectory))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stl = folder.appending(path: "Ваза.stl")
        let files = try MeshExporter.export(Self.vase, format: .stl, options: ExportOptions(), title: "Ваза")
        try #require(files.first).data.write(to: stl)

        let id = try await ModelImporter.importModel(at: stl, displayName: "Ваза", library: library, device: CaptureHarness.device)

        let item = try #require(try library.load().items.first { $0.id == id })
        #expect(item.manifest.status == .ready)
        #expect(item.manifest.name == "Ваза")
        #expect(item.manifest.origin?.kind == .imported)
        #expect(item.manifest.origin?.format == "stl")
        #expect(item.manifest.origin?.fileName == "Ваза.stl")
        let model = try #require(item.availableModel)
        #expect(model.path == "models/imported.usdz")
        #expect(model.pipelineVersion == "import-stl")
        #expect(model.triangles == Self.vase.triangleCount)
        #expect(FileManager.default.fileExists(atPath: item.bundle.root.appending(path: model.path).path))
        #expect(ViewerL10n.subtitle(for: item)?.hasSuffix("STL") == true)
    }

    @Test func theDemoVaseIsAScanOfItsOwn() async throws {
        let folder = Self.folder("import-demo")
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = ScanLibrary(root: folder)
        let id = try await ModelImporter.addDemo(name: "Керамічна ваза", library: library, device: CaptureHarness.device)
        let item = try #require(try library.load().items.first { $0.id == id })
        #expect(item.manifest.origin?.kind == .demo)
        #expect(item.availableModel?.path == "models/demo.usdz")
        #expect(item.availableModel?.pipelineVersion == "demo-1")
    }

    @Test func importFailuresMapToTheirCards() {
        #expect(ImportModel.failure(for: ModelLoadError.unsupportedFormat("fbx")) == .unsupported)
        #expect(ImportModel.failure(for: ModelLoadError.noModelInArchive) == .noModelInArchive)
        #expect(ImportModel.failure(for: ModelLoadError.unsupportedFeature("KHR_draco_mesh_compression"))
            == .unsupportedFeature("KHR_draco_mesh_compression"))
        #expect(ImportModel.failure(for: ModelLoadError.empty) == .unreadable)
        #expect(ImportModel.failure(for: ModelReadError.empty) == .unreadable)
        #expect(ImportModel.failure(for: CocoaError(.fileWriteOutOfSpace)) == .failed)
    }

    // MARK: Editing (S17)

    @Test func anEditIsANewVersionMeasuredAgain() {
        let source = ModelEntry(
            path: "models/on-device.usdz", quality: .onDevice, pipelineVersion: "on-device-1", createdAt: .now,
            accuracyMillimetres: 2)
        let scaled = Self.vase.scaled(by: 1.5, about: .zero)
        let entry = EditModel.entry(for: scaled, editing: source, scale: 1.5, now: .now)
        #expect(entry.pipelineVersion == "on-device-1+edit")
        #expect(entry.quality == .onDevice)
        #expect(entry.accuracyMillimetres == 3)
        #expect(entry.triangles == scaled.triangleCount)
        let height = Double(scaled.bounds?.size.y ?? 0) * 1_000
        #expect(abs((entry.dimensionsMillimetres?.y ?? 0) - height) < 0.01)

        let again = EditModel.entry(for: scaled, editing: entry, scale: 1, now: .now)
        #expect(again.pipelineVersion == "on-device-1+edit")
    }

    // MARK: Orbit camera (S16)

    @Test func aRayThroughAProjectedPointHitsIt() throws {
        let projection = OrbitProjection(
            pose: OrbitPose(target: SIMD3(0, 0.1, 0), yaw: 0.6, pitch: 0.3, distance: 0.8),
            size: CGSize(width: 390, height: 700), verticalFieldOfView: .pi / 3)
        let target = try #require(projection.project(SIMD3(0, 0.1, 0)))
        #expect(abs(target.x - 195) < 0.01 && abs(target.y - 350) < 0.01)

        let point = SIMD3<Float>(0.05, 0.12, -0.02)
        let screen = try #require(projection.project(point))
        let ray = try #require(projection.ray(through: screen))
        let along = simd_dot(point - ray.origin, ray.direction)
        #expect(simd_length(ray.origin + ray.direction * along - point) < 1e-4)
    }

    @MainActor @Test func framingFitsTheWholeModel() throws {
        let camera = OrbitCamera()
        let size = CGSize(width: 390, height: 700)
        camera.viewSize = size
        let lower = SIMD3<Float>(-0.1, 0, -0.1), upper = SIMD3<Float>(0.1, 0.3, 0.1)
        camera.frame(min: lower, max: upper, aspect: Float(size.width / size.height))
        for corner in 0..<8 {
            let point = SIMD3(corner & 1 == 0 ? lower.x : upper.x, corner & 2 == 0 ? lower.y : upper.y, corner & 4 == 0 ? lower.z : upper.z)
            let screen = try #require(camera.projection.project(point))
            #expect((0...size.width).contains(screen.x) && (0...size.height).contains(screen.y), "corner \(corner): \(screen)")
        }
    }

    // MARK: Licences (S25)

    @Test func bundledLicenceTextsMatchTheNotices() throws {
        let notices = try String(
            contentsOf: CaptureStringsTests.Sources.repository.appending(path: "THIRD_PARTY_NOTICES.md"), encoding: .utf8)
        for component in ThirdPartyComponent.all {
            let text = component.text.trimmingCharacters(in: .whitespacesAndNewlines)
            #expect(!text.isEmpty, "\(component.resource).txt is not in the app bundle")
            #expect(notices.contains(text), "\(component.name)'s licence differs from THIRD_PARTY_NOTICES.md")
        }
    }
}
