/// What a slicer needs to know about a mesh: is it closed, does every edge join exactly two
/// triangles that run it in opposite directions, does it enclose a positive volume.
///
/// Topology is judged on **welded positions**, not on the mesh's vertices: a textured scan stores
/// a vertex once per side of every UV seam, so its render vertices make every seam look like a cut.
/// `MeshTopology.check` welds positions closer than `weldTolerance` first, then counts.
public struct MeshTopologyReport: Equatable, Sendable {
    /// Triangles with three distinct welded corners (the ones the counts below are about).
    public var triangleCount = 0
    /// Welded positions those triangles use.
    public var vertexCount = 0
    /// Edges only one triangle has: the rims of holes and open cuts.
    public var boundaryEdges = 0
    /// Closed rims plus open chains of boundary edges: what the export sheet calls holes.
    public var boundaryLoops = 0
    /// Edges shared by more than two triangles.
    public var nonManifoldEdges = 0
    /// Edges two triangles share running it the same way: one of them faces the wrong way.
    public var inconsistentEdges = 0
    /// Triangles whose corners weld into fewer than three positions, or that have no area.
    public var degenerateTriangles = 0
    /// Triangles over the same three positions as another one.
    public var duplicateTriangles = 0
    /// Enclosed volume in the mesh's units cubed: positive when the triangles face outwards
    /// (counter-clockwise seen from outside). Meaningful only for a closed mesh.
    public var signedVolume: Double = 0

    public init() {}

    /// No boundary and no non-manifold edge: a slicer can tell inside from outside.
    public var isClosed: Bool { boundaryEdges == 0 && nonManifoldEdges == 0 }
    /// Closed, consistently wound and facing outwards.
    public var isPrintable: Bool { isClosed && inconsistentEdges == 0 && duplicateTriangles == 0 && signedVolume > 0 }
}

public enum MeshTopology {
    /// Welds positions within `weldTolerance` (default: `weldTolerance(for:)`) and counts. Linear
    /// in the mesh's size, hash-table and bucket based: about a second for 2 M triangles on a phone.
    public static func check(_ mesh: TriangleMesh, weldTolerance: Float? = nil) -> MeshTopologyReport {
        guard mesh.triangleCount > 0 else { return MeshTopologyReport() }
        let weld = PositionWeld(mesh.positions, tolerance: weldTolerance ?? self.weldTolerance(for: mesh.bounds))
        let corners = mesh.indices.map { weld.map[Int($0)] }
        return report(corners: corners, positions: weld.positions)
    }

    /// One millionth of the bounding box's diagonal (0.3 µm for a 30 cm object, 10 µm for a room),
    /// and never below a few float steps of the largest coordinate: copies of a vertex (UV seams,
    /// text round trips) merge, distinct vertices of a fine scan stay apart.
    public static func weldTolerance(for bounds: BoundingBox?) -> Float {
        guard let bounds else { return 0 }
        let diagonal = vectorLength(bounds.size)
        let largest = max(vectorLength(bounds.min), vectorLength(bounds.max))
        return max(diagonal * 1e-6, largest.ulp * 4)
    }

    /// The counts for welded `corners` (three per triangle) over `positions`.
    static func report(corners: [UInt32], positions: [SIMD3<Float>]) -> MeshTopologyReport {
        analysis(corners: corners, positions: positions).report
    }

