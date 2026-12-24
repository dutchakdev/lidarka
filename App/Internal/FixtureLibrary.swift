#if DEBUG || LIDARKA_INTERNAL
import Foundation
import MeshCore
import ScanCore

/// The screenshot mode's library (docs/dev/screenshots.md, «Фікстура»): one scan per state the
/// screens show. Fixed ids and dates (`ScreenshotFixture.now`), names in the app's language, real
/// models (`USDZWriter`) and thumbnails rendered from them (`FixtureRenderer`); frames are sparse
/// files, so sizes read as gigabytes without taking the disk.
enum FixtureLibrary {
    enum Language {
        case uk, en

        /// The app's language at launch (`-AppleLanguages`).
        static var current: Language {
            Bundle.main.preferredLocalizations.first?.hasPrefix("uk") == true ? .uk : .en
        }
    }

    struct Scan {
        var id: UUID
        var uk: String
        var en: String
        var mode: CaptureMode
        var status: ScanStatus
        /// Seconds before `ScreenshotFixture.now`.
        var age: TimeInterval
        var frames: Int = 0
        /// Each frame's (sparse) size in bytes.
        var frameBytes: Int64 = 0
        /// Quick LiDAR's depth stream, a sparse `capture/lidar/frames.bin`.
        var lidarBytes: Int64 = 0
        var passes: Int = 3
        var object: FixtureObject
        /// A model file (written from the object) of this quality.
        var model: ModelQuality?
        var accuracy: Double?
        var failure: String?
        var origin: ScanOrigin?
        /// Whether the model's size is real (a model from photos: unknown).
        var scale: ModelScale?

        func name(_ language: Language) -> String { language == .uk ? uk : en }
    }

    static let vaseID = UUID(uuidString: "5C4E0001-0000-4000-8000-00000000F1A5")!

    static let roomID = id(4)

    /// A model from photos, its size not set yet.
    static let fromPhotos = Scan(
        id: id(10), uk: "Стіл із кав'ярні", en: "Café table", mode: .photos, status: .ready, age: 40 * 60, frames: 64,
        frameBytes: 3_100_000, passes: 1, object: .gardenTable, model: .onDevice, scale: .unknown)

    /// The points of the `scale` route in the editor's first view: the vase's neck and foot, on its
    /// axis, where it is at any shape of the screen.
    static let vaseMarks = [CGPoint(x: 0.5, y: 0.41), CGPoint(x: 0.5, y: 0.6)]

