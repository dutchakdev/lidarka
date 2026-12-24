/// A plane, `dot(normal, p) == distance`, with a unit normal. The positive side (where the normal
/// points) is the side a cut keeps.
public struct Plane: Equatable, Sendable, Codable {
    /// Unit length (the initialisers normalise it).
    public var normal: SIMD3<Float>
    /// Signed distance of the plane from the origin along `normal`.
    public var distance: Float

    /// A non-unit `normal` is normalised and `distance` scaled with it, so the plane stays the
    /// same set of points. A zero normal is kept as it is (every point is then on one side).
    public init(normal: SIMD3<Float>, distance: Float) {
        let length = vectorLength(normal)
        if length > 0, length.isFinite {
            self.normal = normal / length
            self.distance = distance / length
        } else {
            self.normal = normal
            self.distance = distance
        }
    }

    /// The plane through `point` facing `normal`.
    public init(normal: SIMD3<Float>, point: SIMD3<Float>) {
        let length = vectorLength(normal)
        let unit = length > 0 && length.isFinite ? normal / length : normal
        self.normal = unit
        self.distance = vectorDot(unit, point)
    }

    /// Positive on the normal's side, in the mesh's units (meters).
    public func signedDistance(_ p: SIMD3<Float>) -> Float {
        vectorDot(normal, p) - distance
    }

    var isFinite: Bool {
        normal.x.isFinite && normal.y.isFinite && normal.z.isFinite && distance.isFinite
    }
}

// MARK: - Geometry operations (S17)

extension TriangleMesh {
    /// Keeps the part on the normal's side (`signedDistance >= 0`). Triangles crossing the plane
    /// are clipped; the new vertices interpolate normals (renormalised) and UVs, and are shared
    /// between the triangles on both sides of a cut edge (one vertex per cut edge), so a welded
    /// mesh stays welded. Copies of a vertex (UV seams) produce bit-identical cut vertices; a
    /// vertex exactly on the plane is kept as the cut. The cut is left open (no cap). The material is kept. Vertices no triangle uses any more are dropped;
    /// the result can be empty (0 triangles). Nothing to cut returns the mesh unchanged.
    public func clipped(keeping plane: Plane) -> TriangleMesh {
        guard plane.isFinite else { return self }
        let distances = positions.map(plane.signedDistance)
        if distances.allSatisfy({ $0 >= 0 }) { return self }

        var builder = ClipBuilder(source: self, distances: distances)
        for triangle in 0..<triangleCount {
            let corners = [indices[triangle * 3], indices[triangle * 3 + 1], indices[triangle * 3 + 2]]
            let inside = corners.map { distances[Int($0)] >= 0 }
            switch inside.filter({ $0 }).count {
            case 3:
                builder.emit(builder.original(corners[0]), builder.original(corners[1]), builder.original(corners[2]))
            case 0:
                continue
            default:
                // Sutherland–Hodgman over the three edges: the polygon keeps the winding.
                var polygon: [UInt32] = []
                func add(_ vertex: UInt32) {
                    if polygon.last != vertex { polygon.append(vertex) }
                }
                for corner in 0..<3 {
                    let next = (corner + 1) % 3
                    if inside[corner] { add(builder.original(corners[corner])) }
                    if inside[corner] != inside[next] {
                        add(builder.cutVertex(corners[corner], corners[next]))
                    }
                }
                if polygon.count > 1, polygon.first == polygon.last { polygon.removeLast() }
                // A triangle that only touches the plane (at a vertex on it) leaves nothing.
                guard polygon.count >= 3 else {
                    builder.droppedVertices = true
                    continue
                }
                for fan in 1..<(polygon.count - 1) {
                    builder.emit(polygon[0], polygon[fan], polygon[fan + 1])
                }
            }
        }
        // Vertices on the plane that only such touching triangles used are dropped too.
        return builder.droppedVertices ? builder.mesh.compacted() : builder.mesh
    }

    /// Keeps what is inside an axis-aligned box: the mesh clipped by its six planes. An inverted
    /// box (min above max on an axis) keeps nothing.
    public func cropped(to box: BoundingBox) -> TriangleMesh {
        var mesh = self
        for axis in 0..<3 {
            var normal = SIMD3<Float>.zero
            normal[axis] = 1
            mesh = mesh.clipped(keeping: Plane(normal: normal, distance: box.min[axis]))
            mesh = mesh.clipped(keeping: Plane(normal: -normal, distance: -box.max[axis]))
        }
        return mesh
    }