    /// The counts and the boundary loops they came from.
    static func analysis(corners: [UInt32], positions: [SIMD3<Float>]) -> (report: MeshTopologyReport, walk: BoundaryWalk) {
        var report = MeshTopologyReport()
        let triangleCount = corners.count / 3
        let collapsed = collapsedTriangles(corners)
        let bounds = BoundingBox(enclosing: positions)
        let zeroArea = zeroAreaLimit(bounds)
        let origin = bounds.map { SIMD3<Double>($0.center) } ?? .zero
        var used = [Bool](repeating: false, count: positions.count)
        var volume = 0.0
        for t in 0..<triangleCount {
            if collapsed[t] {
                report.degenerateTriangles += 1
                continue
            }
            report.triangleCount += 1
            let a = corners[t * 3], b = corners[t * 3 + 1], c = corners[t * 3 + 2]
            used[Int(a)] = true
            used[Int(b)] = true
            used[Int(c)] = true
            let pa = positions[Int(a)], pb = positions[Int(b)], pc = positions[Int(c)]
            if vectorLength(vectorCross(pb - pa, pc - pa)) <= zeroArea { report.degenerateTriangles += 1 }
            volume += tetrahedronVolume(SIMD3<Double>(pa) - origin, SIMD3<Double>(pb) - origin, SIMD3<Double>(pc) - origin)
        }
        report.signedVolume = volume
        report.vertexCount = used.reduce(0) { $0 + ($1 ? 1 : 0) }
        report.duplicateTriangles = TriangleDuplicates(corners: corners, vertexCount: positions.count, skip: collapsed).duplicates
        let edges = EdgeTable(corners: corners, vertexCount: positions.count, skip: collapsed)
        report.boundaryEdges = edges.boundaryEdges
        report.nonManifoldEdges = edges.nonManifoldEdges
        report.inconsistentEdges = edges.inconsistentEdges
        let walk = BoundaryWalk(corners: corners, twin: edges.twin, vertexCount: positions.count)
        report.boundaryLoops = walk.loops.count + walk.openChains
        return (report, walk)
    }

    /// Triangles whose three corners are not distinct.
    static func collapsedTriangles(_ corners: [UInt32]) -> [Bool] {
        (0..<corners.count / 3).map { t in
            let a = corners[t * 3], b = corners[t * 3 + 1], c = corners[t * 3 + 2]
            return a == b || b == c || a == c
        }
    }

    /// Twice the area below which a triangle counts as having none.
    static func zeroAreaLimit(_ bounds: BoundingBox?) -> Float {
        guard let bounds else { return 0 }
        let diagonal = vectorLength(bounds.size)
        return diagonal * diagonal * 1e-12
    }

    /// The signed volume of the tetrahedron (origin, a, b, c).
    @inline(__always)
    static func tetrahedronVolume(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ c: SIMD3<Double>) -> Double {
        let cross = SIMD3(b.y * c.z - b.z * c.y, b.z * c.x - b.x * c.z, b.x * c.y - b.y * c.x)
        return (a * cross).sum() / 6
    }
}

// MARK: - Welding

/// Positions merged within a tolerance: a hash grid of cells 16 tolerances wide, so a position
/// only looks into a neighbouring cell when it lies within the tolerance of that cell's face.
struct PositionWeld {
    /// One per welded vertex, in order of first appearance.
    var positions: [SIMD3<Float>] = []
    /// Per input position, its welded vertex.
    var map: [UInt32] = []

    init(_ points: [SIMD3<Float>], tolerance: Float) {
        guard let bounds = BoundingBox(enclosing: points) else { return }
        let extent = max(bounds.size.x, max(bounds.size.y, bounds.size.z))
        let tolerance = max(0, tolerance)
        // Cells per axis stay below 2^21, so a cell packs into 63 bits.
        let cell = max(tolerance * 16, extent / Float(1 << 20), Float.leastNormalMagnitude)
        let reach = tolerance / cell
        let squared = tolerance * tolerance
        var table = CellTable(capacity: points.count)
        var chain: [Int32] = []
        chain.reserveCapacity(points.count)
        positions.reserveCapacity(points.count)
        map = [UInt32](repeating: 0, count: points.count)

        for (index, point) in points.enumerated() {
            let scaled = (point - bounds.min) / cell
            let cx = Int(scaled.x), cy = Int(scaled.y), cz = Int(scaled.z)
            let fraction = scaled - SIMD3(Float(cx), Float(cy), Float(cz))
            var found: Int32 = -1
            // The own cell first, then the neighbours within reach on each axis.
            let xs = Self.offsets(fraction.x, reach), ys = Self.offsets(fraction.y, reach), zs = Self.offsets(fraction.z, reach)
            search: for dx in xs.lower...xs.upper {
                for dy in ys.lower...ys.upper {
                    for dz in zs.lower...zs.upper {
                        let x = cx + dx, y = cy + dy, z = cz + dz
                        guard x >= 0, y >= 0, z >= 0 else { continue }
                        let slot = table.find(Self.key(x, y, z))
                        guard slot >= 0 else { continue }
                        var candidate = table.heads[slot]
                        while candidate >= 0 {
                            let delta = positions[Int(candidate)] - point
                            if (delta * delta).sum() <= squared {
                                found = candidate
                                break search
                            }
                            candidate = chain[Int(candidate)]
                        }
                    }
                }
            }
            if found < 0 {
                found = Int32(positions.count)
                positions.append(point)
                let slot = table.insert(Self.key(cx, cy, cz))
                chain.append(table.heads[slot])
                table.heads[slot] = found
            }
            map[index] = UInt32(found)
        }
    }