    /// A table photographed from a dozen sides: the `photos` route's picks.
    static func photoSamples(in folder: URL) throws -> [URL] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let names = (0..<12).map { "photo-\($0).jpg" }
        let made = try FixtureAssets().cached(names) {
            try names.indices.map { index in
                // 29° apart: at 30° a table looks the same from two opposite sides, and the same
                // picture twice is skipped.
                let view = FixtureRenderer.View(yaw: Float(index) * 29, pitch: index % 2 == 0 ? 12 : 38, height: 0.7, width: 0.7)
                let object: FixtureObject = .gardenTable
                guard let picture = ImageCoding.cgImage(FixtureRenderer.render(object.parts(), view: view, style: .shaded)),
                      let data = ImageCoding.encode(picture, as: .jpeg) else { throw CocoaError(.fileWriteUnknown) }
                return data
            }
        }
        return try zip(names, made).map { name, data in
            let url = folder.appending(path: name)
            try data.write(to: url)
            return url
        }
    }

    private static func id(_ n: Int) -> UUID {
        UUID(uuidString: String(format: "5C4E%04X-0000-4000-8000-00000000F1A5", n))!
    }

    private static let hour: TimeInterval = 3_600
    private static let day: TimeInterval = 86_400

    /// The library of a device that scans: newest first, as the grid shows it. Only what 1.0 makes
    /// (`ReleaseScope`): no room-mode scan (the living room is Quick LiDAR's), and a «±N мм» only
    /// where the app measures one: Quick LiDAR's match with its depth, shown as «Відповідність LiDAR».
    static let full: [Scan] = [
        Scan(
            id: id(2), uk: "Шаховий пішак", en: "Chess pawn", mode: .object, status: .processing,
            age: 2 * hour - 2 * 60, frames: 186, frameBytes: 11_300_000, object: .pawn),
        Scan(
            id: vaseID, uk: "Керамічна ваза", en: "Ceramic vase", mode: .object, status: .ready,
            age: day - 25 * 60, frames: 186, frameBytes: 6_050_000, object: .vase, model: .onDevice),
        Scan(
            id: id(3), uk: "Настільна лампа", en: "Table lamp", mode: .object, status: .ready,
            age: 7 * day + 3 * hour, frames: 120, frameBytes: 4_400_000, object: .lamp, model: .onDevice),
        Scan(
            id: id(4), uk: "Вітальня", en: "Living room", mode: .quickLidar, status: .ready,
            age: 15 * day + 5 * hour, lidarBytes: 640_000_000, passes: 1, object: .room, model: .onDevice),
        Scan(
            id: id(5), uk: "Керамічна миска", en: "Ceramic bowl", mode: .object, status: .captured,
            age: 17 * day + 2 * hour, frames: 96, frameBytes: 14_600_000, object: .bowl),
        Scan(
            id: id(6), uk: "Чашка", en: "Mug", mode: .object, status: .failed,
            age: 23 * day + 4 * hour, frames: 24, frameBytes: 26_600_000, passes: 1, object: .mug,
            failure: ProcessingFailureCode.notEnoughImages.rawValue),
        Scan(
            id: id(7), uk: "Стіл у саду", en: "Garden table", mode: .quickLidar, status: .ready,
            age: 33 * day + 6 * hour, lidarBytes: 182_000_000, passes: 1, object: .gardenTable, model: .onDevice,
            accuracy: 8),
        Scan(
            id: id(8), uk: "candlestick_brass", en: "candlestick_brass", mode: .object, status: .ready,
            age: 41 * day + 1 * hour, object: .candlestick, model: .onDevice,
            origin: .imported(fileName: "candlestick_brass.glb", format: "glb", fileBytes: 7_240_000)),
    ]

    /// S27, a device without LiDAR: the demo and an imported model.
    static let limited: [Scan] = [
        Scan(
            id: vaseID, uk: "Керамічна ваза", en: "Ceramic vase", mode: .object, status: .ready,
            age: 2 * hour, object: .vase, model: .onDevice, origin: .demo),
        Scan(
            id: id(8), uk: "candlestick_brass", en: "candlestick_brass", mode: .object, status: .ready,
            age: 3 * day + 1 * hour, object: .candlestick, model: .onDevice,
            origin: .imported(fileName: "candlestick_brass.glb", format: "glb", fileBytes: 7_240_000)),
    ]

    /// Writes `scans` into the (empty) library folder `root`.
    static func seed(in root: URL, scans: [Scan], device: CaptureDevice, language: Language) throws {
        let assets = FixtureAssets()
        for scan in scans {
            try write(scan, in: root, device: device, language: language, assets: assets)
        }
    }

    private static func write(_ scan: Scan, in root: URL, device: CaptureDevice, language: Language, assets: FixtureAssets) throws {
        let created = ScreenshotFixture.now.addingTimeInterval(-scan.age)
        let name = scan.name(language)
        var manifest = ScanManifest(
            id: scan.id, name: name, createdAt: created, mode: scan.mode, device: device, status: scan.status,
            capture: scan.origin == nil ? CaptureStats(frames: scan.frames, passes: scan.passes, durationSeconds: 312) : nil,
            failure: scan.failure.map { ScanFailure(code: $0, at: created.addingTimeInterval(20 * 60)) },
            origin: scan.origin)
        let bundle = try ScanBundle.create(in: root, manifest: manifest)
        let fileManager = FileManager.default

        for index in 0..<scan.frames {
            try sparseFile(at: bundle.imagesURL.appending(path: String(format: "%04d.heic", index)), bytes: scan.frameBytes)
        }
        if scan.lidarBytes > 0 {
            let lidar = bundle.captureURL.appending(path: "lidar", directoryHint: .isDirectory)
            try fileManager.createDirectory(at: lidar, withIntermediateDirectories: true)
            try sparseFile(at: lidar.appending(path: "frames.bin"), bytes: scan.lidarBytes)
        }
        try assets.thumbnail(scan.object).write(to: bundle.thumbnailURL)

        if let quality = scan.model {
            let model = try assets.model(scan.object)
            let path = scan.origin?.kind == .imported ? "models/imported.usdz"
                : scan.origin?.kind == .demo ? "models/demo.usdz"
                : bundle.newModelPath(quality: quality, fileExtension: "usdz", existing: [])
            let entry = ModelEntry(
                path: path, quality: quality, pipelineVersion: pipeline(of: scan, device: device),
                createdAt: created.addingTimeInterval(18 * 60), triangles: model.triangles,
                dimensionsMillimetres: model.dimensions, accuracyMillimetres: scan.accuracy,
                textureSize: model.textureSize, scale: scan.scale)
            try model.data.write(to: bundle.url(of: entry))
            manifest.models = [entry]
            try bundle.write(manifest)
        }
    }

    /// As the app writes it: Object Capture on this system, Quick LiDAR's fusion, an import, the demo.
    private static func pipeline(of scan: Scan, device: CaptureDevice) -> String {
        switch scan.origin?.kind {
        case .imported?: return "import-\(scan.origin?.format ?? "usdz")"
        case .demo?: return "demo-1"
        default:
            if scan.mode == .quickLidar { return "lidar-tsdf-1" }
            let major = Int(device.systemVersion.split(separator: ".").first ?? "") ?? 27
            if scan.mode == .photos { return ModelEntry.photosPipelineVersion(systemMajorVersion: major) }
            return ModelEntry.onDevicePipelineVersion(systemMajorVersion: major)
        }
    }

    /// A file of `bytes` that takes (almost) no disk: its size is set, nothing is written.
    static func sparseFile(at url: URL, bytes: Int64) throws {
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        guard bytes > 0 else { return }
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.truncate(atOffset: UInt64(bytes))
    }
}

