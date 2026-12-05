/// The one call the export sheet makes: simplify (the detail slider), transform (centre, up axis,
/// units) and write. Input is in capture space — meters, Y up — as loaded from the scan's USDZ.
///
///     let files = try MeshExporter.export(mesh, format: .obj, options: options, title: "Керамічна ваза")
///     // [keramichna-vaza.obj, keramichna-vaza.mtl, keramichna-vaza-texture.jpg]
///
/// Texture resizing (`options.textureSize`) is the caller's job: resize the material's image
/// before calling (MeshCore never decodes pixels).
public enum MeshExporter {
    /// `title` is the scan's name: it goes into GLB, 3MF and USDZ metadata, and `fileBaseName` (default:
    /// the transliterated title) names the files.
    public static func export(
        _ mesh: TriangleMesh,
        format: ExportFormat,
        options: ExportOptions,
        title: String,
        fileBaseName: String? = nil
    ) throws -> [ExportFile] {
        guard format.hasPortableWriter else { throw ExportError.noPortableWriter(format) }
        let options = options.resolved(for: format)
        let base = ExportFileName.make(from: fileBaseName ?? title)

        var model = mesh
        if let target = options.targetTriangleCount {
            model = MeshSimplifier.simplify(model, targetTriangles: target).mesh
        }
        guard model.triangleCount > 0 else { throw ExportError.emptyMesh }
        model = options.transform(for: model.bounds).apply(to: model)

        switch format {
        case .obj:
            return OBJWriter.files(for: model, baseName: base, positionPlaces: options.unit.decimalPlaces)
        case .stl:
            return [ExportFile(name: "\(base).stl", data: STLWriter.binary(model))]
        case .ply:
            return [ExportFile(name: "\(base).ply", data: PLYWriter.binary(model, comments: plyComments(options)))]
        case .glb:
            return [ExportFile(name: "\(base).glb", data: try GLBWriter.binary(model, name: title))]
        case .threeMF:
            // 3MF holds geometry only. Merging the copies a UV seam or a normal crease leaves at
            // one position makes a closed scan a closed (manifold) mesh, as slicers expect.
            let geometry = MeshSimplifier.welded(TriangleMesh(
                unchecked: model.positions, indices: model.indices, normals: nil, uvs: nil, material: nil))
            return [ExportFile(name: "\(base).3mf", data: try ThreeMFWriter.archive(geometry, unit: options.unit, title: title))]
        case .usdz:
            // Meters and Y up (fixed by the format): AR Quick Look shows the model 1:1.
            return [ExportFile(name: "\(base).usdz", data: try USDZWriter.archive(model, name: title, baseName: base))]
        }
    }

    /// Point clouds go to PLY only. `targetPointCount` thins the cloud first.
    public static func export(
        _ cloud: PointCloud,
        format: ExportFormat,
        options: ExportOptions,
        title: String,
        fileBaseName: String? = nil,
        targetPointCount: Int? = nil
    ) throws -> [ExportFile] {
        guard !format.requiresMesh else { throw ExportError.formatNeedsMesh(format) }
        let options = options.resolved(for: format)
        var points = cloud
        if let targetPointCount { points = MeshSimplifier.simplify(points, targetPoints: targetPointCount) }
        guard points.count > 0 else { throw ExportError.emptyMesh }
        points = options.transform(for: points.bounds).apply(to: points)
        let base = ExportFileName.make(from: fileBaseName ?? title)
        return [ExportFile(name: "\(base).ply", data: PLYWriter.binary(points, comments: plyComments(options)))]
    }

    static func plyComments(_ options: ExportOptions) -> [String] {
        ["units \(options.unit.rawValue)", "up axis \(options.upAxis.rawValue.uppercased())"]
    }
}