    @inline(__always)
    static func key(_ x: Int, _ y: Int, _ z: Int) -> UInt64 {
        (UInt64(x) | UInt64(y) << 21 | UInt64(z) << 42) &+ 1
    }

    @inline(__always)
    static func offsets(_ fraction: Float, _ reach: Float) -> (lower: Int, upper: Int) {
        (fraction < reach ? -1 : 0, 1 - fraction < reach ? 1 : 0)
    }
}

/// Open addressing on non-zero 64-bit keys (linear probing), a payload per slot.
struct CellTable {
    var keys: [UInt64]
    var heads: [Int32]
    let mask: Int
    let shift: UInt64

    init(capacity: Int) {
        var size = 16
        var bits: UInt64 = 4
        while size < capacity * 2 {
            size <<= 1
            bits += 1
        }
        keys = [UInt64](repeating: 0, count: size)
        heads = [Int32](repeating: -1, count: size)
        mask = size - 1
        shift = 64 - bits
    }

    @inline(__always)
    func slot(_ key: UInt64) -> Int { Int(truncatingIfNeeded: (key &* 0x9E37_79B9_7F4A_7C15) >> shift) }

    func find(_ key: UInt64) -> Int {
        var slot = slot(key)
        while true {
            let stored = keys[slot]
            if stored == key { return slot }
            if stored == 0 { return -1 }
            slot = (slot + 1) & mask
        }
    }

    mutating func insert(_ key: UInt64) -> Int {
        var slot = slot(key)
        while true {
            let stored = keys[slot]
            if stored == key { return slot }
            if stored == 0 {
                keys[slot] = key
                return slot
            }
            slot = (slot + 1) & mask
        }
    }
}

// MARK: - Edges

/// Every undirected edge and its triangles, without hashing: half-edges are bucketed by their lower
/// vertex (a counting sort), and each small bucket is sorted by the upper vertex.
///
/// Half-edge `3t + k` runs from corner k to corner k + 1 of triangle t.
struct EdgeTable {
    /// The other half-edge of a two-triangle edge; `boundary`, `nonManifold` or `skipped` otherwise.
    var twin: [Int32]
    /// Bucket of each lower vertex: `entries[starts[v]..<starts[v + 1]]`, each `upper << 32 | halfEdge`.
    var starts: [Int32]
    var entries: [UInt64]
    var boundaryEdges = 0
    var nonManifoldEdges = 0
    var inconsistentEdges = 0

    static let boundary: Int32 = -1
    static let nonManifold: Int32 = -2
    static let skipped: Int32 = -3

    init(corners: [UInt32], vertexCount: Int, skip: [Bool]? = nil) {
        let halfEdges = corners.count
        twin = [Int32](repeating: Self.skipped, count: halfEdges)
        var counts = [Int32](repeating: 0, count: vertexCount + 1)
        for h in 0..<halfEdges {
            if let skip, skip[h / 3] { continue }
            let a = corners[h], b = corners[Self.next(h)]
            counts[Int(min(a, b)) + 1] += 1
        }
        for v in 0..<vertexCount { counts[v + 1] += counts[v] }
        starts = counts
        var fill = counts
        entries = [UInt64](repeating: 0, count: Int(counts[vertexCount]))
        for h in 0..<halfEdges {
            if let skip, skip[h / 3] { continue }
            let a = corners[h], b = corners[Self.next(h)]
            let lower = Int(min(a, b))
            entries[Int(fill[lower])] = UInt64(max(a, b)) << 32 | UInt64(h)
            fill[lower] += 1
        }
        sortBuckets(starts: starts, &entries)

        for v in 0..<vertexCount {
            var k = Int(starts[v])
            let high = Int(starts[v + 1])
            while k < high {
                let upper = entries[k] >> 32
                var end = k + 1
                while end < high, entries[end] >> 32 == upper { end += 1 }
                let uses = end - k
                if uses == 1 {
                    twin[Int(entries[k] & 0xFFFF_FFFF)] = Self.boundary
                    boundaryEdges += 1
                } else if uses == 2 {
                    let h0 = Int(entries[k] & 0xFFFF_FFFF), h1 = Int(entries[k + 1] & 0xFFFF_FFFF)
                    twin[h0] = Int32(h1)
                    twin[h1] = Int32(h0)
                    if corners[h0] == corners[h1] { inconsistentEdges += 1 }
                } else {
                    for e in k..<end { twin[Int(entries[e] & 0xFFFF_FFFF)] = Self.nonManifold }
                    nonManifoldEdges += 1
                }
                k = end
            }
        }
    }