/// The fixture's generated files (a thumbnail and a model per object). A screenshot run passes a
/// token of its own in the launch environment (`cacheVariable`, set by the UI tests): its many
/// launches then make each file once, in `tmp/ScreenshotFixtureCache/<token>/`, and the next run
/// (perhaps with a new renderer) starts afresh. Without the token every launch makes them again.
/// No file dates are read: the token is the whole key.
final class FixtureAssets {
    /// The launch environment variable with the run's token.
    static let cacheVariable = "LK_SCREENSHOT_CACHE"

    struct Model {
        var data: Data
        var triangles: Int
        var dimensions: Dimensions
        var textureSize: Int?
    }

    /// What the manifest says about a model, cached beside it (building the vase takes a while).
    private struct Facts: Codable {
        var triangles: Int
        var dimensions: [Double]
        var textureSize: Int?
    }

    private let cache: URL?

    init(environment: [String: String] = ProcessInfo.processInfo.environment) {
        let token = environment[Self.cacheVariable] ?? ""
        guard !token.isEmpty, token.count <= 64, token.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else {
            cache = nil
            return
        }
        let root = FileManager.default.temporaryDirectory.appending(path: "ScreenshotFixtureCache", directoryHint: .isDirectory)
        // Earlier runs' files go.
        for old in (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        where old.lastPathComponent != token {
            try? FileManager.default.removeItem(at: old)
        }
        cache = root.appending(path: token, directoryHint: .isDirectory)
    }

    func thumbnail(_ object: FixtureObject) throws -> Data {
        try cached("\(object.rawValue).jpg") {
            let image = FixtureRenderer.render(object)
            guard let picture = ImageCoding.cgImage(image),
                  let data = ImageCoding.encode(picture, as: .jpeg, quality: 0.86) else {
                throw CocoaError(.fileWriteUnknown)
            }
            return data
        }
    }

    func model(_ object: FixtureObject) throws -> Model {
        let dataURL = cache?.appending(path: "\(object.rawValue).usdz")
        let factsURL = cache?.appending(path: "\(object.rawValue).json")
        if let dataURL, let factsURL, let data = try? Data(contentsOf: dataURL), let json = try? Data(contentsOf: factsURL),
           let facts = try? JSONDecoder().decode(Facts.self, from: json), facts.dimensions.count == 3 {
            return Model(data: data, triangles: facts.triangles, dimensions: Self.dimensions(facts.dimensions), textureSize: facts.textureSize)
        }
        let mesh = try object.modelMesh()
        let data = try USDZWriter.archive(mesh, name: object.rawValue, baseName: object.rawValue)
        let size = mesh.bounds?.size ?? .zero
        let facts = Facts(
            triangles: mesh.triangleCount, dimensions: [size.x, size.y, size.z].map { Double($0) * 1_000 },
            textureSize: mesh.material?.baseColorTexture?.maxPixelSide)
        if let cache, let dataURL, let factsURL {
            try? FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
            try? data.write(to: dataURL, options: .atomic)
            try? JSONEncoder().encode(facts).write(to: factsURL, options: .atomic)
        }
        return Model(data: data, triangles: facts.triangles, dimensions: Self.dimensions(facts.dimensions), textureSize: facts.textureSize)
    }

    private static func dimensions(_ values: [Double]) -> Dimensions {
        Dimensions(x: values[0], y: values[1], z: values[2])
    }

    private func cached(_ name: String, make: () throws -> Data) throws -> Data {
        try cached([name]) { [try make()] }[0]
    }

    /// Files made together (`FixtureAICleanup`'s): from the cache when every one is there, else
    /// `make` makes them all, one `Data` per name in order.
    func cached(_ names: [String], make: () throws -> [Data]) throws -> [Data] {
        guard let cache else { return try make() }
        let urls = names.map { cache.appending(path: $0) }
        let found = urls.compactMap { try? Data(contentsOf: $0) }
        if found.count == names.count { return found }
        let made = try make()
        precondition(made.count == names.count, "one file per name")
        try? FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        for (data, url) in zip(made, urls) {
            try? data.write(to: url, options: .atomic)
        }
        return made
    }
}
#endif
