/// A point cloud in meters, Y up (like `TriangleMesh`), with optional per-point colours and normals.
/// Only PLY carries it; mesh-only formats (STL, 3MF, …) refuse it with `ExportError.formatNeedsMesh`.
public struct PointCloud: Equatable, Sendable {
    public private(set) var positions: [SIMD3<Float>]
    /// 8-bit sRGB colours, one per point, or nil.
    public private(set) var colors: [SIMD3<UInt8>]?
    /// Unit normals, one per point, or nil.
    public private(set) var normals: [SIMD3<Float>]?

    public init(positions: [SIMD3<Float>], colors: [SIMD3<UInt8>]? = nil, normals: [SIMD3<Float>]? = nil) throws {
        try validateFinite(positions, .positions)
        if let colors { try validateCount(colors.count, .colors, vertexCount: positions.count) }
        if let normals {
            try validateCount(normals.count, .normals, vertexCount: positions.count)
            try validateFinite(normals, .normals)
        }
        self.init(unchecked: positions, colors: colors, normals: normals)
    }

    init(unchecked positions: [SIMD3<Float>], colors: [SIMD3<UInt8>]?, normals: [SIMD3<Float>]?) {
        self.positions = positions
        self.colors = colors
        self.normals = normals
    }

    public var count: Int { positions.count }

    /// The axis-aligned bounds, or nil for an empty cloud.
    public var bounds: BoundingBox? { BoundingBox(enclosing: positions) }
}