    @inline(__always) static func next(_ h: Int) -> Int { h % 3 == 2 ? h - 2 : h + 1 }

    /// An edge joins `a` and `b` (either direction).
    func exists(_ a: UInt32, _ b: UInt32) -> Bool {
        let lower = Int(min(a, b)), upper = UInt64(max(a, b))
        guard lower + 1 < starts.count else { return false }
        for k in Int(starts[lower])..<Int(starts[lower + 1]) where entries[k] >> 32 == upper { return true }
        return false
    }
}

/// Sorts each bucket `starts[b]..<starts[b + 1]` of `values`: insertion sort for the usual handful,
/// the standard sort for the rare crowded vertex (a fan's centre).
func sortBuckets(starts: [Int32], _ values: inout [UInt64]) {
    for b in 0..<(starts.count - 1) {
        let low = Int(starts[b]), high = Int(starts[b + 1])
        let count = high - low
        if count < 2 { continue }
        if count <= 24 {
            for i in (low + 1)..<high {
                let value = values[i]
                var j = i - 1
                while j >= low, values[j] > value {
                    values[j + 1] = values[j]
                    j -= 1
                }
                values[j + 1] = value
            }
        } else {
            values[low..<high].sort()
        }
    }
}

// MARK: - Duplicates

/// Triangles over the same three corners, found per lowest corner (no hashing).
struct TriangleDuplicates {
    /// Triangles beyond the first of each set of identical ones.
    var duplicates = 0
    /// Triangles to drop: of a set, all but one facing the majority's way; a pair facing opposite
    /// ways (a zero-thickness fin) both.
    var drop: [Bool]

    init(corners: [UInt32], vertexCount: Int, skip: [Bool]? = nil) {
        let triangleCount = corners.count / 3
        drop = [Bool](repeating: false, count: triangleCount)
        var counts = [Int32](repeating: 0, count: vertexCount + 1)
        func rotated(_ t: Int) -> (low: UInt32, x: UInt32, y: UInt32) {
            let a = corners[t * 3], b = corners[t * 3 + 1], c = corners[t * 3 + 2]
            if a < b, a < c { return (a, b, c) }
            if b < c { return (b, c, a) }
            return (c, a, b)
        }
        for t in 0..<triangleCount {
            if let skip, skip[t] { continue }
            counts[Int(rotated(t).low) + 1] += 1
        }
        for v in 0..<vertexCount { counts[v + 1] += counts[v] }
        var fill = counts
        // Per entry: the other two corners as the key (smaller first) and, alongside, the triangle,
        // complemented when its corners run the other way round.
        var keys = [UInt64](repeating: 0, count: Int(counts[vertexCount]))
        var triangles = [Int32](repeating: 0, count: keys.count)
        for t in 0..<triangleCount {
            if let skip, skip[t] { continue }
            let (low, x, y) = rotated(t)
            let slot = Int(fill[Int(low)])
            keys[slot] = UInt64(min(x, y)) << 32 | UInt64(max(x, y))
            triangles[slot] = x < y ? Int32(t) : ~Int32(t)
            fill[Int(low)] += 1
        }
        var found = 0
        var dropped = [Bool](repeating: false, count: triangleCount)
        /// One set of identical triangles (each `t`, or `~t` when it faces the other way).
        func settle(_ set: [Int32]) {
            let forward = set.filter { $0 >= 0 }.map(Int.init)
            let backward = set.filter { $0 < 0 }.map { Int(~$0) }
            found += set.count - 1
            if forward.count == backward.count {
                for t in forward + backward { dropped[t] = true }
            } else {
                let (keep, other) = forward.count > backward.count ? (forward, backward) : (backward, forward)
                for t in keep.dropFirst() { dropped[t] = true }
                for t in other { dropped[t] = true }
            }
        }
        for b in 0..<vertexCount {
            let low = Int(counts[b]), high = Int(counts[b + 1])
            guard high - low >= 2 else { continue }
            if high - low > 16 {
                // A crowded corner (a fan's centre): sort it, then equal keys are neighbours.
                let order = (low..<high).sorted { keys[$0] < keys[$1] }
                var i = 0
                while i < order.count {
                    var j = i + 1
                    while j < order.count, keys[order[j]] == keys[order[i]] { j += 1 }
                    if j - i > 1 { settle(order[i..<j].map { triangles[$0] }) }
                    i = j
                }
                continue
            }
            for i in low..<high {
                let key = keys[i]
                // Only the first of a set starts it; nothing is allocated unless a copy turns up.
                var first = true
                for j in low..<i where keys[j] == key {
                    first = false
                    break
                }
                guard first else { continue }
                var set: [Int32]?
                for j in (i + 1)..<high where keys[j] == key {
                    if set == nil { set = [triangles[i]] }
                    set!.append(triangles[j])
                }
                if let set { settle(set) }
            }
        }
        duplicates = found
        drop = dropped

    }
}

