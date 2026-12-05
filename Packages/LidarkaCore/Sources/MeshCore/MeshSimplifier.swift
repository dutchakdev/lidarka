internal import CMeshOptimizer

/// Mesh decimation for the detail slider, backed by meshoptimizer (vendored, MIT).
///
/// `simplify` first welds bit-identical vertices, so a mesh that arrives unindexed (a vertex per
/// corner) still has topology. It then collapses edges by quadric error with normals and UVs in
/// the metric. UV seams survive: a seam vertex is stored once per side (same position, different
/// UVs), and meshoptimizer only collapses such vertices along the seam, never across it. Finally
/// the triangles are reordered for the GPU vertex cache and unused vertices are dropped.
public enum MeshSimplifier {
    public struct Options: Equatable, Sendable {
        /// Stop before the target once the error would pass this, relative to the mesh's extent
        /// (0.01 = 1 %). nil never stops early: the detail slider asked for a triangle count.
        public var maxRelativeError: Float?
        /// Keep open borders (holes, cut planes) in place.
        public var lockBorder: Bool
        /// Allow removing small disconnected parts (scan debris) to reach the target.
        public var pruneSmallParts: Bool

        public init(maxRelativeError: Float? = nil, lockBorder: Bool = false, pruneSmallParts: Bool = false) {
            self.maxRelativeError = maxRelativeError
            self.lockBorder = lockBorder
            self.pruneSmallParts = pruneSmallParts
        }
    }

    public struct Result: Equatable, Sendable {
        public var mesh: TriangleMesh
        /// The deviation introduced, relative to the mesh's extent (meshoptimizer's metric, which
        /// includes the attribute error).
        public var relativeError: Float
    }

    /// Normals are unit vectors: a change of 1 / weight in a normal costs about as much as moving
    /// the vertex by the same fraction of the mesh's extent (meshoptimizer's recommended 0.5).
    static let normalWeight: Float = 0.5

    /// Simplifies to at most about `targetTriangles` triangles. It can stop above the target when
    /// topology forbids further collapses, or when `options.maxRelativeError` is reached. A target
    /// at or above the current count returns the mesh unchanged.
    public static func simplify(_ mesh: TriangleMesh, targetTriangles: Int, options: Options = Options()) -> Result {
        guard targetTriangles < mesh.triangleCount else { return Result(mesh: mesh, relativeError: 0) }
        let source = welded(mesh)
        let vertexCount = source.vertexCount

        var attributes: [Float] = []
        var weights: [Float] = []
        let uvWeight = source.uvs.map { automaticUVWeight($0, indices: source.indices) } ?? 0
        if source.normals != nil { weights += Array(repeating: normalWeight, count: 3) }
        if source.uvs != nil, uvWeight > 0 { weights += [uvWeight, uvWeight] }
        let stride = weights.count
        if stride > 0 {
            attributes.reserveCapacity(vertexCount * stride)
            for vertex in 0..<vertexCount {
                if let normals = source.normals { attributes += [normals[vertex].x, normals[vertex].y, normals[vertex].z] }
                if let uvs = source.uvs, uvWeight > 0 { attributes += [uvs[vertex].x, uvs[vertex].y] }
            }
        }

        var flags: UInt32 = 0
        if options.lockBorder { flags |= UInt32(meshopt_SimplifyLockBorder) }
        if options.pruneSmallParts { flags |= UInt32(meshopt_SimplifyPrune) }
        let maxError = options.maxRelativeError ?? .greatestFiniteMagnitude
        let targetIndexCount = max(0, targetTriangles) * 3

        var simplified = [UInt32](repeating: 0, count: source.indices.count)
        var error: Float = 0
        let indexCount = source.positions.withUnsafeBytes { positionBytes in
            let positions = positionBytes.baseAddress!.assumingMemoryBound(to: Float.self)
            let positionStride = MemoryLayout<SIMD3<Float>>.stride
            if stride == 0 {
                return meshopt_simplify(
                    &simplified, source.indices, source.indices.count, positions, vertexCount, positionStride,
                    targetIndexCount, maxError, flags, &error)
            }
            return meshopt_simplifyWithAttributes(
                &simplified, source.indices, source.indices.count, positions, vertexCount, positionStride,
                attributes, stride * MemoryLayout<Float>.stride, weights, stride, nil,
                targetIndexCount, maxError, flags, &error)
        }
        simplified.removeSubrange(indexCount...)

        var cacheOrdered = [UInt32](repeating: 0, count: indexCount)
        meshopt_optimizeVertexCache(&cacheOrdered, simplified, indexCount, vertexCount)
        return Result(mesh: compacted(source, indices: cacheOrdered), relativeError: error)
    }

