import Foundation
import MeshCore
import UniformTypeIdentifiers

/// The model files Lidarka opens (S28): USDZ, OBJ (alone or zipped with its MTL and textures),
/// GLB, PLY, STL.
enum ModelFileFormat: String, CaseIterable, Sendable {
    case usdz, obj, glb, ply, stl, zip

    init?(fileExtension: String) {
        switch fileExtension.lowercased() {
        case "usdz": self = .usdz
        case "obj": self = .obj
        case "glb": self = .glb
        case "ply": self = .ply
        case "stl": self = .stl
        case "zip": self = .zip
        default: return nil
        }
    }

    /// By extension, else by the first bytes («Open in» can hand over a file without one).
    static func detect(_ url: URL) -> ModelFileFormat? {
        if let format = ModelFileFormat(fileExtension: url.pathExtension) { return format }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: 84)) ?? Data()
        if head.starts(with: Array("glTF".utf8)) { return .glb }
        if head.starts(with: Array("ply".utf8)) { return .ply }
        if head.starts(with: [0x50, 0x4B, 0x03, 0x04]) { return .zip }
        if head.starts(with: Array("solid".utf8)) { return .stl }
        return nil
    }

    var displayName: String {
        switch self {
        case .zip: "ZIP"
        default: rawValue.uppercased()
        }
    }

    /// The types the document picker offers. `public.3d-content` lets other 3D files (FBX, DAE…)
    /// be picked too, so they get the «format not supported» card instead of being greyed out.
    static var pickerTypes: [UTType] {
        var types: [UTType] = [.usdz, .zip, .threeDContent]
        for identifier in ["public.geometry-definition-format", "org.khronos.glb", "public.polygon-file-format",
                           "public.standard-tesselated-geometry-format"] {
            if let type = UTType(identifier) { types.append(type) }
        }
        if let glb = UTType(filenameExtension: "glb") { types.append(glb) }
        return types
    }
}

/// What a model file held, read for the viewer, the editor, export or import.
struct LoadedModel: Sendable {
    var geometry: ImportedGeometry
    /// The format it was read as (a ZIP's inner model: `.obj`, …).
    var format: ModelFileFormat
    /// Image files that came with it (OBJ in a ZIP: «OBJ + 3 текстури»).
    var textureFileCount: Int
    /// A USDZ file to keep as it is (import copies it rather than rewriting it).
    var originalUSDZ: URL?
}

enum ModelLoadError: Error, Equatable {
    /// Not one of the formats above.
    case unsupportedFormat(String)
    /// A ZIP without a model inside.
    case noModelInArchive
    /// The file could not be read as its format; `reason` is for logs.
    case unreadable(String)
    /// Read fine, but no triangles or points.
    case empty
    /// A valid file using something Lidarka does not read yet (`draco`, `meshopt`, `zip64`…).
    case unsupportedFeature(String)
}

enum ModelFileLoader {
    /// Reads any supported file. ZIPs are unpacked into `workDirectory` (OBJ needs its MTL and
    /// textures beside it). Synchronous and slow: call off the main actor.
    static func load(_ url: URL, workDirectory: URL) throws -> LoadedModel {
        guard let format = ModelFileFormat.detect(url) else {
            throw ModelLoadError.unsupportedFormat(url.pathExtension.lowercased())
        }
        do {
            switch format {
            case .usdz:
                return LoadedModel(geometry: .mesh(try ModelIOLoader.load(url)), format: .usdz, textureFileCount: 0, originalUSDZ: url)
            case .obj:
                return LoadedModel(geometry: .mesh(try ModelIOLoader.load(url)), format: .obj, textureFileCount: 0, originalUSDZ: nil)
            case .glb:
                return LoadedModel(geometry: .mesh(try GLBReader.read(Data(contentsOf: url))), format: .glb, textureFileCount: 0, originalUSDZ: nil)
            case .stl:
                return LoadedModel(geometry: .mesh(try STLReader.read(Data(contentsOf: url))), format: .stl, textureFileCount: 0, originalUSDZ: nil)
            case .ply:
                return LoadedModel(geometry: try PLYReader.read(Data(contentsOf: url, options: .mappedIfSafe)), format: .ply, textureFileCount: 0, originalUSDZ: nil)
            case .zip:
                return try loadArchive(url, workDirectory: workDirectory)
            }
        } catch let error as ModelLoadError {
            throw error
        } catch ModelReadError.empty {
            throw ModelLoadError.empty
        } catch ModelReadError.unsupported(let feature) {
            throw ModelLoadError.unsupportedFeature(feature)
        } catch ModelIOLoader.Failure.noMeshes {
            throw ModelLoadError.empty
        } catch {
            throw ModelLoadError.unreadable(String(describing: error))
        }
    }

    /// The mesh of a model file in a scan bundle (export and the editor need geometry).
    static func mesh(at url: URL, workDirectory: URL) throws -> ImportedGeometry {
        try load(url, workDirectory: workDirectory).geometry
    }

    private static let modelPreference: [ModelFileFormat] = [.obj, .usdz, .glb, .ply, .stl]
    private static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "tga", "bmp", "tif", "tiff", "exr", "hdr", "webp"]

    private static func loadArchive(_ url: URL, workDirectory: URL) throws -> LoadedModel {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let entries = try ZipReader.entries(in: data).filter { entry in
            !entry.isDirectory && !entry.path.hasPrefix("__MACOSX/")
                && !(entry.path.split(separator: "/").last?.hasPrefix("._") ?? true)
        }
        let candidates = entries.compactMap { entry -> (ZipReader.Entry, ModelFileFormat)? in
            guard let format = ModelFileFormat(fileExtension: (entry.path as NSString).pathExtension), format != .zip else {
                return nil
            }
            return (entry, format)
        }
        guard let (modelEntry, format) = modelPreference.lazy.compactMap({ format in
            candidates.filter { $0.1 == format }.min { $0.0.path.count < $1.0.path.count }
        }).first else {
            throw ModelLoadError.noModelInArchive
        }

        let folder = workDirectory.appending(path: "archive-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // OBJ needs everything beside it; other formats are self-contained.
        let wanted = format == .obj ? entries : [modelEntry]
        var modelURL: URL?
        for entry in wanted {
            guard let path = ZipReader.safeRelativePath(entry.path) else { continue }
            let target = folder.appending(path: path)
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try ZipReader.contents(of: entry, in: data).write(to: target)
            if entry == modelEntry { modelURL = target }
        }
        guard let modelURL else { throw ModelLoadError.noModelInArchive }
        var loaded = try load(modelURL, workDirectory: workDirectory)
        loaded.textureFileCount = entries.filter { imageExtensions.contains(($0.path as NSString).pathExtension.lowercased()) }.count
        return loaded
    }
}