// MARK: - Boundary loops

/// The boundary edges walked into loops with the surface on their left (each edge in its
/// triangle's direction). A rim through one vertex twice (two holes touching at a corner) is split
/// there into two loops. A chain that ends (a boundary whose triangles disagree about direction) is
/// counted, not returned.
struct BoundaryWalk {
    /// Welded vertices of each closed loop: edge i runs from `loop[i]` to `loop[i + 1]`.
    var loops: [[UInt32]] = []
    var openChains = 0

    init(corners: [UInt32], twin: [Int32], vertexCount: Int) {
        var counts = [Int32](repeating: 0, count: vertexCount + 1)
        var any = false
        for h in 0..<corners.count where twin[h] == EdgeTable.boundary {
            counts[Int(corners[h]) + 1] += 1
            any = true
        }
        guard any else { return }
        for v in 0..<vertexCount { counts[v + 1] += counts[v] }
        var fill = counts
        var outgoing = [Int32](repeating: 0, count: Int(counts[vertexCount]))
        for h in 0..<corners.count where twin[h] == EdgeTable.boundary {
            outgoing[Int(fill[Int(corners[h])])] = Int32(h)
            fill[Int(corners[h])] += 1
        }
        // `fill[v]` now marks the end of v's list; `taken[v]` how many of them are used.
        var taken = [Int32](repeating: 0, count: vertexCount)
        var position = [Int32](repeating: -1, count: vertexCount)

        func take(_ v: UInt32) -> Int? {
            let index = Int(v)
            let next = counts[index] + taken[index]
            guard next < counts[index + 1] else { return nil }
            taken[index] += 1
            return Int(outgoing[Int(next)])
        }

        for v in 0..<vertexCount {
            while let first = take(UInt32(v)) {
                var path: [UInt32] = [corners[first]]
                position[Int(corners[first])] = 0
                var end = corners[EdgeTable.next(first)]
                while true {
                    let seen = position[Int(end)]
                    if seen >= 0 {
                        // Closed: from `end` round to it again.
                        let loop = Array(path[Int(seen)...])
                        for vertex in loop { position[Int(vertex)] = -1 }
                        path.removeSubrange(Int(seen)...)
                        loops.append(loop)
                        if path.isEmpty { break }
                    }
                    guard let edge = take(end) else {
                        // A chain that stops: not a loop.
                        for vertex in path { position[Int(vertex)] = -1 }
                        openChains += 1
                        break
                    }
                    position[Int(end)] = Int32(path.count)
                    path.append(end)
                    end = corners[EdgeTable.next(edge)]
                }
            }
        }
    }
}