    /// Merges vertices whose position, normal and UV are bit-identical and drops vertices no
    /// triangle uses. Vertices are renumbered in order of first use.
    public static func welded(_ mesh: TriangleMesh) -> TriangleMesh {
        guard !mesh.indices.isEmpty else { return mesh }
        var remap = [UInt32](repeating: 0, count: mesh.vertexCount)
        let uniqueCount = withBytes(mesh.normals) { normals in
            withBytes(mesh.uvs) { uvs in
                mesh.positions.withUnsafeBytes { positions in
                    let vector3 = MemoryLayout<SIMD3<Float>>.stride
                    var streams = [meshopt_Stream(data: positions.baseAddress, size: 12, stride: vector3)]
                    if let normals { streams.append(meshopt_Stream(data: normals, size: 12, stride: vector3)) }
                    if let uvs { streams.append(meshopt_Stream(data: uvs, size: 8, stride: MemoryLayout<SIMD2<Float>>.stride)) }
                    return meshopt_generateVertexRemapMulti(
                        &remap, mesh.indices, mesh.indices.count, mesh.vertexCount, streams, streams.count)
                }
            }
        }
        return TriangleMesh(
            unchecked: gather(mesh.positions, remap: remap, count: uniqueCount),
            indices: mesh.indices.map { remap[Int($0)] },
            normals: mesh.normals.map { gather($0, remap: remap, count: uniqueCount) },
            uvs: mesh.uvs.map { gather($0, remap: remap, count: uniqueCount) },
            material: mesh.material)
    }

    /// Keeps about `targetPoints` points spread over the cloud (and its colours, when present).
    public static func simplify(_ cloud: PointCloud, targetPoints: Int) -> PointCloud {
        guard targetPoints < cloud.count else { return cloud }
        guard targetPoints > 0 else { return PointCloud(unchecked: [], colors: cloud.colors.map { _ in [] }, normals: cloud.normals.map { _ in [] }) }
        let colors: [Float]? = cloud.colors?.flatMap { [Float($0.x) / 255, Float($0.y) / 255, Float($0.z) / 255] }
        var kept = [UInt32](repeating: 0, count: targetPoints)
        let count = cloud.positions.withUnsafeBytes { positionBytes in
            let positions = positionBytes.baseAddress!.assumingMemoryBound(to: Float.self)
            return withBytes(colors) { colorBytes in
                meshopt_simplifyPoints(
                    &kept, positions, cloud.count, MemoryLayout<SIMD3<Float>>.stride,
                    colorBytes?.assumingMemoryBound(to: Float.self), 3 * MemoryLayout<Float>.stride, 1, targetPoints)
            }
        }
        let indices = kept.prefix(count).map(Int.init)
        return PointCloud(
            unchecked: indices.map { cloud.positions[$0] },
            colors: cloud.colors.map { colors in indices.map { colors[$0] } },
            normals: cloud.normals.map { normals in indices.map { normals[$0] } })
    }

    /// meshoptimizer's suggested UV weight: the reciprocal of the average UV-space triangle size,
    /// so a UV change of one triangle's width weighs like moving a vertex by one triangle's width.
    static func automaticUVWeight(_ uvs: [SIMD2<Float>], indices: [UInt32]) -> Float {
        guard !indices.isEmpty else { return 0 }
        var area: Double = 0
        for triangle in stride(from: 0, to: indices.count, by: 3) {
            let a = uvs[Int(indices[triangle])], b = uvs[Int(indices[triangle + 1])], c = uvs[Int(indices[triangle + 2])]
            let u = b - a, v = c - a
            area += Double(abs(u.x * v.y - u.y * v.x)) / 2
        }
        let average = area / Double(indices.count / 3)
        guard average > 0 else { return 0 }
        return Float(min(1000, 1 / average.squareRoot()))
    }

    /// Reorders vertices by first use in `indices` and drops the unused ones.
    private static func compacted(_ mesh: TriangleMesh, indices: [UInt32]) -> TriangleMesh {
        var remap = [UInt32](repeating: 0, count: mesh.vertexCount)
        let count = meshopt_optimizeVertexFetchRemap(&remap, indices, indices.count, mesh.vertexCount)
        return TriangleMesh(
            unchecked: gather(mesh.positions, remap: remap, count: count),
            indices: indices.map { remap[Int($0)] },
            normals: mesh.normals.map { gather($0, remap: remap, count: count) },
            uvs: mesh.uvs.map { gather($0, remap: remap, count: count) },
            material: mesh.material)
    }

    /// `result[remap[i]] = values[i]` for every used `i` (unused vertices map to `UInt32.max`).
    private static func gather<T>(_ values: [T], remap: [UInt32], count: Int) -> [T] {
        guard count > 0 else { return [] }
        var result = [T](repeating: values[0], count: count)
        for (old, new) in remap.enumerated() where new != UInt32.max {
            result[Int(new)] = values[old]
        }
        return result
    }

    private static func withBytes<T, R>(_ array: [T]?, _ body: (UnsafeRawPointer?) -> R) -> R {
        guard let array else { return body(nil) }
        return array.withUnsafeBytes { body($0.baseAddress) }
    }
}
