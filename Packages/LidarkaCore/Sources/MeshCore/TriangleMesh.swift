/// An indexed triangle mesh in meters (the capture's units). Triangles are counter-clockwise
/// when seen from outside, so their normals point outwards.
public struct TriangleMesh: Equatable, Sendable {
    public private(set) var positions: [SIMD3<Float>]
    /// Three indices per triangle into `positions`.
    public private(set) var indices: [UInt32]

    public init(positions: [SIMD3<Float>], indices: [UInt32]) throws {
        guard indices.count % 3 == 0 else {
            throw MeshError.indexCountNotMultipleOfThree(indices.count)
        }
        if let bad = indices.first(where: { Int($0) >= positions.count }) {
            throw MeshError.indexOutOfRange(bad, vertexCount: positions.count)
        }
        self.positions = positions
        self.indices = indices
    }

    public var triangleCount: Int { indices.count / 3 }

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
    public var bounds: BoundingBox? {
        guard var lower = positions.first else { return nil }
        var upper = lower
        for point in positions.dropFirst() {
            lower = pointwiseMin(lower, point)
            upper = pointwiseMax(upper, point)
        }
        return BoundingBox(min: lower, max: upper)
    }
}

public struct BoundingBox: Equatable, Sendable {
    public var min: SIMD3<Float>
    public var max: SIMD3<Float>

    public init(min: SIMD3<Float>, max: SIMD3<Float>) {
        self.min = min
        self.max = max
    }

    public var size: SIMD3<Float> { max - min }
}

public enum MeshError: Error, Equatable {
    case indexCountNotMultipleOfThree(Int)
    case indexOutOfRange(UInt32, vertexCount: Int)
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