    /// Uniform scale about `pivot`. A negative factor mirrors through the pivot: the winding is
    /// reversed and the normals flipped so the surface still faces outwards. A non-finite factor
    /// returns the mesh unchanged.
    public func scaled(by factor: Float, about pivot: SIMD3<Float>) -> TriangleMesh {
        guard factor.isFinite, pivot.x.isFinite, pivot.y.isFinite, pivot.z.isFinite else { return self }
        let moved = positions.map { pivot + ($0 - pivot) * factor }
        guard factor < 0 else {
            return TriangleMesh(unchecked: moved, indices: indices, normals: normals, uvs: uvs, material: material)
        }
        var flipped = indices
        for triangle in stride(from: 0, to: flipped.count, by: 3) {
            flipped.swapAt(triangle + 1, triangle + 2)
        }
        return TriangleMesh(unchecked: moved, indices: flipped, normals: normals?.map { -$0 }, uvs: uvs, material: material)
    }

    /// Moves every vertex by `offset`. A non-finite offset returns the mesh unchanged.
    public func translated(by offset: SIMD3<Float>) -> TriangleMesh {
        guard offset.x.isFinite, offset.y.isFinite, offset.z.isFinite else { return self }
        return TriangleMesh(unchecked: positions.map { $0 + offset }, indices: indices, normals: normals, uvs: uvs, material: material)
    }

    /// Area-weighted smooth vertex normals, replacing any there were. Vertices at the same position
    /// (the copies a UV seam makes) share one normal, so seams don't show in the shading. A vertex
    /// no triangle with an area touches gets +Y.
    public func withComputedNormals() -> TriangleMesh {
        var groupOf = [Int](repeating: 0, count: vertexCount)
        var groups: [SIMD3<UInt32>: Int] = [:]
        groups.reserveCapacity(vertexCount)
        for (index, position) in positions.enumerated() {
            let canonical = position + SIMD3<Float>.zero  // −0 → +0
            let key = SIMD3(canonical.x.bitPattern, canonical.y.bitPattern, canonical.z.bitPattern)
            if let group = groups[key] {
                groupOf[index] = group
            } else {
                groupOf[index] = groups.count
                groups[key] = groups.count
            }
        }
        var sums = [SIMD3<Float>](repeating: .zero, count: groups.count)
        for triangle in 0..<triangleCount {
            let a = Int(indices[triangle * 3]), b = Int(indices[triangle * 3 + 1]), c = Int(indices[triangle * 3 + 2])
            // The cross product's length is twice the area: the weighting comes for free.
            let weighted = vectorCross(positions[b] - positions[a], positions[c] - positions[a])
            sums[groupOf[a]] += weighted
            sums[groupOf[b]] += weighted
            sums[groupOf[c]] += weighted
        }
        let unit = sums.map { sum -> SIMD3<Float> in
            let length = vectorLength(sum)
            return length > 0 && length.isFinite ? sum / length : SIMD3(0, 1, 0)
        }
        return TriangleMesh(
            unchecked: positions, indices: indices, normals: groupOf.map { unit[$0] }, uvs: uvs, material: material)
    }

    /// Drops the vertices no triangle uses; the rest are renumbered in order of first use.
    public func compacted() -> TriangleMesh {
        var remap = [UInt32](repeating: .max, count: vertexCount)
        var order: [Int] = []
        order.reserveCapacity(vertexCount)
        let newIndices = indices.map { index -> UInt32 in
            if remap[Int(index)] == .max {
                remap[Int(index)] = UInt32(order.count)
                order.append(Int(index))
            }
            return remap[Int(index)]
        }
        return TriangleMesh(
            unchecked: order.map { positions[$0] }, indices: newIndices,
            normals: normals.map { normals in order.map { normals[$0] } },
            uvs: uvs.map { uvs in order.map { uvs[$0] } },
            material: material)
    }
}

/// Collects the clipped mesh: original vertices on first use, cut vertices once per cut edge.
private struct ClipBuilder {
    let source: TriangleMesh
    let distances: [Float]
    var remap: [UInt32]
    var cuts: [UInt64: UInt32] = [:]
    var positions: [SIMD3<Float>] = []
    var normals: [SIMD3<Float>]?
    var uvs: [SIMD2<Float>]?
    var indices: [UInt32] = []
    /// Set when a clipped polygon had no area: its vertices may be unused.
    var droppedVertices = false

    init(source: TriangleMesh, distances: [Float]) {
        self.source = source
        self.distances = distances
        remap = [UInt32](repeating: .max, count: source.vertexCount)
        normals = source.normals == nil ? nil : []
        uvs = source.uvs == nil ? nil : []
    }

    var mesh: TriangleMesh {
        TriangleMesh(unchecked: positions, indices: indices, normals: normals, uvs: uvs, material: source.material)
    }

    mutating func emit(_ a: UInt32, _ b: UInt32, _ c: UInt32) {
        indices += [a, b, c]
    }

    /// A kept vertex of the source, renumbered.
    mutating func original(_ vertex: UInt32) -> UInt32 {
        let index = Int(vertex)
        if remap[index] == .max {
            remap[index] = UInt32(positions.count)
            positions.append(source.positions[index])
            if let sourceNormals = source.normals { normals?.append(sourceNormals[index]) }
            if let sourceUVs = source.uvs { uvs?.append(sourceUVs[index]) }
        }
        return remap[index]
    }

