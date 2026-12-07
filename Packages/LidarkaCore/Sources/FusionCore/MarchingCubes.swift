import Foundation
import MeshCore

/// Marching cubes over a fused volume. The case table is generated, not typed in: for each of the
/// 256 inside/outside patterns the iso-surface's cuts across the six faces are chained into loops
/// and each loop is fanned into triangles. An ambiguous face (inside corners on a diagonal) always
/// separates its inside corners. The decision depends only on the face's four corners, which
/// neighbouring cubes share, so the surface has no cracks. Loops are wound counter-clockwise seen
/// from outside (from free space), the `TriangleMesh` convention, so normals face the camera side.
///
/// Corner `i` of a cube sits at offset `(i & 1, i >> 1 & 1, i >> 2 & 1)`; a corner is *inside* when
/// its TSDF is negative (behind the observed surface). Edge `e` runs along axis `e / 4`.
public enum MarchingCubes {
    /// The two corners of each of the 12 edges.
    public static let edgeCorners: [(Int, Int)] = (0..<12).map { edge in
        let axis = edge / 4, k = edge % 4
        let low: Int
        switch axis {
        case 0: low = (k & 1) << 1 | (k >> 1) << 2
        case 1: low = (k & 1) | (k >> 1) << 2
        default: low = (k & 1) | (k >> 1) << 1
        }
        return (low, low | 1 << axis)
    }

    /// The offset of a corner.
    @inline(__always)
    public static func cornerOffset(_ corner: Int) -> SIMD3<Int32> {
        SIMD3(Int32(corner & 1), Int32(corner >> 1 & 1), Int32(corner >> 2 & 1))
    }

    /// For each case (bit `i` set = corner `i` inside), the triangles as edge triples.
    public static let triangles: [[(Int, Int, Int)]] = (0..<256).map(makeCase)

    /// The most triangles any case makes.
    public static let maxTrianglesPerCube: Int = triangles.map(\.count).max() ?? 0

    /// The table flattened for the GPU: `maxTrianglesPerCube · 3 + 1` signed bytes per case, the
    /// edges of each triangle, then −1.
    public static var flatTable: [Int8] {
        let width = maxTrianglesPerCube * 3 + 1
        var table = [Int8](repeating: -1, count: 256 * width)
        for (config, list) in triangles.enumerated() {
            for (t, triangle) in list.enumerated() {
                table[config * width + t * 3] = Int8(triangle.0)
                table[config * width + t * 3 + 1] = Int8(triangle.1)
                table[config * width + t * 3 + 2] = Int8(triangle.2)
            }
        }
        return table
    }

    // MARK: Table generation

    private static func makeCase(_ config: Int) -> [(Int, Int, Int)] {
        func inside(_ corner: Int) -> Bool { config >> corner & 1 == 1 }
        func edge(_ a: Int, _ b: Int) -> Int {
            edgeCorners.firstIndex { ($0.0 == a && $0.1 == b) || ($0.0 == b && $0.1 == a) }!
        }

        // Cut segments across the six faces.
        var segments: [(Int, Int)] = []
        for axis in 0..<3 {
            let (u, v) = axis == 0 ? (1, 2) : axis == 1 ? (0, 2) : (0, 1)
            for side in 0..<2 {
                let base = side << axis
                let cycle = [base, base | 1 << u, base | 1 << u | 1 << v, base | 1 << v]
                let flags = cycle.map(inside)
                let edges = (0..<4).map { edge(cycle[$0], cycle[($0 + 1) % 4]) }
                let crossing = (0..<4).filter { flags[$0] != flags[($0 + 1) % 4] }
                if crossing.count == 2 {
                    segments.append((edges[crossing[0]], edges[crossing[1]]))
                } else if crossing.count == 4 {
                    // Ambiguous: cut each inside corner off on its own.
                    for i in 0..<4 where flags[i] {
                        segments.append((edges[(i + 3) % 4], edges[i]))
                    }
                }
            }
        }

        // Chain the segments into closed loops (every cut edge is in exactly two segments).
        var used = [Bool](repeating: false, count: segments.count)
        var loops: [[Int]] = []
        for start in segments.indices where !used[start] {
            used[start] = true
            var loop = [segments[start].0]
            var current = segments[start].1
            while current != loop[0] {
                loop.append(current)
                guard let next = segments.indices.first(where: { !used[$0] && (segments[$0].0 == current || segments[$0].1 == current) }) else { break }
                used[next] = true
                current = segments[next].0 == current ? segments[next].1 : segments[next].0
            }
            loops.append(loop)
        }

        // Wind each loop counter-clockwise seen from outside, then fan it.
        var result: [(Int, Int, Int)] = []
        for var loop in loops {
            var outward = SIMD3<Float>.zero
            for e in loop {
                let (a, b) = edgeCorners[e]
                let (inner, outer) = inside(a) ? (a, b) : (b, a)
                outward += SIMD3<Float>(cornerOffset(outer)) - SIMD3<Float>(cornerOffset(inner))
            }
            let points = loop.map(edgeMidpoint)
            var normal = SIMD3<Float>.zero
            for i in points.indices {
                normal += cross(points[i], points[(i + 1) % points.count])
            }
            if dot(normal, outward) < 0 { loop.reverse() }
            guard let triangles = triangulate(loop) else {
                preconditionFailure("marching cubes case \(config): no crack-free triangulation")
            }
            result += triangles
        }
        return result
    }

