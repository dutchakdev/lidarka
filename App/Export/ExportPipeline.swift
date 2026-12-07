import Foundation
import FusionCore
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
    /// Close the model before writing its print formats (STL, 3MF): preset «3D-друк»
    /// (`PrintRepair`, docs/dev/export-formats.md «Друк»). The saved model never changes.
    var closesForPrinting = false
}

enum ExportPipelineError: Error, Equatable {
    /// The scan has no frames left to zip.
    case noRawData
}

/// The Apple layer around `MeshExporter`: texture resizing (S20 «Текстура»), point clouds sampled
/// from a mesh, the closed copy for «3D-друк», writing the files into a folder, zipping a multi-file
/// OBJ for sharing, and the raw frames as a ZIP streamed from disk. Synchronous and slow: call off
/// the main actor.
enum ExportPipeline {
    /// Writes every requested format into `folder` and returns the files to hand over, in format
    /// order. `zipMultiFile` packs OBJ + MTL + texture into one `<name>-obj.zip` (sharing wants
    /// one item per format; Files takes the separate files). With `request.closesForPrinting`, STL
    /// and 3MF get `printModel` (the closed copy at the request's detail, `printable(_:closed:…)`),
    /// made here when the caller has none.
    static func export(
        _ geometry: ImportedGeometry, request: ExportRequest, to folder: URL, zipMultiFile: Bool,
        printModel: PrintRepair.Result? = nil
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
                var closedCopy = printModel
                for format in request.formats {
                    var mesh = format.carriesTexture ? textured : original
                    var options = request.options
                    if request.closesForPrinting, format.isForPrinting {
                        let closed = closedCopy ?? Self.printable(original, targetTriangles: options.targetTriangleCount)
                        closedCopy = closed
                        // Already at the slider's detail: simplifying it again could open it.
                        mesh = closed.mesh
                        options.targetTriangleCount = nil
                    }
                    let files = try MeshExporter.export(
                        mesh, format: format, options: options, title: request.title, fileBaseName: base)
                    urls += try write(files, format: format, base: base, to: folder, zip: zipMultiFile)
                }
            }
        }
        return urls
    }

    /// The model the print formats write: `closed` (`PrintRepair.close` of the saved model, made
    /// here when nil) at the detail slider's `targetTriangles`, closed again after simplifying.
    static func printable(_ mesh: TriangleMesh, closed: PrintRepair.Result? = nil, targetTriangles: Int?) -> PrintRepair.Result {
        PrintRepair.prepared(closed ?? PrintRepair.close(mesh), targetTriangles: targetTriangles)
    }

    /// «Сирі дані»: the capture's frames as `<name>-frames.zip` (stored, streamed from the files,
    /// so hundreds of megabytes never sit in memory). Object Capture records no camera poses: its
    /// ZIP is the frames alone. A Quick LiDAR scan's ZIP is ready for desktop tools:
    ///
    ///     <name>-frames/images/kf-000001.jpg …   the keyframes
    ///     <name>-frames/transforms.json          Nerfstudio cameras
    ///     <name>-frames/sparse/0/*.txt           COLMAP text model (cameras, images, empty points)
    ///     <name>-frames/lidar/…                  the raw depth (docs/dev/quick-lidar.md)
    static func exportRawData(
        of bundle: ScanBundle, fileBaseName: String, to folder: URL, progress: (@Sendable (Double) -> Void)? = nil
    ) throws -> URL {
        let fileManager = FileManager.default
        let images = bundle.imagesURL
        let names = Self.files(in: images)
        guard !names.isEmpty else { throw ExportPipelineError.noRawData }
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let base = ExportFileName.make(from: fileBaseName)
        let destination = folder.appending(path: "\(base)-frames.zip")

        guard let reader = try? LidarCaptureReader(captureDirectory: bundle.captureURL) else {
            let entries = names.map { ZipFileWriter.Entry(name: "\(base)-frames/\($0)", source: images.appending(path: $0)) }
            try ZipFileWriter.write(entries, to: destination, progress: progress)
            return destination
        }

        // The cameras are written beside the ZIP first (the writer streams files), then removed.
        let cameras = folder.appending(path: ".cameras-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? fileManager.removeItem(at: cameras) }
        let sparse = cameras.appending(path: "sparse/0", directoryHint: .isDirectory)
        try fileManager.createDirectory(at: sparse, withIntermediateDirectories: true)
        let transforms = cameras.appending(path: LidarCaptureFormat.transformsFile)
        try CameraExport.nerfstudioTransforms(reader).write(to: transforms, options: .atomic)
        var entries = names.map { ZipFileWriter.Entry(name: "\(base)-frames/images/\($0)", source: images.appending(path: $0)) }
        entries.append(ZipFileWriter.Entry(name: "\(base)-frames/\(LidarCaptureFormat.transformsFile)", source: transforms))
        for file in CameraExport.colmapText(reader) {
            let url = sparse.appending(path: file.name)
            try Data(file.contents.utf8).write(to: url, options: .atomic)
            entries.append(ZipFileWriter.Entry(name: "\(base)-frames/sparse/0/\(file.name)", source: url))
        }
        let lidar = bundle.captureURL.appending(path: LidarCaptureFormat.folder, directoryHint: .isDirectory)
        for name in Self.files(in: lidar) {
            entries.append(ZipFileWriter.Entry(name: "\(base)-frames/lidar/\(name)", source: lidar.appending(path: name)))
        }
        try ZipFileWriter.write(entries, to: destination, progress: progress)
        return destination
    }

    /// The frames' total size (and a Quick LiDAR scan's raw depth), for the sheet's estimate.
    static func rawDataBytes(of bundle: ScanBundle) -> Int64 {
        let lidar = bundle.captureURL.appending(path: LidarCaptureFormat.folder, directoryHint: .isDirectory)
        return ScanLibrary.bytes(under: bundle.imagesURL) + ScanLibrary.bytes(under: lidar)
    }

    /// Whether the raw ZIP carries camera poses (a Quick LiDAR scan's).
    static func rawDataHasCameraPoses(_ bundle: ScanBundle) -> Bool {
        let session = bundle.captureURL
            .appending(path: LidarCaptureFormat.folder, directoryHint: .isDirectory)
            .appending(path: LidarCaptureFormat.sessionFile)
        return FileManager.default.fileExists(atPath: session.path)
    }

    private static func files(in directory: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [])
            .filter { !$0.hasPrefix(".") }
            .sorted()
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
