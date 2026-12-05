import Foundation

/// A scan on disk: one folder, `<library>/<UUID>.scan/`, that holds everything about the scan.
/// Files are the source of truth; the library lists bundles by reading their manifests.
///
///     <UUID>.scan/
///       scan.json              ScanManifest
///       thumbnail.jpg          the library card's picture (optional)
///       capture/images/        the frames (Object Capture writes HEIC here)
///       capture/checkpoint/    Object Capture's checkpoint, reused by reconstruction
///       models/                processed models, referenced from the manifest by relative path
///
/// The folder name never changes after creation; renaming a scan edits `name` in the manifest.
public struct ScanBundle: Hashable, Sendable {
    public static let pathExtension = "scan"

    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    public var manifestURL: URL { root.appendingPathComponent(ScanManifest.fileName) }
    public var thumbnailURL: URL { root.appendingPathComponent("thumbnail.jpg") }
    public var captureURL: URL { root.appendingPathComponent("capture", isDirectory: true) }
    public var imagesURL: URL { captureURL.appendingPathComponent("images", isDirectory: true) }
    public var checkpointURL: URL { captureURL.appendingPathComponent("checkpoint", isDirectory: true) }
    public var modelsURL: URL { root.appendingPathComponent("models", isDirectory: true) }

    /// The bundle folder name for a scan id: `<UUID>.scan`.
    public static func folderName(for id: UUID) -> String {
        "\(id.uuidString).\(pathExtension)"
    }

    /// The model file's URL. The manifest's paths are validated as relative on decode, so the
    /// result stays inside the bundle.
    public func url(of model: ModelEntry) -> URL {
        root.appendingPathComponent(model.path)
    }

    /// The relative path for a new model file in `models/`, e.g. `models/on-device-2.usdz`.
    public func newModelPath(quality: ModelQuality, fileExtension: String, existing: [ModelEntry]) -> String {
        let taken = Set(existing.map(\.path))
        var index = 1
        while true {
            let name = index == 1 ? quality.rawValue : "\(quality.rawValue)-\(index)"
            let path = "models/\(name).\(fileExtension)"
            if !taken.contains(path) { return path }
            index += 1
        }
    }

    /// Creates `<library>/<id>.scan/` with its folders and writes the manifest. Refuses to
    /// overwrite an existing bundle.
    @discardableResult
    public static func create(
        in library: URL,
        manifest: ScanManifest,
        fileManager: FileManager = .default
    ) throws -> ScanBundle {
        let bundle = ScanBundle(root: library.appendingPathComponent(folderName(for: manifest.id), isDirectory: true))
        guard !fileManager.fileExists(atPath: bundle.root.path) else {
            throw ScanBundleError.alreadyExists(bundle.root.lastPathComponent)
        }
        for folder in [bundle.imagesURL, bundle.checkpointURL, bundle.modelsURL] {
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try bundle.write(manifest)
        return bundle
    }

    public func readManifest() throws -> ScanManifest {
        let manifest = try ScanManifest.decode(from: Data(contentsOf: manifestURL))
        guard root.lastPathComponent == Self.folderName(for: manifest.id) else {
            throw ScanBundleError.idMismatch(folder: root.lastPathComponent, manifest: manifest.id)
        }
        return manifest
    }

    /// Writes the manifest atomically (a crash never leaves a half-written `scan.json`).
    public func write(_ manifest: ScanManifest) throws {
        try manifest.encoded().write(to: manifestURL, options: .atomic)
    }

    /// Bytes on disk by part: models, raw capture data, everything else (manifest, thumbnail).
    public func usage(fileManager: FileManager = .default) -> ScanUsage {
        ScanUsage(
            models: Self.bytes(under: modelsURL, fileManager: fileManager),
            raw: Self.bytes(under: captureURL, fileManager: fileManager),
            other: Self.bytes(under: root, fileManager: fileManager, skipping: [modelsURL, captureURL])
        )
    }

    static func bytes(under url: URL, fileManager: FileManager, skipping: [URL] = []) -> Int64 {
        let skipped = Set(skipping.map { $0.standardizedFileURL.path })
        guard let walker = fileManager.enumerator(
            at: url,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: []
        ) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in walker {
            if skipped.contains(file.standardizedFileURL.path) {
                walker.skipDescendants()
                continue
            }
            let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            if values?.isRegularFile == true {
                total += Int64(values?.fileSize ?? 0)
            }
        }
        return total
    }
}

/// A scan's footprint on disk, in bytes.
public struct ScanUsage: Equatable, Sendable {
    public var models: Int64
    public var raw: Int64
    public var other: Int64

    public init(models: Int64, raw: Int64, other: Int64) {
        self.models = models
        self.raw = raw
        self.other = other
    }

    public var total: Int64 { models + raw + other }
}

public enum ScanBundleError: Error, Equatable {
    case alreadyExists(String)
    case idMismatch(folder: String, manifest: UUID)
}