    /// The cube's faces as sets of their four edges.
    private static let faceEdges: [Set<Int>] = (0..<3).flatMap { axis in
        (0..<2).map { side in
            Set((0..<12).filter { edge in
                let (a, b) = edgeCorners[edge]
                return a >> axis & 1 == side && b >> axis & 1 == side
            })
        }
    }

    /// Ear-clips a loop (keeping its winding) so that no new diagonal joins two edges of one cube
    /// face: the neighbouring cube shares that face and could draw the same diagonal, and a mesh
    /// edge used four times is not a surface. Diagonals between edges on no common face lie inside
    /// this cube only. A small search: loops have at most 12 edges.
    static func triangulate(_ loop: [Int]) -> [(Int, Int, Int)]? {
        if loop.count == 3 { return [(loop[0], loop[1], loop[2])] }
        for i in loop.indices {
            let previous = loop[(i + loop.count - 1) % loop.count], next = loop[(i + 1) % loop.count]
            if faceEdges.contains(where: { $0.contains(previous) && $0.contains(next) }) { continue }
            var rest = loop
            rest.remove(at: i)
            if let triangles = triangulate(rest) {
                return [(previous, loop[i], next)] + triangles
            }
        }
        return nil
    }

    private static func edgeMidpoint(_ edge: Int) -> SIMD3<Float> {
        let (a, b) = edgeCorners[edge]
        return (SIMD3<Float>(cornerOffset(a)) + SIMD3<Float>(cornerOffset(b))) / 2
    }

    // MARK: Extraction

    /// Extraction settings.
    public struct Options: Sendable {
        /// A cube makes surface only when all its corners were observed (weight > 0) and its
        /// best-observed corner reached this weight: a lone noisy depth leaves nothing, while corners
        /// just behind the surface (which the back band fades) still close it.
        public var minWeight: Float
        /// Only these blocks (pool indices), or all.
        public var blocks: [Int32]?

        public init(minWeight: Float = 1, blocks: [Int32]? = nil) {
            self.minWeight = minWeight
            self.blocks = blocks
        }
    }

    /// The welded zero level set of the field: one vertex per cut voxel edge, shared by every
    /// triangle that uses it. Metres, world axes (Y up), counter-clockwise from free space.
    public static func extract(_ field: VoxelField, options: Options = Options()) -> TriangleMesh {
        var ledger = ExtractionLedger()
        return extract(field, options: options, maxTriangles: nil, ledger: &ledger).mesh
    }

