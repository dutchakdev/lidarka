import Foundation
import MeshCore

// The live mesh's level of detail (docs/dev/quick-lidar.md «Живий меш»): marching cubes over every
// `s`-th voxel instead of every one, about s² times fewer triangles, so a room fits the live mesh's
// buffer whole instead of losing arbitrary cubes. The final model never uses this: it is extracted
// from every voxel (`MarchingCubes.extract`).

extension QuickLidarPolicy {
    /// The live mesh's strides, finest first. Divisors of the block side, so a coarse cell's corners
    /// lie in its block or the +x / +y / +z neighbours, as at stride 1.
    public static let previewStrides = [1, 2, 4]
    /// Coarser once an extraction wants more than this share of the buffer…
    public static let previewCoarserAbove = 0.9
    /// …finer again only once the finer stride's estimate, `wanted · (s / finer)²`, is under this
    /// share: the gap between the two keeps the stride from flipping back and forth.
    public static let previewFinerBelow = 0.6

    /// The stride for the next extraction, from the last one's stride and the triangles it wanted
    /// (shown or not). Coarser: the finest stride whose estimate fits under `previewCoarserAbove`, or
    /// the coarsest; finer: the finest stride whose estimate is under `previewFinerBelow`.
    public static func previewStride(current: Int, wanted: Int, capacity: Int) -> Int {
        let strides = previewStrides
        let stride = strides.contains(current) ? current : strides[0]
        guard capacity > 0 else { return strides[strides.count - 1] }
        let limit = Double(capacity)
        func estimate(_ target: Int) -> Double {
            let ratio = Double(stride) / Double(target)
            return Double(max(0, wanted)) * ratio * ratio
        }
        if estimate(stride) > limit * previewCoarserAbove {
            return strides.first { $0 > stride && estimate($0) <= limit * previewCoarserAbove } ?? strides[strides.count - 1]
        }
        return strides.first { $0 < stride && estimate($0) < limit * previewFinerBelow } ?? stride
    }
}

/// The CPU reference of the live mesh at a stride: the Metal kernels `previewSamples` and
/// `extractPreview` follow it (AppTests compare them).
///
/// At stride `s` the cells are `s` voxels wide and their corners sit on every `s`-th voxel. A corner
/// takes its voxel when it was observed; otherwise the mean of the observed voxels of the smallest
/// cube `[g − k, g + k]³`, `k < s`, around it that has any. A lone voxel would not do: fusion writes
/// only two voxels behind a surface (`FusionParameters.behindVoxels`, fewer on slanted views), so a
/// coarse cell across a wall often has a deeper corner, never observed, and the cell would be a hole.
/// For the same reason a corner may lie in a block that was never allocated (a floor seen at a low
/// angle allocates no block 4 voxels above it): its cube still reaches the voxels of the cell's block.
/// Each cut is then found again on the fine voxels along its cell edge (the first sign change between
/// two observed voxels), so the vertices lie where stride 1 puts them; without one the corners'
/// values place it. Samples and cuts depend only on their corner and edge, so neighbouring cells
/// agree on shared faces: no cracks.
public enum PreviewExtraction {
    /// The sample at global voxel `g` (a multiple of `stride`), or nil when nothing around it was
    /// observed.
    public static func sample(_ field: VoxelField, at g: SIMD3<Int32>, stride s: Int) -> Voxel? {
        for k in 0..<s {
            var tsdf: Float = 0, weight: Float = 0, count = 0
            for dz in -k...k {
                for dy in -k...k {
                    for dx in -k...k where max(abs(dx), abs(dy), abs(dz)) == k {
                        // The inner cubes had nothing: the shell is the whole cube's observed part.
                        guard let voxel = voxel(field, g &+ SIMD3(Int32(dx), Int32(dy), Int32(dz))), voxel.weight > 0 else { continue }
                        tsdf += voxel.tsdf
                        weight += voxel.weight
                        count += 1
                    }
                }
            }
            if count > 0 { return Voxel(tsdf: tsdf / Float(count), weight: weight / Float(count)) }
        }
        return nil
    }

    /// The corner samples kept at most: past it the cache starts over at the next block. Samples
    /// are a pure function of the field, so this changes the time, never the mesh; without it a
    /// full pool would keep a sample for every lattice point (~12 million at stride 2).
    public static let sampleCacheLimit = 1 << 16

    /// The welded mesh at `stride` (1, 2 or 4; 1 is `MarchingCubes.extract`). Metres, world axes,
    /// counter-clockwise from free space.
    public static func extract(_ field: VoxelField, stride s: Int, options: MarchingCubes.Options = .init()) -> TriangleMesh {
        var ledger = ExtractionLedger()
        return extract(field, stride: s, options: options, maxTriangles: nil, ledger: &ledger).mesh
    }

