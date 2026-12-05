import Foundation
import MeshCore

/// Cleans a freshly extracted scan: drops slivers and the small floating pieces depth noise leaves
/// around a scan, and computes smooth vertex normals.
public enum MeshCleanup {
    public struct Options: Sendable {
        /// Pieces with fewer triangles than this are dropped…
        public var minComponentTriangles: Int
        /// …and so are pieces smaller than this share of the largest piece.
        public var minComponentShare: Float

        public init(minComponentTriangles: Int = 60, minComponentShare: Float = 0.002) {
            self.minComponentTriangles = minComponentTriangles
            self.minComponentShare = minComponentShare
        }
    }

    /// The pieces that stay and how many were dropped.
    public struct Result: Sendable {
        public var mesh: TriangleMesh
        public var removedComponents: Int
        public var removedTriangles: Int
    }

    /// Removes zero-area triangles and small connected pieces (connected through shared vertices),
    /// then unused vertices. The mesh must be welded (marching cubes output is).
    public static func clean(_ mesh: TriangleMesh, options: Options = Options()) -> Result {
        let triangleCount = mesh.triangleCount
        var keep = [Bool](repeating: true, count: triangleCount)
        for triangle in 0..<triangleCount {
            let (a, b, c) = mesh.triangle(triangle)
            if faceNormal(a, b, c) == .zero { keep[triangle] = false }
        }

        // Components by union-find over vertices.
        var parent = Array(0..<mesh.vertexCount)
        func find(_ x: Int) -> Int {
            var x = x
            while parent[x] != x {
                parent[x] = parent[parent[x]]
                x = parent[x]
            }
            return x
        }
        for triangle in 0..<triangleCount where keep[triangle] {
            let a = find(Int(mesh.indices[triangle * 3]))
            for corner in 1..<3 {
                let b = find(Int(mesh.indices[triangle * 3 + corner]))
                if a != b { parent[b] = a }
            }
        }
        var sizes: [Int: Int] = [:]
        for triangle in 0..<triangleCount where keep[triangle] {
            sizes[find(Int(mesh.indices[triangle * 3])), default: 0] += 1
        }
        let largest = sizes.values.max() ?? 0
        let threshold = max(options.minComponentTriangles, Int(Float(largest) * options.minComponentShare))
        // The largest piece always stays, even when it is small.
        let small = Set(sizes.filter { $0.value < threshold && $0.value != largest }.keys)
        var removedTriangles = 0
        for triangle in 0..<triangleCount where keep[triangle] {
            if small.contains(find(Int(mesh.indices[triangle * 3]))) {
                keep[triangle] = false
                removedTriangles += 1
            }
        }

        var remap = [Int32](repeating: -1, count: mesh.vertexCount)
        var positions: [SIMD3<Float>] = []
        var indices: [UInt32] = []
        indices.reserveCapacity(mesh.indices.count)
        for triangle in 0..<triangleCount where keep[triangle] {
            for corner in 0..<3 {
                let vertex = Int(mesh.indices[triangle * 3 + corner])
                if remap[vertex] < 0 {
                    remap[vertex] = Int32(positions.count)
                    positions.append(mesh.positions[vertex])
                }
                indices.append(UInt32(remap[vertex]))
            }
        }
        let cleaned = (try? TriangleMesh(positions: positions, indices: indices)) ?? mesh
        return Result(mesh: cleaned, removedComponents: small.count, removedTriangles: removedTriangles)
    }

    /// The same mesh with area-weighted vertex normals (zero-area triangles add nothing; a vertex
    /// with no area gets +Y).
    public static func withVertexNormals(_ mesh: TriangleMesh) -> TriangleMesh {
        var sums = [SIMD3<Float>](repeating: .zero, count: mesh.vertexCount)
        for triangle in 0..<mesh.triangleCount {
            let ia = Int(mesh.indices[triangle * 3]), ib = Int(mesh.indices[triangle * 3 + 1]), ic = Int(mesh.indices[triangle * 3 + 2])
            let a = mesh.positions[ia], b = mesh.positions[ib], c = mesh.positions[ic]
            let weighted = cross(b - a, c - a)  // length = 2 · area
            sums[ia] += weighted
            sums[ib] += weighted
            sums[ic] += weighted
        }
        let normals = sums.map { sum -> SIMD3<Float> in
            let n = normalized(sum)
            return n == .zero ? SIMD3(0, 1, 0) : n
        }
        return (try? TriangleMesh(positions: mesh.positions, indices: mesh.indices, normals: normals, uvs: mesh.uvs, material: mesh.material)) ?? mesh
    }
}
