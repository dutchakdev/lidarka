import Foundation

/// What the size estimate needs to know about a mesh: cheap to keep while the detail slider moves.
public struct MeshStatistics: Equatable, Sendable {
    public var triangleCount: Int
    public var vertexCount: Int
    public var hasNormals: Bool
    public var hasUVs: Bool
    public var materialName: String?
    /// The encoded base-colour texture's byte count and longest side; zero without a texture.
    public var textureByteCount: Int
    public var textureMaxPixelSide: Int
    /// In capture space (meters, Y up); drives the digit count of text formats.
    public var bounds: BoundingBox?

    public init(
        triangleCount: Int, vertexCount: Int, hasNormals: Bool, hasUVs: Bool, materialName: String? = nil,
        textureByteCount: Int = 0, textureMaxPixelSide: Int = 0, bounds: BoundingBox? = nil
    ) {
        self.triangleCount = triangleCount
        self.vertexCount = vertexCount
        self.hasNormals = hasNormals
        self.hasUVs = hasUVs
        self.materialName = materialName
        self.textureByteCount = textureByteCount
        self.textureMaxPixelSide = textureMaxPixelSide
        self.bounds = bounds
    }

    public init(_ mesh: TriangleMesh) {
        let texture = mesh.exportedTexture
        self.init(
            triangleCount: mesh.triangleCount, vertexCount: mesh.vertexCount,
            hasNormals: mesh.normals != nil, hasUVs: mesh.uvs != nil, materialName: mesh.material?.name,
            textureByteCount: texture?.data.count ?? 0, textureMaxPixelSide: texture?.maxPixelSide ?? 0,
            bounds: mesh.bounds)
    }

    /// The statistics after simplifying to `triangles`: vertices shrink in proportion (seams
    /// included), the bounds and texture stay.
    public func simplified(toTriangles triangles: Int) -> MeshStatistics {
        guard triangles < triangleCount, triangleCount > 0 else { return self }
        var result = self
        result.triangleCount = max(0, triangles)
        result.vertexCount = Int((Double(vertexCount) * Double(result.triangleCount) / Double(triangleCount)).rounded())
        return result
    }
}

/// Estimates export sizes for the export sheet's live label («120 000 ▲ · 11,2 МБ»).
///
/// Binary layouts (STL, PLY, GLB) are computed from the same constants the writers use; GLB's
/// JSON is approximated. Text formats (OBJ, 3MF, the USDA layer of USDZ) assume coordinates
/// spread evenly over the bounds (exact for a sphere, close for scanned objects) to count digits.
/// Within ±10 % of the writers for typical scans (tested).
public enum ExportSizeEstimator {
    /// The bytes the export of a mesh with `statistics` would take, all files together.
    /// `options.targetTriangleCount` (the slider) is applied.
    public static func bytes(for statistics: MeshStatistics, format: ExportFormat, options: ExportOptions, title: String = "scan") -> Int {
        let options = options.resolved(for: format)
        var stats = statistics
        if let target = options.targetTriangleCount { stats = stats.simplified(toTriangles: target) }
        let base = ExportFileName.make(from: title)
        let texture = format.carriesTexture ? textureBytes(stats, options.textureSize) : 0
        let v = stats.vertexCount, t = stats.triangleCount

        switch format {
        case .stl:
            return STLWriter.headerLength + 4 + t * STLWriter.bytesPerTriangle
        case .ply:
            let header = PLYWriter.header(vertexCount: v, hasNormals: stats.hasNormals, hasColors: false,
                                          faceCount: t, comments: MeshExporter.plyComments(options))
            return header.utf8.count + v * (stats.hasNormals ? 24 : 12) + t * 13
        case .glb:
            var json = 650 + 2 * title.utf8.count
            if stats.hasNormals { json += 110 }
            if stats.hasUVs { json += 110 }
            if let name = stats.materialName { json += 100 + name.utf8.count }
            if texture > 0 { json += 300 }
            let bin = v * (12 + (stats.hasNormals ? 12 : 0) + (stats.hasUVs ? 8 : 0)) + t * 12 + padded4(texture)
            return 12 + 8 + padded4(json) + 8 + bin
        case .obj:
            return objBytes(stats, options: options, base: base, texture: texture)
        case .threeMF:
            return threeMFBytes(stats, options: options, title: title)
        case .usdz:
            return usdzBytes(stats, options: options, base: base, title: title, texture: texture)
        }
    }

