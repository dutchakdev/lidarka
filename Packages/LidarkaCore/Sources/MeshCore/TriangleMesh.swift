/// An indexed triangle mesh in meters (the capture's units), Y up, right-handed — the ARKit and
/// USD convention. Triangles are counter-clockwise when seen from outside, so their normals point
/// outwards.
///
/// Optional per-vertex attributes share the position's index (one index buffer, like glTF): a
/// vertex on a UV seam is stored once per side, with the same position and different UVs.
public struct TriangleMesh: Equatable, Sendable {
    public private(set) var positions: [SIMD3<Float>]
    /// Three indices per triangle into `positions`.
    public private(set) var indices: [UInt32]
    /// Unit normals, one per vertex, or nil.
    public private(set) var normals: [SIMD3<Float>]?
    /// Texture coordinates, one per vertex, or nil. OBJ/USD convention: (0, 0) is the image's
    /// bottom-left corner and v grows upwards (the GLB writer flips v for glTF).
    public private(set) var uvs: [SIMD2<Float>]?
    /// The single material of the whole mesh, or nil for an untextured, uncoloured mesh.
    public var material: MeshMaterial?

    public init(
        positions: [SIMD3<Float>],
        indices: [UInt32],
        normals: [SIMD3<Float>]? = nil,
        uvs: [SIMD2<Float>]? = nil,
        material: MeshMaterial? = nil
    ) throws {
        guard indices.count % 3 == 0 else {
            throw MeshError.indexCountNotMultipleOfThree(indices.count)
        }
        if let bad = indices.first(where: { Int($0) >= positions.count }) {
            throw MeshError.indexOutOfRange(bad, vertexCount: positions.count)
        }
        try validateFinite(positions, .positions)
        if let normals {
            try validateCount(normals.count, .normals, vertexCount: positions.count)
            try validateFinite(normals, .normals)
        }
        if let uvs {
            try validateCount(uvs.count, .uvs, vertexCount: positions.count)
            try validateFinite(uvs, .uvs)
        }
        self.init(unchecked: positions, indices: indices, normals: normals, uvs: uvs, material: material)
    }

    /// For meshes derived from a valid mesh (transforms, simplification): no validation.
    init(
        unchecked positions: [SIMD3<Float>],
        indices: [UInt32],
        normals: [SIMD3<Float>]?,
        uvs: [SIMD2<Float>]?,
        material: MeshMaterial?
    ) {
        self.positions = positions
        self.indices = indices
        self.normals = normals
        self.uvs = uvs
        self.material = material
    }

    public var triangleCount: Int { indices.count / 3 }
    public var vertexCount: Int { positions.count }

    /// The three corners of triangle `index`.
    public func triangle(_ index: Int) -> (SIMD3<Float>, SIMD3<Float>, SIMD3<Float>) {
        let base = index * 3
        return (
            positions[Int(indices[base])],
            positions[Int(indices[base + 1])],
            positions[Int(indices[base + 2])]
        )
    }

    /// The axis-aligned bounds, or nil for a mesh without vertices.
    public var bounds: BoundingBox? { BoundingBox(enclosing: positions) }

    /// The texture writers actually export: a base-colour texture is useless without UVs.
    var exportedTexture: MeshTexture? {
        uvs == nil ? nil : material?.baseColorTexture
    }
}

/// Codable as `{"min": [x, y, z], "max": [x, y, z]}` (edit history, crop boxes).
public struct BoundingBox: Equatable, Sendable, Codable {
    public var min: SIMD3<Float>
    public var max: SIMD3<Float>

    public init(min: SIMD3<Float>, max: SIMD3<Float>) {
        self.min = min
        self.max = max
    }

    /// The bounds of `points`, or nil when there are none.
    public init?(enclosing points: [SIMD3<Float>]) {
        guard var lower = points.first else { return nil }
        var upper = lower
        for point in points.dropFirst() {
            lower = pointwiseMin(lower, point)
            upper = pointwiseMax(upper, point)
        }
        self.init(min: lower, max: upper)
    }

    public var size: SIMD3<Float> { max - min }
    public var center: SIMD3<Float> { (min + max) / 2 }
}

/// A per-vertex attribute, as named in `MeshError`.
public enum MeshAttribute: String, Sendable {
    case positions, normals, uvs, colors
}

public enum MeshError: Error, Equatable {
    case indexCountNotMultipleOfThree(Int)
    case indexOutOfRange(UInt32, vertexCount: Int)
    /// An attribute array whose length differs from the vertex count.
    case attributeCountMismatch(MeshAttribute, count: Int, vertexCount: Int)
    /// NaN or infinity: no file format can carry it.
    case nonFiniteValue(MeshAttribute, index: Int)
}

func validateCount(_ count: Int, _ attribute: MeshAttribute, vertexCount: Int) throws {
    guard count == vertexCount else {
        throw MeshError.attributeCountMismatch(attribute, count: count, vertexCount: vertexCount)
    }
}

func validateFinite<V: SIMD>(_ values: [V], _ attribute: MeshAttribute) throws where V.Scalar == Float {
    for (index, value) in values.enumerated() {
        for lane in value.indices where !value[lane].isFinite {
            throw MeshError.nonFiniteValue(attribute, index: index)
        }
    }
}

/// The unit normal of a triangle, or zero for a degenerate one.
public func faceNormal(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>) -> SIMD3<Float> {
    let u = b - a
    let v = c - a
    let cross = SIMD3<Float>(
        u.y * v.z - u.z * v.y,
        u.z * v.x - u.x * v.z,
        u.x * v.y - u.y * v.x
    )
    let length = (cross * cross).sum().squareRoot()
    return length > 0 ? cross / length : .zero
}
