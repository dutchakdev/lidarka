import Foundation
import MeshCore
import ScanCore

/// What the export sheet (S20) asks for.
struct ExportRequest: Equatable, Sendable {
    var formats: [ExportFormat]
    var options: ExportOptions
    /// The scan's name: GLB, 3MF and USDZ metadata.
    var title: String
    /// The file name the user sees and may edit; sanitised (`ExportFileName`) before use.
    var fileBaseName: String
    /// Export the mesh's vertices as a point cloud (preset «Хмара точок» on a mesh).
    var asPointCloud = false
}

enum ExportPipelineError: Error, Equatable {
    /// The scan has no frames left to zip.
    case noRawData
}

/// The Apple layer around `MeshExporter`: texture resizing (S20 «Текстура»), point clouds sampled
/// from a mesh, writing the files into a folder, zipping a multi-file OBJ for sharing, and the raw
/// frames as a ZIP streamed from disk. Synchronous and slow: call off the main actor.
enum ExportPipeline {
    /// Writes every requested format into `folder` and returns the files to hand over, in format
    /// order. `zipMultiFile` packs OBJ + MTL + texture into one `<name>-obj.zip` (sharing wants
    /// one item per format; Files takes the separate files).
    static func export(
        _ geometry: ImportedGeometry, request: ExportRequest, to folder: URL, zipMultiFile: Bool
    ) throws -> [URL] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let base = ExportFileName.make(from: request.fileBaseName)
        var urls: [URL] = []

        switch geometry {
        case .pointCloud(let cloud):
            for format in request.formats where !format.requiresMesh {
                let files = try MeshExporter.export(
                    cloud, format: format, options: request.options, title: request.title, fileBaseName: base)
                urls += try write(files, format: format, base: base, to: folder, zip: zipMultiFile)
            }
        case .mesh(let original):
            // One resize for every format that carries the texture.
            let textured = request.formats.contains(where: \.carriesTexture) && request.options.textureSize != .original
                ? try ImageCoding.resizingTexture(of: original, to: request.options.textureSize)
                : original
            if request.asPointCloud {
                let cloud = pointCloud(from: original)
                var options = request.options
                options.targetTriangleCount = nil
                let target = request.options.targetTriangleCount.map { pointTarget(for: $0, of: original) }
                for format in request.formats where !format.requiresMesh {
                    let files = try MeshExporter.export(
                        cloud, format: format, options: options, title: request.title, fileBaseName: base,
                        targetPointCount: target)
                    urls += try write(files, format: format, base: base, to: folder, zip: zipMultiFile)
                }
            } else {
                for format in request.formats {
                    let mesh = format.carriesTexture ? textured : original
                    let files = try MeshExporter.export(
                        mesh, format: format, options: request.options, title: request.title, fileBaseName: base)
                    urls += try write(files, format: format, base: base, to: folder, zip: zipMultiFile)
                }
            }
        }
        return urls
    }

    /// «Сирі дані»: the capture's frames as `<name>-frames.zip` (stored, streamed from the files,
    /// so hundreds of megabytes never sit in memory). Camera poses are not recorded yet.
    static func exportRawData(
        of bundle: ScanBundle, fileBaseName: String, to folder: URL, progress: (@Sendable (Double) -> Void)? = nil
    ) throws -> URL {
        let fileManager = FileManager.default
        let images = bundle.imagesURL
        let names = ((try? fileManager.contentsOfDirectory(atPath: images.path)) ?? [])
            .filter { !$0.hasPrefix(".") }
            .sorted()
        guard !names.isEmpty else { throw ExportPipelineError.noRawData }
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let base = ExportFileName.make(from: fileBaseName)
        let entries = names.map { ZipFileWriter.Entry(name: "\(base)-frames/\($0)", source: images.appending(path: $0)) }
        let destination = folder.appending(path: "\(base)-frames.zip")
        try ZipFileWriter.write(entries, to: destination, progress: progress)
        return destination
    }

    /// The frames' total size, for the sheet's estimate.
    static func rawDataBytes(of bundle: ScanBundle) -> Int64 {
        ScanLibrary.bytes(under: bundle.imagesURL)
    }

    /// The mesh's vertices with colours from its texture (decoded at up to 4K).
    static func pointCloud(from mesh: TriangleMesh) -> PointCloud {
        var image: RGBAImage?
        if let texture = mesh.material?.baseColorTexture,
           let decoded = ImageCoding.cgImage(from: texture.data, maxPixelSide: 4_096) {
            image = ImageCoding.rgba(decoded)
        }
        return PointCloud(vertices: mesh, texture: image)
    }

    /// The detail slider set for triangles, applied to points in the same proportion.
    static func pointTarget(for triangles: Int, of mesh: TriangleMesh) -> Int {
        guard mesh.triangleCount > 0 else { return mesh.vertexCount }
        let share = min(1, Double(triangles) / Double(mesh.triangleCount))
        return max(1, Int((Double(mesh.vertexCount) * share).rounded()))
    }

    private static func write(_ files: [ExportFile], format: ExportFormat, base: String, to folder: URL, zip: Bool) throws -> [URL] {
        if zip, files.count > 1 {
            let url = folder.appending(path: "\(base)-\(format.fileExtension).zip")
            try ZipArchive.stored(files).write(to: url, options: .atomic)
            return [url]
        }
        return try files.map { file in
            let url = folder.appending(path: file.name)
            try file.data.write(to: url, options: .atomic)
            return url
        }
    }
}