    /// `extract`, stopping after the block that takes the surface past `maxTriangles` (`complete`
    /// false, the mesh so far). `ledger` follows the buffers' bytes block by block.
    public static func extract(
        _ field: VoxelField, stride s: Int, options: MarchingCubes.Options, maxTriangles: Int?, ledger: inout ExtractionLedger
    ) -> (mesh: TriangleMesh, complete: Bool) {
        precondition(QuickLidarPolicy.previewStrides.contains(s), "a stride the live mesh uses")
        let blocks = field.blocks
        let n = VoxelBlock.side / s
        var samples: [Int64: Voxel] = [:]
        var complete = true
        func corner(_ g: SIMD3<Int32>) -> Voxel? {
            let key = MarchingCubes.edgeKey(g, axis: 0)
            if let known = samples[key] { return known.weight > 0 ? known : nil }
            let value = sample(field, at: g, stride: s)
            samples[key] = value ?? Voxel(tsdf: 1, weight: 0)
            return value
        }

        var positions: [SIMD3<Float>] = []
        var indices: [UInt32] = []
        var vertexByEdge: [Int64: UInt32] = [:]
        var values = [Float](repeating: 0, count: 8)
        let list = options.blocks ?? (0..<Int32(blocks.count)).map { $0 }
        for block in list.map(Int.init) {
            if samples.count > sampleCacheLimit { samples.removeAll(keepingCapacity: true) }
            let origin = blocks.coordinates[block] &* Int32(VoxelBlock.side)
            for w in 0..<n {
                for v in 0..<n {
                    cells: for u in 0..<n {
                        // The cell's lowest voxel.
                        let cell = origin &+ SIMD3(Int32(u), Int32(v), Int32(w)) &* Int32(s)
                        var config = 0
                        var strongest: Float = 0
                        for i in 0..<8 {
                            guard let sample = corner(cell &+ MarchingCubes.cornerOffset(i) &* Int32(s)) else { continue cells }
                            values[i] = sample.tsdf
                            strongest = max(strongest, sample.weight)
                            if sample.tsdf < 0 { config |= 1 << i }
                        }
                        if strongest < options.minWeight { continue }
                        let cellTriangles = MarchingCubes.triangles[config]
                        if cellTriangles.isEmpty { continue }
                        var edgeVertex = [UInt32](repeating: 0, count: 12)
                        var made = [Bool](repeating: false, count: 12)
                        for triangle in cellTriangles {
                            for e in [triangle.0, triangle.1, triangle.2] where !made[e] {
                                made[e] = true
                                let (a, b) = MarchingCubes.edgeCorners[e]
                                let start = cell &+ MarchingCubes.cornerOffset(a) &* Int32(s)
                                let key = MarchingCubes.edgeKey(start, axis: e / 4)
                                if let existing = vertexByEdge[key] {
                                    edgeVertex[e] = existing
                                } else {
                                    let index = UInt32(positions.count)
                                    let step = MarchingCubes.cornerOffset(b) &- MarchingCubes.cornerOffset(a)
                                    positions.append(cut(field, from: start, step: step, stride: s, values[a], values[b]))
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
            ledger.observe(ExtractionLedger.bytes(positions: positions, indices: indices, edges: vertexByEdge, samples: samples))
            if let maxTriangles, indices.count / 3 > maxTriangles {
                complete = false
                break
            }
        }
        // Positions are finite and indices in range by construction.
        let mesh = (try? TriangleMesh(positions: positions, indices: indices)) ?? (try! TriangleMesh(positions: [], indices: []))
        return (mesh, complete)
    }

    /// Where the surface cuts the cell edge from voxel `start` along `step` (a unit axis), `stride`
    /// voxels long, whose end samples are `a` and `b`: the first sign change between two observed
    /// voxels on it, else between the samples. Metres.
    static func cut(_ field: VoxelField, from start: SIMD3<Int32>, step: SIMD3<Int32>, stride s: Int, _ a: Float, _ b: Float) -> SIMD3<Float> {
        var along = a / (a - b) * Float(s)
        if s > 1 {
            var previous = voxel(field, start)
            for j in 0..<s {
                let next = voxel(field, start &+ step &* Int32(j + 1))
                if let p = previous, let q = next, p.weight > 0, q.weight > 0, (p.tsdf < 0) != (q.tsdf < 0) {
                    along = Float(j) + p.tsdf / (p.tsdf - q.tsdf)
                    break
                }
                previous = next
            }
        }
        let point = SIMD3<Float>(start) + SIMD3<Float>(step) * along
        return (point + 0.5) * field.voxelSize
    }

    /// The voxel at a global coordinate, or nil when its block does not exist.
    static func voxel(_ field: VoxelField, _ g: SIMD3<Int32>) -> Voxel? {
        let side = Int32(VoxelBlock.side)
        let coordinate = SIMD3(floorDiv(g.x, side), floorDiv(g.y, side), floorDiv(g.z, side))
        guard let block = field.blocks.index(of: coordinate) else { return nil }
        let local = g &- coordinate &* side
        return field.voxel(block * VoxelBlock.voxelCount + Int(local.x) + 8 * Int(local.y) + 64 * Int(local.z))
    }
}
