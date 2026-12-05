import CoreGraphics
import Foundation
import LidarkaUI
import MeshCore
import QuickLookThumbnailing
import ScanCore

/// S28 · a model file from Files becomes a scan: read it, keep a USDZ as it is or write one
/// (`USDZWriter`) from OBJ / GLB / STL, keep a point-cloud PLY as `models/imported.ply`, render a
/// thumbnail, and add the bundle in one step (`ScanLibrary.addScan`: built in a hidden staging
/// folder, then renamed into place). The scan is `ready`, with `origin` = imported.
enum ModelImporter {
    enum Stage: Equatable, Sendable {
        case reading
        case converting
        case thumbnail
        case saving

        /// The progress bar's position when the stage starts.
        var progress: Double {
            switch self {
            case .reading: 0.1
            case .converting: 0.55
            case .thumbnail: 0.8
            case .saving: 0.92
            }
        }
    }

    /// What the progress card shows once the file is read: «OBJ + 3 текстури».
    struct Summary: Equatable, Sendable {
        var format: ModelFileFormat
        var textureFiles: Int
    }

    /// Imports the file at `url` (already a local copy the app may read) and returns the new scan.
    static func importModel(
        at url: URL, displayName: String, library: ScanLibrary, device: CaptureDevice,
        onStage: @escaping @Sendable (Stage) -> Void = { _ in },
        onSummary: @escaping @Sendable (Summary) -> Void = { _ in }
    ) async throws -> UUID {
        let work = FileManager.default.temporaryDirectory.appending(path: "import-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }

        onStage(.reading)
        let loaded = try await Task.detached(priority: .userInitiated) {
            try ModelFileLoader.load(url, workDirectory: work)
        }.value
        onSummary(Summary(format: loaded.format, textureFiles: loaded.textureFileCount))

        onStage(.converting)
        let name = String(displayName.prefix(ScanLibrary.maxNameLength))
        let model = try await Task.detached(priority: .userInitiated) {
            try modelFile(for: loaded, name: name, in: work)
        }.value

        onStage(.thumbnail)
        let thumbnail = await thumbnailFile(for: model.url, in: work)

        onStage(.saving)
        let fileBytes = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize.map { Int64($0) }
        let manifest = ScanManifest(
            name: name.isEmpty ? displayName : name, createdAt: Date(), mode: .object, device: device, status: .ready,
            models: [model.entry],
            origin: .imported(fileName: url.lastPathComponent, format: loaded.format.rawValue, fileBytes: fileBytes))
        var files = [BundleFile(source: model.url, path: model.entry.path)]
        if let thumbnail { files.append(BundleFile(source: thumbnail, path: "thumbnail.jpg")) }
        _ = try await Task.detached(priority: .userInitiated) {
            try library.addScan(manifest, files: files)
        }.value
        return manifest.id
    }

    /// The «Спробуй переглядач» scan: MeshCore's procedural vase as a USDZ.
    static func addDemo(name: String, library: ScanLibrary, device: CaptureDevice) async throws -> UUID {
        let work = FileManager.default.temporaryDirectory.appending(path: "demo-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }
        let model = try await Task.detached(priority: .userInitiated) {
            let vase = DemoModel.vase()
            var file = try modelFile(
                for: LoadedModel(geometry: .mesh(vase), format: .usdz, textureFileCount: 0, originalUSDZ: nil),
                name: name, in: work, forceWrite: true)
            file.entry.pipelineVersion = "demo-1"
            return file
        }.value
        let thumbnail = await thumbnailFile(for: model.url, in: work)
        let manifest = ScanManifest(
            name: name, createdAt: Date(), mode: .object, device: device, status: .ready, models: [model.entry], origin: .demo)
        var files = [BundleFile(source: model.url, path: model.entry.path)]
        if let thumbnail { files.append(BundleFile(source: thumbnail, path: "thumbnail.jpg")) }
        _ = try await Task.detached(priority: .userInitiated) {
            try library.addScan(manifest, files: files)
        }.value
        return manifest.id
    }

    // MARK: Steps

    struct ModelFile: Sendable {
        var url: URL
        var entry: ModelEntry
    }

    /// The bundle's model file and its entry: the original USDZ copied, a mesh written as USDZ, a
    /// point cloud written as PLY.
    static func modelFile(for loaded: LoadedModel, name: String, in work: URL, forceWrite: Bool = false) throws -> ModelFile {
        let now = Date()
        switch loaded.geometry {
        case .pointCloud(let cloud):
            let url = work.appending(path: "imported.ply")
            let files = try MeshExporter.export(cloud, format: .ply, options: ExportOptions(centerAtOrigin: false), title: name)
            guard let data = files.first?.data else { throw ModelLoadError.empty }
            try data.write(to: url, options: .atomic)
            let size = cloud.bounds?.size ?? .zero
            return ModelFile(url: url, entry: ModelEntry(
                path: "models/imported.ply", quality: .onDevice, pipelineVersion: "import-\(loaded.format.rawValue)",
                createdAt: now, dimensionsMillimetres: dimensions(size)))
        case .mesh(let mesh):
            let url = work.appending(path: "model.usdz")
            if !forceWrite, let original = loaded.originalUSDZ {
                try FileManager.default.copyItem(at: original, to: url)
            } else {
                let data = try USDZWriter.archive(mesh, name: name, baseName: ExportFileName.make(from: name))
                try data.write(to: url, options: .atomic)
            }
            let size = mesh.bounds?.size ?? .zero
            return ModelFile(url: url, entry: ModelEntry(
                path: forceWrite ? "models/demo.usdz" : "models/imported.usdz", quality: .onDevice,
                pipelineVersion: "import-\(loaded.format.rawValue)", createdAt: now,
                triangles: mesh.triangleCount, dimensionsMillimetres: dimensions(size),
                textureSize: mesh.material?.baseColorTexture?.maxPixelSide))
        }
    }

    static func dimensions(_ size: SIMD3<Float>) -> Dimensions {
        Dimensions(x: Double(size.x) * 1_000, y: Double(size.y) * 1_000, z: Double(size.z) * 1_000)
    }

    /// A JPEG of the model rendered by Quick Look on the viewer's dark stage; nil when Quick Look
    /// cannot render it (the card then shows its placeholder).
    static func thumbnailFile(for model: URL, in work: URL) async -> URL? {
        let request = QLThumbnailGenerator.Request(
            fileAt: model, size: CGSize(width: 360, height: 360), scale: 2, representationTypes: .thumbnail)
        guard let representation = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request),
              let flattened = flattened(representation.cgImage),
              let data = ImageCoding.thumbnailJPEG(flattened)
        else { return nil }
        let url = work.appending(path: "thumbnail.jpg")
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    /// The image over the capture background (a JPEG has no alpha).
    static func flattened(_ image: CGImage) -> CGImage? {
        let width = image.width, height = image.height
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        let background = ColorToken.bgCapture.value(in: .capture)
        context.setFillColor(red: background.red, green: background.green, blue: background.blue, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}