    /// The bytes of a PLY point cloud: exact.
    public static func pointCloudBytes(count: Int, hasNormals: Bool, hasColors: Bool, options: ExportOptions) -> Int {
        let header = PLYWriter.header(vertexCount: count, hasNormals: hasNormals, hasColors: hasColors,
                                      faceCount: nil, comments: MeshExporter.plyComments(options.resolved(for: .ply)))
        return header.utf8.count + count * (12 + (hasNormals ? 12 : 0) + (hasColors ? 3 : 0))
    }

    // MARK: - Text formats

    private static func objBytes(_ stats: MeshStatistics, options: ExportOptions, base: String, texture: Int) -> Int {
        let v = Double(stats.vertexCount), t = Double(stats.triangleCount)
        let axes = averageCoordinateLengths(stats, options: options)
        var bytes = 14 + 3 + base.utf8.count  // "# Lidarka OBJ\n", "o <base>\n"
        var total = v * (5 + axes.x + axes.y + axes.z)  // "v x y z\n"
        if stats.hasUVs { total += v * (5 + 2 * fractionLength(places: OBJWriter.uvPlaces, negativeShare: 0)) }
        if stats.hasNormals { total += v * (6 + 3 * fractionLength(places: OBJWriter.normalPlaces, negativeShare: 0.5)) }
        let digits = averageDigits(upTo: stats.vertexCount, from: 1)
        let reference: Double = switch (stats.hasUVs, stats.hasNormals) {
        case (true, true): 3 * digits + 2
        case (false, true): 2 * digits + 2
        case (true, false): 2 * digits + 1
        case (false, false): digits
        }
        total += t * (2 + 3 * (1 + reference))  // "f" + " ref" × 3 + "\n"
        if let name = stats.materialName {
            let material = OBJWriter.sanitizedMaterialName(name)
            bytes += 12 + base.utf8.count + 8 + material.utf8.count  // mtllib, usemtl
            bytes += 66 + material.utf8.count  // the MTL file
            if texture > 0 { bytes += 20 + base.utf8.count + texture }  // map_Kd line, the image
        }
        return bytes + Int(total.rounded())
    }

    private static func usdzBytes(_ stats: MeshStatistics, options: ExportOptions, base: String, title: String, texture: Int) -> Int {
        let v = Double(stats.vertexCount), t = Double(stats.triangleCount)
        let names = USDZWriter.Names(title: title, materialName: stats.materialName)
        let textureName: String? = texture > 0 ? "\(base)-texture.png" : nil  // .jpg is as long
        var fixed = USDZWriter.prologue(names).utf8.count + USDZWriter.binding(names).utf8.count
            + USDZWriter.epilogue(names, textureName: textureName).utf8.count
        for part in [USDZWriter.Part.counts, USDZWriter.Part.indices, USDZWriter.Part.points, USDZWriter.Part.pointsEnd] {
            fixed += part.utf8.count
        }
        if stats.hasNormals { fixed += USDZWriter.Part.normals.utf8.count + USDZWriter.Part.perVertex.utf8.count }
        if stats.hasUVs { fixed += USDZWriter.Part.st.utf8.count + 1 + USDZWriter.Part.perVertex.utf8.count }

        let axes = averageCoordinateLengths(stats, options: options)
        let point = 4 + axes.x + axes.y + axes.z  // ",(x,y,z)"
        var total = 2 * point + 1  // the extent
        total += v * point + 1  // points
        total += 2 * t  // faceVertexCounts: ",3"
        total += 3 * t * (1 + averageDigits(upTo: stats.vertexCount - 1, from: 0))  // faceVertexIndices
        if stats.hasNormals { total += v * (4 + 3 * fractionLength(places: USDZWriter.normalPlaces, negativeShare: 0.5)) + 1 }
        if stats.hasUVs { total += v * (3 + 2 * fractionLength(places: USDZWriter.uvPlaces, negativeShare: 0)) }

        // The package: local header, padding to 64 (about half of it on average), central header.
        let entries = ["\(base).usda"] + (textureName.map { [$0] } ?? [])
        let zip = 22 + entries.reduce(0) { $0 + 30 + 46 + 2 * $1.utf8.count + 36 }
        return zip + fixed + texture + Int(total.rounded())
    }