    /// `extract`, stopping after the block that takes the surface past `maxTriangles` (`complete`
    /// false, the mesh so far). `ledger` follows the buffers' bytes block by block.
    public static func extract(
        _ field: VoxelField, options: Options, maxTriangles: Int?, ledger: inout ExtractionLedger
    ) -> (mesh: TriangleMesh, complete: Bool) {
        var positions: [SIMD3<Float>] = []
        var indices: [UInt32] = []
        var vertexByEdge: [Int64: UInt32] = [:]
        let blocks = field.blocks
        let list = options.blocks ?? (0..<Int32(blocks.count)).map { $0 }
        var values = [Float](repeating: 0, count: 8)
        let side = VoxelBlock.side
        var complete = true

        for block in list {
            let blockIndex = Int(block)
            let origin = blocks.coordinates[blockIndex] &* Int32(side)
            for z in 0..<side {
                for y in 0..<side {
                    cubes: for x in 0..<side {
                        var config = 0
                        var strongest: Float = 0
                        for corner in 0..<8 {
                            guard let voxel = voxel(field, block: blockIndex, x + (corner & 1), y + (corner >> 1 & 1), z + (corner >> 2 & 1)),
                                  voxel.weight > 0
                            else { continue cubes }
                            values[corner] = voxel.tsdf
                            strongest = max(strongest, voxel.weight)
                            if voxel.tsdf < 0 { config |= 1 << corner }
                        }
                        if strongest < options.minWeight { continue }
                        let cubeTriangles = triangles[config]
                        if cubeTriangles.isEmpty { continue }
                        let cube = origin &+ SIMD3(Int32(x), Int32(y), Int32(z))
                        var edgeVertex = [UInt32](repeating: 0, count: 12)
                        var made = [Bool](repeating: false, count: 12)
                        for triangle in cubeTriangles {
                            for e in [triangle.0, triangle.1, triangle.2] where !made[e] {
                                made[e] = true
                                let (a, b) = edgeCorners[e]
                                let start = cube &+ cornerOffset(a)
                                let key = edgeKey(start, axis: e / 4)
                                if let existing = vertexByEdge[key] {
                                    edgeVertex[e] = existing
                                } else {
                                    let t = values[a] / (values[a] - values[b])
                                    let p0 = (SIMD3<Float>(start) + 0.5) * field.voxelSize
                                    let p1 = (SIMD3<Float>(cube &+ cornerOffset(b)) + 0.5) * field.voxelSize
                                    let index = UInt32(positions.count)
                                    positions.append(p0 + (p1 - p0) * t)
                                    vertexByEdge[key] = index
                                    edgeVertex[e] = index
                                }
                            }
                            let a = edgeVertex[triangle.0], b = edgeVertex[triangle.1], c = edgeVertex[triangle.2]
                            if a != b, b != c, a != c {
                                indices.append(contentsOf: [a, b, c])
                            }
                        }
                    }
                }
            }
            ledger.observe(ExtractionLedger.bytes(positions: positions, indices: indices, edges: vertexByEdge))
            if let maxTriangles, indices.count / 3 > maxTriangles {
                complete = false
                break
            }
        }
        // Positions are finite and indices in range by construction.
        let mesh = (try? TriangleMesh(positions: positions, indices: indices)) ?? (try! TriangleMesh(positions: [], indices: []))
        return (mesh, complete)
    }

    /// Triangles `extract` would make from these blocks, without making them (the same cubes and
    /// rules; the rare triangle `extract` drops for a repeated vertex is counted).
    public static func countTriangles(_ field: VoxelField, blocks list: [Int32], minWeight: Float) -> Int {
        var total = 0
        let side = VoxelBlock.side
        for block in list {
            let blockIndex = Int(block)
            for z in 0..<side {
                for y in 0..<side {
                    cubes: for x in 0..<side {
                        var config = 0
                        var strongest: Float = 0
                        for corner in 0..<8 {
                            guard let voxel = voxel(field, block: blockIndex, x + (corner & 1), y + (corner >> 1 & 1), z + (corner >> 2 & 1)),
                                  voxel.weight > 0
                            else { continue cubes }
                            strongest = max(strongest, voxel.weight)
                            if voxel.tsdf < 0 { config |= 1 << corner }
                        }
                        if strongest < minWeight { continue }
                        total += triangles[config].count
                    }
                }
            }
        }
        return total
    }

    /// A voxel by block-local coordinates 0…8 (8 reaches into the +x / +y / +z neighbours).
    @inline(__always)
    static func voxel(_ field: VoxelField, block: Int, _ x: Int, _ y: Int, _ z: Int) -> Voxel? {
        let bits = (x >> 3) | (y >> 3) << 1 | (z >> 3) << 2
        let owner: Int
        if bits == 0 {
            owner = block
        } else {
            guard let neighbour = field.blocks.neighbour(of: block, offsetBits: bits) else { return nil }
            owner = neighbour
        }
        return field.voxel(owner * VoxelBlock.voxelCount + (x & 7) + 8 * (y & 7) + 64 * (z & 7))
    }

    /// The global voxel coordinate of an edge's lower end and its axis, packed.
    @inline(__always)
    static func edgeKey(_ start: SIMD3<Int32>, axis: Int) -> Int64 {
        // Global voxel coordinates stay within ±8192 (`VoxelBlock` ranges): 20 bits each is plenty.
        let x = Int64(start.x) + (1 << 19), y = Int64(start.y) + (1 << 19), z = Int64(start.z) + (1 << 19)
        return x | y << 20 | z << 40 | Int64(axis) << 60
    }
}
