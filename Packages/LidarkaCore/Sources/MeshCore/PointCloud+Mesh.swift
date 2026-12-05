extension PointCloud {
    /// The mesh's vertices as points (S20 «Хмара точок» from a mesh): positions deduplicated
    /// (bit-identical, so the copies a UV seam makes become one point), in order of first
    /// appearance. Normals, when the mesh has them, are the average of the copies' normals,
    /// renormalised. Colours, when the mesh has UVs and a `texture` is given, are sampled at each
    /// point's first copy's UV (`RGBAImage.color(atUV:)`).
    public init(vertices mesh: TriangleMesh, texture: RGBAImage?) {
        var pointOf: [SIMD3<UInt32>: Int] = [:]
        pointOf.reserveCapacity(mesh.vertexCount)
        var positions: [SIMD3<Float>] = []
        var firstVertex: [Int] = []
        var normalSums: [SIMD3<Float>]? = mesh.normals == nil ? nil : []
        for (vertex, position) in mesh.positions.enumerated() {
            let canonical = position + SIMD3<Float>.zero  // −0 → +0
            let key = SIMD3(canonical.x.bitPattern, canonical.y.bitPattern, canonical.z.bitPattern)
            if let point = pointOf[key] {
                if let normals = mesh.normals { normalSums?[point] += normals[vertex] }
            } else {
                pointOf[key] = positions.count
                positions.append(position)
                firstVertex.append(vertex)
                if let normals = mesh.normals { normalSums?.append(normals[vertex]) }
            }
        }
        let normals = normalSums.map { sums in
            sums.enumerated().map { point, sum -> SIMD3<Float> in
                let length = vectorLength(sum)
                // Opposite copies cancel out: fall back to the first copy's normal.
                return length > 1e-6 && length.isFinite ? sum / length : mesh.normals![firstVertex[point]]
            }
        }
        var colors: [SIMD3<UInt8>]?
        if let texture, let uvs = mesh.uvs {
            colors = firstVertex.map { texture.color(atUV: uvs[$0]) }
        }
        self.init(unchecked: positions, colors: colors, normals: normals)
    }
}