    private static func threeMFBytes(_ stats: MeshStatistics, options: ExportOptions, title: String) -> Int {
        // The writer merges vertices by position: a closed mesh then has T / 2 + 2 of them (Euler).
        let welded = min(stats.vertexCount, stats.triangleCount / 2 + 2)
        let v = Double(welded), t = Double(stats.triangleCount)
        let axes = averageCoordinateLengths(stats, options: options)
        let title = xmlEscaped(title).utf8.count
        let fixedModel = 450 + options.unit.threeMFName.utf8.count + 2 * title
        let vertices = v * (25 + axes.x + axes.y + axes.z)  // <vertex x="" y="" z=""/>\n
        let triangles = t * (30 + 3 * averageDigits(upTo: welded - 1, from: 0))  // <triangle v1="" v2="" v3=""/>\n
        let parts = [ThreeMFWriter.contentTypesPath, ThreeMFWriter.relationshipsPath, ThreeMFWriter.modelPath]
        let zip = 22 + parts.reduce(0) { $0 + 30 + 46 + 2 * $1.utf8.count }
        return zip + ThreeMFWriter.contentTypes.utf8.count + ThreeMFWriter.relationships.utf8.count
            + fixedModel + Int((vertices + triangles).rounded())
    }

    /// The average written length of x, y and z in file space for coordinates spread evenly
    /// over the (transformed) bounds.
    private static func averageCoordinateLengths(_ stats: MeshStatistics, options: ExportOptions) -> SIMD3<Double> {
        // Without bounds, assume a 30 cm object.
        let bounds = stats.bounds ?? BoundingBox(min: SIMD3(repeating: -0.15), max: SIMD3(repeating: 0.15))
        let box = options.transform(for: bounds).apply(to: bounds)
        let places = options.unit.decimalPlaces
        var result = SIMD3<Double>()
        for axis in 0..<3 {
            let low = Double(box.min[axis]), high = Double(box.max[axis])
            let span = high - low
            let negativeShare: Double
            let integerDigits: Double
            if span <= 0 {
                negativeShare = low < 0 ? 1 : 0
                integerDigits = Double(digits(of: abs(low)))
            } else {
                negativeShare = max(0, min(high, 0) - low) / span
                let integral = low >= 0 ? digitIntegral(high) - digitIntegral(low)
                    : high <= 0 ? digitIntegral(-low) - digitIntegral(-high)
                    : digitIntegral(-low) + digitIntegral(high)
                integerDigits = integral / span
            }
            result[axis] = negativeShare + integerDigits + fractionLength(places: places, negativeShare: 0) - 1
        }
        return result
    }

    /// The length of a number in [0, 1) written with `places` decimals ("0.xxxxxx", trailing
    /// zeros trimmed: one is expected in nine numbers) plus the sign share.
    private static func fractionLength(places: Int, negativeShare: Double) -> Double {
        guard places > 0 else { return 1 + negativeShare }
        return negativeShare + 2 + Double(places) - 1.0 / 9
    }

    /// The number of integer digits of `value` (at least one: "0.5").
    private static func digits(of value: Double) -> Int {
        var count = 1
        var limit = 10.0
        while value >= limit {
            count += 1
            limit *= 10
        }
        return count
    }

    /// ∫₀ᵃ digits(x) dx.
    private static func digitIntegral(_ a: Double) -> Double {
        var total = 0.0
        var low = 0.0
        var high = 10.0
        var count = 1.0
        while a > low {
            total += (min(a, high) - low) * count
            low = high
            high *= 10
            count += 1
        }
        return total
    }

    /// The average decimal length of the integers from `start` through `last`.
    private static func averageDigits(upTo last: Int, from start: Int) -> Double {
        guard last >= start else { return 1 }
        var total = 0
        var low = start
        var limit = 10
        var count = 1
        while low <= last {
            let high = min(last, limit - 1)
            if high >= low { total += (high - low + 1) * count }
            low = max(low, limit)
            limit *= 10
            count += 1
        }
        return Double(total) / Double(last - start + 1)
    }

    private static func textureBytes(_ stats: MeshStatistics, _ size: TextureSize) -> Int {
        guard stats.hasUVs, stats.materialName != nil, stats.textureByteCount > 0 else { return 0 }
        guard let limit = size.maxPixelSide, stats.textureMaxPixelSide > limit else { return stats.textureByteCount }
        // Encoded size roughly follows the pixel count.
        let ratio = Double(limit) / Double(stats.textureMaxPixelSide)
        return Int((Double(stats.textureByteCount) * ratio * ratio).rounded())
    }

    private static func padded4(_ value: Int) -> Int { (value + 3) / 4 * 4 }
}