    /// The vertex where the plane cuts the edge between `a` and `b` (one inside, one outside).
    mutating func cutVertex(_ a: UInt32, _ b: UInt32) -> UInt32 {
        let key = UInt64(min(a, b)) << 32 | UInt64(max(a, b))
        if let vertex = cuts[key] { return vertex }
        // Always interpolate from the inside end: copies of an edge give bit-identical results.
        let (inside, outside) = distances[Int(a)] >= 0 ? (Int(a), Int(b)) : (Int(b), Int(a))
        let near = distances[inside], far = distances[outside]
        // A vertex on the plane is the cut itself: reuse it rather than add a copy (no slivers).
        if near == 0 {
            let vertex = original(UInt32(inside))
            cuts[key] = vertex
            return vertex
        }
        let t = near / (near - far)  // near > 0 > far: t in (0, 1)
        positions.append(source.positions[inside] + (source.positions[outside] - source.positions[inside]) * t)
        if let sourceNormals = source.normals {
            let mixed = sourceNormals[inside] + (sourceNormals[outside] - sourceNormals[inside]) * t
            let length = vectorLength(mixed)
            normals?.append(length > 1e-12 && length.isFinite ? mixed / length : sourceNormals[inside])
        }
        if let sourceUVs = source.uvs {
            uvs?.append(sourceUVs[inside] + (sourceUVs[outside] - sourceUVs[inside]) * t)
        }
        let vertex = UInt32(positions.count - 1)
        cuts[key] = vertex
        return vertex
    }
}

// MARK: - Edits and history

/// One non-destructive edit (S17), applied to the untouched source mesh in order. Codable for the
/// edit history and the manifest's notes.
public enum MeshEdit: Equatable, Sendable, Codable {
    /// Keep what is inside the box.
    case crop(BoundingBox)
    /// Keep the normal's side of the plane (the floor: a plane facing up, just above it).
    case cut(Plane)
    /// Uniform scale about the pivot (S17 «Масштаб»: one dimension set, the rest follow).
    case scale(factor: Float, pivot: SIMD3<Float>)
    /// Turned about the pivot (S17 «Вирівняти»: the floor made level, or a quarter turn).
    case rotate(Rotation, pivot: SIMD3<Float>)

    public func apply(to mesh: TriangleMesh) -> TriangleMesh {
        switch self {
        case .crop(let box): mesh.cropped(to: box)
        case .cut(let plane): mesh.clipped(keeping: plane)
        case .scale(let factor, let pivot): mesh.scaled(by: factor, about: pivot)
        case .rotate(let rotation, let pivot): mesh.rotated(by: rotation, about: pivot)
        }
    }

    /// The model gets another size or stands another way: a view of it has to frame it again.
    public var changesFraming: Bool {
        switch self {
        case .crop, .cut: false
        case .scale, .rotate: true
        }
    }
}

/// Undo and redo over edits: the source mesh is never changed, the result is the source with
/// `applied` replayed. A new edit after an undo drops the undone ones.
public struct EditHistory: Equatable, Sendable {
    /// Every edit made; the applied ones are `edits[0..<cursor]`.
    public private(set) var edits: [MeshEdit] = []
    public private(set) var cursor = 0

    public init() {}

    public var applied: ArraySlice<MeshEdit> { edits[..<cursor] }
    public var canUndo: Bool { cursor > 0 }
    public var canRedo: Bool { cursor < edits.count }
    /// Nothing applied: the result is the source.
    public var isEmpty: Bool { cursor == 0 }

    public mutating func push(_ edit: MeshEdit) {
        edits.removeSubrange(cursor...)
        edits.append(edit)
        cursor = edits.count
    }

    public mutating func undo() {
        if canUndo { cursor -= 1 }
    }

    public mutating func redo() {
        if canRedo { cursor += 1 }
    }

    /// All the applied scales together.
    public var scaleFactor: Float {
        applied.reduce(1) { product, edit in
            if case .scale(let factor, _) = edit { return product * factor }
            return product
        }
    }

    /// The person gave the model a real size.
    public var setsScale: Bool {
        applied.contains { if case .scale = $0 { true } else { false } }
    }

    public func apply(to source: TriangleMesh) -> TriangleMesh {
        applied.reduce(source) { mesh, edit in edit.apply(to: mesh) }
    }
}

// MARK: - Vector helpers (no `simd` module on Linux)

func vectorDot(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
    (a * b).sum()
}

func vectorCross(_ u: SIMD3<Float>, _ v: SIMD3<Float>) -> SIMD3<Float> {
    SIMD3(u.y * v.z - u.z * v.y, u.z * v.x - u.x * v.z, u.x * v.y - u.y * v.x)
}

func vectorLength(_ v: SIMD3<Float>) -> Float {
    (v * v).sum().squareRoot()
}
