/// Makes a scan printable (S20 «3D-друк»), on the export copy only: the saved model never changes.
///
/// 1. Positions are welded (`MeshTopology.weldTolerance`): seams and corner copies become one vertex.
/// 2. Triangles with a repeated corner and duplicate triangles go; triangles are turned so that
///    neighbours agree (per piece, the way most of its triangles already face).
/// 3. Boundary loops are closed without new vertices:
///    - **cuts** — loops lying exactly on a plane («Підлога», the crop box) get a flat cap; loops
///      on one plane are capped together, so a loop inside another becomes a hole in its cap;
///    - **crop corners** — a loop on two faces of the crop box gets a cap on each face, joined
///      along the faces' common line (more faces: one cap across them);
///    - **small holes** — up to `maxHolePerimeterShare` of the model's diagonal and `maxHoleEdges`
///      edges, by ear clipping in the hole's own plane, or the minimum-area triangulation when
///      that projection folds over;
///    - **an open bottom** — a near-flat, near-horizontal loop at the bottom of the model (a scan
///      lifted off the table) gets a flat cap, unless the mesh already has a sheet there (a table
///      left in the scan: a cap would only double it).
/// 4. Closed pieces facing inwards (negative volume) are turned outwards, unless they sit inside
///    another piece (a cavity faces inwards on purpose).
///
/// The result carries the geometry alone (positions and triangles): STL and 3MF hold nothing more.
/// Everything is linear in the mesh's size except the caps' ear clipping, which is about linear in
/// their rims thanks to a grid.
public enum PrintRepair {
    public struct Options: Equatable, Sendable {
        /// nil: `MeshTopology.weldTolerance(for:)`.
        public var weldTolerance: Float?
        /// Close cuts, crop corners and an open bottom with flat caps.
        public var capsCuts: Bool
        /// Fill holes up to the limits below.
        public var fillsSmallHoles: Bool
        /// A hole's rim may be at most this share of the bounding box's diagonal.
        public var maxHolePerimeterShare: Float
        /// …and have at most this many edges.
        public var maxHoleEdges: Int

        public init(
            weldTolerance: Float? = nil, capsCuts: Bool = true, fillsSmallHoles: Bool = true,
            maxHolePerimeterShare: Float = 0.15, maxHoleEdges: Int = 2000
        ) {
            self.weldTolerance = weldTolerance
            self.capsCuts = capsCuts
            self.fillsSmallHoles = fillsSmallHoles
            self.maxHolePerimeterShare = maxHolePerimeterShare
            self.maxHoleEdges = maxHoleEdges
        }
    }

    /// A hole left open.
    public struct Hole: Equatable, Sendable {
        public var edges: Int
        /// The rim's length, in the mesh's units.
        public var perimeter: Float
        /// Its lowest point is in the bottom tenth of the model (Y up): a floor cut would close it.
        public var atBottom: Bool
    }

    public struct Result: Sendable {
        /// Positions and triangles only, in the input's units and axes.
        public var mesh: TriangleMesh
        public var report: MeshTopologyReport
        /// Loops closed with a flat cap: cuts, crop corners, an open bottom.
        public var cappedLoops = 0
        /// Small holes filled.
        public var filledHoles = 0
        /// Triangles with a repeated corner and duplicates.
        public var removedTriangles = 0
        /// Triangles turned round to agree with their neighbours or to face outwards.
        public var flippedTriangles = 0
        /// Cap and fill triangles.
        public var addedTriangles = 0
        public var remainingHoles: [Hole] = []

        public var closedLoops: Int { cappedLoops + filledHoles }
    }

    /// Welds, cleans, orients and closes `mesh` (meters or any unit, Y up for «bottom»).
    public static func close(_ mesh: TriangleMesh, options: Options = Options()) -> Result {
        let geometry = TriangleMesh(unchecked: mesh.positions, indices: mesh.indices, normals: nil, uvs: nil, material: nil)
        guard mesh.triangleCount > 0, let bounds = mesh.bounds else {
            return Result(mesh: geometry, report: MeshTopology.check(geometry))
        }
        let weld = PositionWeld(mesh.positions, tolerance: options.weldTolerance ?? MeshTopology.weldTolerance(for: bounds))
        let positions = weld.positions
        let vertexCount = positions.count
        var result = Result(mesh: geometry, report: MeshTopologyReport())

        // 1. Collapsed and duplicate triangles.
        var corners: [UInt32] = []
        corners.reserveCapacity(mesh.indices.count)
        for t in 0..<mesh.triangleCount {
            let a = weld.map[Int(mesh.indices[t * 3])]
            let b = weld.map[Int(mesh.indices[t * 3 + 1])]
            let c = weld.map[Int(mesh.indices[t * 3 + 2])]
            if a == b || b == c || a == c {
                result.removedTriangles += 1
                continue
            }
            corners.append(a)
            corners.append(b)
            corners.append(c)
        }
        let duplicates = TriangleDuplicates(corners: corners, vertexCount: vertexCount)
        if duplicates.duplicates > 0 {
            var kept: [UInt32] = []
            kept.reserveCapacity(corners.count)
            for t in 0..<corners.count / 3 {
                if duplicates.drop[t] {
                    result.removedTriangles += 1
                } else {
                    kept += corners[t * 3..<t * 3 + 3]
                }
            }
            corners = kept
        }

        // 2. Neighbours agree.
        var edges = EdgeTable(corners: corners, vertexCount: vertexCount)
        if edges.inconsistentEdges > 0 {
            result.flippedTriangles += orientConsistently(&corners, twin: edges.twin)
            edges = EdgeTable(corners: corners, vertexCount: vertexCount)
        }

        // 3. Holes.
        if edges.boundaryEdges > 0, options.capsCuts || options.fillsSmallHoles {
            let walk = BoundaryWalk(corners: corners, twin: edges.twin, vertexCount: vertexCount)
            var filler = HoleFiller(positions: positions, corners: corners, edges: edges, bounds: bounds, options: options)
            filler.close(walk.loops)
            result.cappedLoops = filler.capped
            result.filledHoles = filler.filled
            result.addedTriangles = filler.added.count / 3
            if !filler.added.isEmpty {
                corners += filler.added
                edges = EdgeTable(corners: corners, vertexCount: vertexCount)
            }
        }

        // 4. Outwards.
        result.flippedTriangles += orientOutwards(&corners, twin: edges.twin, positions: positions)

        // The used positions, renumbered in order of first use.
        var remap = [UInt32](repeating: .max, count: vertexCount)
        var used: [SIMD3<Float>] = []
        used.reserveCapacity(vertexCount)
        for k in corners.indices {
            let vertex = Int(corners[k])
            if remap[vertex] == .max {
                remap[vertex] = UInt32(used.count)
                used.append(positions[vertex])
            }
            corners[k] = remap[vertex]
        }
        result.mesh = TriangleMesh(unchecked: used, indices: corners, normals: nil, uvs: nil, material: nil)
        let (report, walk) = MeshTopology.analysis(corners: corners, positions: used)
        result.report = report
        let height = Double(bounds.size.y)
        result.remainingHoles = walk.loops.map { loop in
            var perimeter = 0.0
            var lowest = Double.infinity
            for (k, vertex) in loop.enumerated() {
                let p = SIMD3<Double>(used[Int(vertex)]), q = SIMD3<Double>(used[Int(loop[(k + 1) % loop.count])])
                perimeter += length(q - p)
                lowest = min(lowest, p.y)
            }
            return Hole(edges: loop.count, perimeter: Float(perimeter), atBottom: lowest - Double(bounds.min.y) <= 0.1 * height)
        } + Array(repeating: Hole(edges: 0, perimeter: 0, atBottom: false), count: walk.openChains)
        return result
    }

    /// The model the print formats write for the detail slider's `targetTriangles`: `closed` as it
    /// is at full detail, else simplified and closed again (a collapse can open a seam). The counts
    /// add up, so the sheet's line tells everything done to the model.
    public static func prepared(_ closed: Result, targetTriangles: Int?, options: Options = Options()) -> Result {
        guard let targetTriangles, targetTriangles < closed.mesh.triangleCount else { return closed }
        let simplified = MeshSimplifier.simplify(closed.mesh, targetTriangles: max(1, targetTriangles)).mesh
        var result = close(simplified, options: options)
        result.cappedLoops += closed.cappedLoops
        result.filledHoles += closed.filledHoles
        result.removedTriangles += closed.removedTriangles
        result.flippedTriangles += closed.flippedTriangles
        result.addedTriangles += closed.addedTriangles
        return result
    }

    // MARK: - Orientation

    /// Turns triangles so that every two-triangle edge is run both ways: a walk over each piece,
    /// keeping the way most of its triangles already face. Returns how many were turned.
    static func orientConsistently(_ corners: inout [UInt32], twin: [Int32]) -> Int {
        let triangleCount = corners.count / 3
        var state = [Int8](repeating: -1, count: triangleCount)
        var stack: [Int32] = []
        var members: [Int32] = []
        var turned = 0
        for seed in 0..<triangleCount where state[seed] < 0 {
            state[seed] = 0
            stack.append(Int32(seed))
            members.removeAll(keepingCapacity: true)
            var flips = 0
            while let triangle = stack.popLast() {
                let t = Int(triangle)
                members.append(triangle)
                for k in 0..<3 {
                    let h = t * 3 + k
                    let other = twin[h]
                    guard other >= 0 else { continue }
                    let neighbour = Int(other) / 3
                    guard state[neighbour] < 0 else { continue }
                    // The same start corner means the same direction: one of the two must turn.
                    let want: Int8 = corners[Int(other)] == corners[h] ? 1 - state[t] : state[t]
                    state[neighbour] = want
                    flips += Int(want)
                    stack.append(Int32(neighbour))
                }
            }
            let invert: Int8 = flips * 2 > members.count ? 1 : 0
            for triangle in members where state[Int(triangle)] != invert {
                corners.swapAt(Int(triangle) * 3 + 1, Int(triangle) * 3 + 2)
                turned += 1
            }
        }
        return turned
    }

    /// Turns closed pieces with a negative volume outwards, except those inside another closed piece
    /// (by bounding box: a cavity's wall faces inwards on purpose). Returns the triangles turned.
    static func orientOutwards(_ corners: inout [UInt32], twin: [Int32], positions: [SIMD3<Float>]) -> Int {
        let triangleCount = corners.count / 3
        guard triangleCount > 0, let bounds = BoundingBox(enclosing: positions) else { return 0 }
        let origin = SIMD3<Double>(bounds.center)
        var piece = [Int32](repeating: -1, count: triangleCount)
        struct Piece {
            var triangles: [Int32] = []
            var open = false
            var volume = 0.0
            var low = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
            var high = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
        }
        var pieces: [Piece] = []
        var stack: [Int32] = []
        for seed in 0..<triangleCount where piece[seed] < 0 {
            let id = Int32(pieces.count)
            var current = Piece()
            piece[seed] = id
            stack.append(Int32(seed))
            while let triangle = stack.popLast() {
                let t = Int(triangle)
                current.triangles.append(triangle)
                let a = positions[Int(corners[t * 3])], b = positions[Int(corners[t * 3 + 1])], c = positions[Int(corners[t * 3 + 2])]
                current.volume += MeshTopology.tetrahedronVolume(
                    SIMD3<Double>(a) - origin, SIMD3<Double>(b) - origin, SIMD3<Double>(c) - origin)
                current.low = pointwiseMin(current.low, pointwiseMin(a, pointwiseMin(b, c)))
                current.high = pointwiseMax(current.high, pointwiseMax(a, pointwiseMax(b, c)))
                for k in 0..<3 {
                    let other = twin[t * 3 + k]
                    guard other >= 0 else {
                        current.open = true
                        continue
                    }
                    let neighbour = Int(other) / 3
                    if piece[neighbour] < 0 {
                        piece[neighbour] = id
                        stack.append(Int32(neighbour))
                    }
                }
            }
            pieces.append(current)
        }
        var turned = 0
        for (index, candidate) in pieces.enumerated() where !candidate.open && candidate.volume < 0 {
            let nested = pieces.indices.contains { other in
                other != index && !pieces[other].open && pieces[other].volume > abs(candidate.volume)
                    && pieces[other].low.x <= candidate.low.x && pieces[other].low.y <= candidate.low.y
                    && pieces[other].low.z <= candidate.low.z && pieces[other].high.x >= candidate.high.x
                    && pieces[other].high.y >= candidate.high.y && pieces[other].high.z >= candidate.high.z
            }
            guard !nested else { continue }
            for triangle in candidate.triangles {
                corners.swapAt(Int(triangle) * 3 + 1, Int(triangle) * 3 + 2)
            }
            turned += candidate.triangles.count
        }
        return turned
    }
}

// MARK: - Closing loops

/// One boundary loop with what the decisions need.
private struct RimLoop {
    /// Welded vertices of the cap's ring: the boundary loop reversed, so the cap runs each rim edge
    /// the other way from the triangle that has it.
    var ring: [UInt32]
    var points: [SIMD3<Double>]
    var centroid: SIMD3<Double>
    /// The cap's unit normal (Newell), zero when the ring encloses no area.
    var normal: SIMD3<Double>
    /// The farthest a rim vertex is from the plane through the centroid along `normal`.
    var deviation: Double
    var perimeter: Double
    var low: SIMD3<Double>
    var high: SIMD3<Double>

    var diameter: Double { length(high - low) }
    /// A cut leaves its rim on the plane to float precision (and USDA's micrometre): 5 µm, or
    /// 1e-5 of the loop for big ones.
    var flatTolerance: Double { max(5e-6, 1e-5 * diameter) }
    var isFlat: Bool { normal != .zero && deviation <= flatTolerance }
}

private struct HoleFiller {
    let positions: [SIMD3<Float>]
    /// The triangles before any fill (caps are checked against them).
    let corners: [UInt32]
    let edges: EdgeTable
    let options: PrintRepair.Options
    let low: SIMD3<Double>
    let high: SIMD3<Double>
    var added: [UInt32] = []
    var capped = 0
    var filled = 0

    init(positions: [SIMD3<Float>], corners: [UInt32], edges: EdgeTable, bounds: BoundingBox, options: PrintRepair.Options) {
        self.positions = positions
        self.corners = corners
        self.edges = edges
        self.options = options
        low = SIMD3<Double>(bounds.min)
        high = SIMD3<Double>(bounds.max)
    }

    var diagonal: Double { length(high - low) }

    /// A cap's ear whose tip is closer than this to the line through its neighbours is flat: eight
    /// float steps of the largest coordinate (the positions' own rounding) or of the model's size
    /// (the export's millimetres), so no cap triangle rounds to a line on the way to the file.
    var flatDistance: Double {
        let largest = max(-low.min(), low.max(), -high.min(), high.max(), diagonal)
        return 8 * Double(Float.ulpOfOne) * largest
    }

    mutating func close(_ boundaryLoops: [[UInt32]]) {
        let loops = boundaryLoops.map(describe)
        var open = Array(repeating: true, count: loops.count)
        var refused = Array(repeating: false, count: loops.count)

        if options.capsCuts {
            // Cuts: flat loops, grouped by plane, biggest first.
            var groups: [(normal: SIMD3<Double>, origin: SIMD3<Double>, tolerance: Double, members: [Int])] = []
            for i in loops.indices.filter({ loops[$0].isFlat }).sorted(by: { loops[$0].diameter > loops[$1].diameter }) {
                let loop = loops[i]
                if let g = groups.firstIndex(where: { group in
                    abs(dot(group.normal, loop.normal)) >= 0.9994  // 2°
                        && loop.points.allSatisfy { abs(dot($0 - group.origin, group.normal)) <= group.tolerance }
                }) {
                    groups[g].members.append(i)
                } else {
                    groups.append((loop.normal, loop.centroid, loop.flatTolerance * 2, [i]))
                }
            }
            for group in groups {
                let outcome = capGroup(group.members, loops, normal: group.normal, origin: group.origin, band: group.tolerance, facing: nil)
                for i in outcome.closed { open[i] = false }
                for i in outcome.refused { refused[i] = true }
                capped += outcome.closed.count
            }
            // Crop corners: a loop on two or three faces of the crop box.
            for i in loops.indices where open[i] && !refused[i] && capCropCorner(loops[i]) {
                open[i] = false
                capped += 1
            }
        }

        if options.fillsSmallHoles {
            let maxPerimeter = Double(options.maxHolePerimeterShare) * diagonal
            for i in loops.indices where open[i] && !refused[i] {
                let loop = loops[i]
                guard loop.ring.count <= options.maxHoleEdges, loop.perimeter <= maxPerimeter else { continue }
                if fillSmall(loop) {
                    open[i] = false
                    filled += 1
                }
            }
        }

        if options.capsCuts {
            // An open bottom: near-flat, near-horizontal loops at the bottom, capped together (a ring
            // facing up inside one facing down is a hole in its cap).
            let height = high.y - low.y
            let bottom = loops.indices.filter { i in
                let loop = loops[i]
                return open[i] && !refused[i] && loop.normal != .zero && abs(loop.normal.y) >= 0.866  // 30°
                    && loop.deviation <= max(0.003, 0.03 * loop.diameter)
                    && loop.low.y - low.y <= max(0.002, 0.05 * height) && loop.high.y - low.y <= max(0.01, 0.2 * height)
            }
            if let largest = bottom.max(by: { loops[$0].diameter < loops[$1].diameter }) {
                let normal = loops[largest].normal.y < 0 ? loops[largest].normal : -loops[largest].normal
                let band = bottom.map { loops[$0].deviation }.max()! + loops[largest].flatTolerance
                let outcome = capGroup(bottom, loops, normal: normal, origin: loops[largest].centroid, band: band, facing: SIMD3(0, -1, 0))
                capped += outcome.closed.count
            }
        }
    }

    // MARK: Describing

    func describe(_ boundary: [UInt32]) -> RimLoop {
        let ring = Array(boundary.reversed())
        let points = ring.map { SIMD3<Double>(positions[Int($0)]) }
        let count = Double(points.count)
        let centroid = points.reduce(SIMD3<Double>.zero, +) / count
        var newell = SIMD3<Double>.zero
        var perimeter = 0.0
        var lower = SIMD3<Double>(repeating: .infinity), upper = SIMD3<Double>(repeating: -.infinity)
        for k in points.indices {
            let p = points[k] - centroid, q = points[(k + 1) % points.count] - centroid
            newell.x += (p.y - q.y) * (p.z + q.z)
            newell.y += (p.z - q.z) * (p.x + q.x)
            newell.z += (p.x - q.x) * (p.y + q.y)
            perimeter += length(q - p)
            lower = pointwiseMin(lower, points[k])
            upper = pointwiseMax(upper, points[k])
        }
        let size = length(newell)
        let normal = size > 0 && size.isFinite ? newell / size : .zero
        let deviation = normal == .zero ? .infinity : points.map { abs(dot($0 - centroid, normal)) }.max() ?? 0
        return RimLoop(
            ring: ring, points: points, centroid: centroid, normal: normal, deviation: deviation, perimeter: perimeter,
            low: lower, high: upper)
    }

    // MARK: Caps on a plane

    /// Caps loops lying on one plane (within `band`): each loop not inside another is an outer rim,
    /// a loop directly inside it a hole in its cap, a loop inside that hole an outer rim again. A
    /// nest whose rims don't alternate in direction (not a cross-section) is left open; so is one
    /// whose plane already holds a sheet of the mesh (the cap would only double it: `refused`).
    /// `facing`: the caps must face this way (within 30°).
    mutating func capGroup(
        _ members: [Int], _ loops: [RimLoop], normal: SIMD3<Double>, origin: SIMD3<Double>, band: Double, facing: SIMD3<Double>?
    ) -> (closed: [Int], refused: [Int]) {
        let (u, v) = basis(normal)
        struct Flat {
            var points: [SIMD2<Double>]
            var area: Double
            var low: SIMD2<Double>
            var high: SIMD2<Double>
            var simple: Bool
        }
        let flats = members.map { i -> Flat in
            let points = loops[i].points.map { SIMD2(dot($0 - origin, u), dot($0 - origin, v)) }
            let ring = Array(points.indices)
            var low = SIMD2(Double.infinity, .infinity), high = -low
            for p in points {
                low = pointwiseMin(low, p)
                high = pointwiseMax(high, p)
            }
            return Flat(
                points: points, area: PolygonTriangulation.doubledArea(points, ring: ring) / 2, low: low, high: high,
                simple: PolygonTriangulation.isSimple(points, ring: ring))
        }
        // The smallest loop around each loop.
        var parent = [Int](repeating: -1, count: members.count)
        for i in members.indices {
            let probe = (flats[i].points[0] + flats[i].points[1]) / 2  // an edge's midpoint: never on another loop
            for j in members.indices where j != i && abs(flats[j].area) > abs(flats[i].area) {
                let outer = flats[j]
                guard outer.low.x <= flats[i].low.x, outer.low.y <= flats[i].low.y,
                      outer.high.x >= flats[i].high.x, outer.high.y >= flats[i].high.y else { continue }
                if parent[i] >= 0, abs(flats[parent[i]].area) <= abs(outer.area) { continue }
                if PolygonTriangulation.contains(outer.points, ring: Array(outer.points.indices), probe) { parent[i] = j }
            }
        }
        var depth = [Int](repeating: 0, count: members.count)
        var root = Array(members.indices)
        for i in members.indices {
            var node = i
            while parent[node] >= 0 {
                node = parent[node]
                depth[i] += 1
            }
            root[i] = node
        }
        // A tree is a cross-section when its rims alternate in direction and all are simple.
        var valid = [Bool](repeating: true, count: members.count)
        for i in members.indices {
            let r = root[i]
            let rootSign: Double = flats[r].area >= 0 ? 1 : -1
            let expected = depth[i] % 2 == 0 ? rootSign : -rootSign
            if !flats[i].simple || flats[i].area * expected <= 0 { valid[r] = false }
        }
        if let facing {
            for r in members.indices where parent[r] < 0 && valid[r] {
                let sign: Double = flats[r].area >= 0 ? 1 : -1
                if dot(normal * sign, facing) < 0.866 { valid[r] = false }
            }
        }

        var closed: [Int] = []
        var refused: [Int] = []
        // Mesh triangles already lying in the plane, found once for the whole group.
        let sheet = sheetTriangles(normal: normal, origin: origin, band: band, u: u, v: v)
        for r in members.indices where parent[r] < 0 && valid[r] {
            let tree = members.indices.filter { root[$0] == r }
            // A sheet already there (a table left in the scan): the cap would only double it.
            var capArea = 0.0
            for i in tree { capArea += depth[i] % 2 == 0 ? abs(flats[i].area) : -abs(flats[i].area) }
            let covered = sheet.reduce(0.0) { total, triangle in
                let inside = tree.filter { i in
                    let flat = flats[i]
                    return triangle.centre.x >= flat.low.x && triangle.centre.x <= flat.high.x
                        && triangle.centre.y >= flat.low.y && triangle.centre.y <= flat.high.y
                        && PolygonTriangulation.contains(flat.points, ring: Array(flat.points.indices), triangle.centre)
                }
                // Inside an outer rim and not inside one of its holes: on the cap.
                return inside.count % 2 == 1 ? total + triangle.area : total
            }
            if covered > 0.25 * max(capArea, 0) {
                refused += tree.map { members[$0] }
                continue
            }
            let flip: Double = flats[r].area >= 0 ? 1 : -1
            for outer in tree where depth[outer] % 2 == 0 {
                let rings = [outer] + tree.filter { parent[$0] == outer }
                var points: [SIMD2<Double>] = []
                var welded: [UInt32] = []
                var indexRings: [[Int]] = []
                for i in rings {
                    indexRings.append(Array(points.count..<points.count + flats[i].points.count))
                    points += flats[i].points.map { SIMD2($0.x, $0.y * flip) }
                    welded += loops[members[i]].ring
                }
                let edges = edges
                guard let triangles = PolygonTriangulation.triangulate(
                    points, outer: indexRings[0], holes: Array(indexRings.dropFirst()),
                    allows: { !edges.exists(welded[$0], welded[$1]) }, flatDistance: flatDistance),
                      append(triangles.map { (welded[$0.0], welded[$0.1], welded[$0.2]) }, rings: rings.map { loops[members[$0]].ring })
                else { continue }
                closed += rings.map { members[$0] }
            }
        }
        return (closed, refused)
    }

    /// Mesh triangles lying in the band around the plane and facing along it, with their centres in
    /// the plane's (u, v) and their areas.
    func sheetTriangles(
        normal: SIMD3<Double>, origin: SIMD3<Double>, band: Double, u: SIMD3<Double>, v: SIMD3<Double>
    ) -> [(centre: SIMD2<Double>, area: Double)] {
        var found: [(centre: SIMD2<Double>, area: Double)] = []
        for t in 0..<corners.count / 3 {
            let a = SIMD3<Double>(positions[Int(corners[t * 3])])
            guard abs(dot(a - origin, normal)) <= band else { continue }
            let b = SIMD3<Double>(positions[Int(corners[t * 3 + 1])])
            guard abs(dot(b - origin, normal)) <= band else { continue }
            let c = SIMD3<Double>(positions[Int(corners[t * 3 + 2])])
            guard abs(dot(c - origin, normal)) <= band else { continue }
            let doubled = cross(b - a, c - a)
            let size = length(doubled)
            guard size > 0, abs(dot(doubled, normal)) >= 0.9 * size else { continue }
            let centre = (a + b + c) / 3 - origin
            found.append((SIMD2(dot(centre, u), dot(centre, v)), size / 2))
        }
        return found
    }

    // MARK: Crop corners

    /// A loop whose every edge lies on one of two or three axis-aligned planes (the crop box's
    /// faces). Two faces met in one stretch each: a cap on each face, joined along their common
    /// line, exact. Otherwise one cap across them, in the loop's own plane.
    mutating func capCropCorner(_ loop: RimLoop) -> Bool {
        let tolerance = loop.flatTolerance
        var planes: [(axis: Int, value: Double)] = []
        for axis in 0..<3 {
            let values = loop.points.map { $0[axis] }.sorted()
            var start = 0
            for k in 1...values.count {
                if k == values.count || values[k] - values[k - 1] > tolerance {
                    if k - start >= 3 { planes.append((axis, (values[start] + values[k - 1]) / 2)) }
                    start = k
                }
            }
        }
        guard planes.count >= 2, planes.count <= 6 else { return false }
        let masks = loop.points.map { p -> Int in
            var mask = 0
            for (bit, plane) in planes.enumerated() where abs(p[plane.axis] - plane.value) <= tolerance { mask |= 1 << bit }
            return mask
        }
        let count = loop.ring.count
        var labels = [Int](repeating: 0, count: count)
        for k in 0..<count {
            let common = masks[k] & masks[(k + 1) % count]
            guard common != 0 else { return false }
            labels[k] = common
        }
        let used = labels.reduce(0, |)
        guard used.nonzeroBitCount >= 2, used.nonzeroBitCount <= 3 else { return false }

        // Edges along the faces' common line carry both bits: they belong to the stretch they continue.
        var single = labels.map { $0.nonzeroBitCount == 1 ? $0 : 0 }
        if let known = single.firstIndex(where: { $0 != 0 }) {
            for step in 1..<count {
                let k = (known + step) % count
                if single[k] == 0 { single[k] = single[(k + count - 1) % count] }
            }
        } else {
            return false
        }
        let starts = (0..<count).filter { single[$0] != single[($0 + count - 1) % count] }
        if used.nonzeroBitCount == 2, starts.count == 2 {
            let first = starts[0], second = starts[1]
            let capA = (first...second).map { loop.ring[$0 % count] }
            let capB = (second...(first + count)).map { loop.ring[$0 % count] }
            if capA.count >= 3, capB.count >= 3, !edges.exists(loop.ring[first], loop.ring[second]) {
                let snapshot = added.count
                if capFlat(capA), capFlat(capB) { return true }
                added.removeSubrange(snapshot...)
            }
        }
        return capFlat(loop.ring)
    }

    /// One flat cap over `ring` (a cap's ring), in the ring's own plane.
    mutating func capFlat(_ ring: [UInt32]) -> Bool {
        let points3 = ring.map { SIMD3<Double>(positions[Int($0)]) }
        let centroid = points3.reduce(SIMD3<Double>.zero, +) / Double(points3.count)
        var newell = SIMD3<Double>.zero
        for k in points3.indices {
            let p = points3[k] - centroid, q = points3[(k + 1) % points3.count] - centroid
            newell += SIMD3((p.y - q.y) * (p.z + q.z), (p.z - q.z) * (p.x + q.x), (p.x - q.x) * (p.y + q.y))
        }
        guard length(newell) > 0 else { return false }
        let normal = newell / length(newell)
        let (u, v) = basis(normal)
        let points = points3.map { SIMD2(dot($0 - centroid, u), dot($0 - centroid, v)) }
        let indices = Array(points.indices)
        let edges = edges
        guard PolygonTriangulation.isSimple(points, ring: indices),
              let triangles = PolygonTriangulation.triangulate(
                  points, outer: indices, allows: { !edges.exists(ring[$0], ring[$1]) }, flatDistance: flatDistance)
        else { return false }
        return append(triangles.map { (ring[$0.0], ring[$0.1], ring[$0.2]) }, rings: [ring])
    }

    // MARK: Small holes

    /// Ear clipping in the hole's plane when the rim projects without folding over; the
    /// minimum-area triangulation (dynamic programming over the rim) for small rims that don't.
    mutating func fillSmall(_ loop: RimLoop) -> Bool {
        let ring = loop.ring
        if ring.count == 3 {
            return append([(ring[0], ring[1], ring[2])], rings: [ring])
        }
        if loop.normal != .zero {
            let (u, v) = basis(loop.normal)
            let points = loop.points.map { SIMD2(dot($0 - loop.centroid, u), dot($0 - loop.centroid, v)) }
            let indices = Array(points.indices)
            let edges = edges
            if PolygonTriangulation.isSimple(points, ring: indices),
               let triangles = PolygonTriangulation.triangulate(
                   points, outer: indices, allows: { !edges.exists(ring[$0], ring[$1]) }, flatDistance: flatDistance),
               append(triangles.map { (ring[$0.0], ring[$0.1], ring[$0.2]) }, rings: [ring]) {
                return true
            }
        }
        guard ring.count <= 200, let triangles = minimumAreaTriangulation(loop) else { return false }
        return append(triangles, rings: [ring])
    }

    /// Liepa's hole triangulation by weight (here: area) over the rim, O(n³). Chords that are
    /// already edges of the mesh are not allowed (they would join three triangles). A sliver (flat
    /// by the ear clipping's measures) weighs as much as a fat triangle on its longest side, so
    /// nearly collinear rim vertices don't buy zero-area triangles.
    func minimumAreaTriangulation(_ loop: RimLoop) -> [(UInt32, UInt32, UInt32)]? {
        let n = loop.ring.count
        let p = loop.points
        let flat = flatDistance
        var cost = [Double](repeating: .infinity, count: n * n)
        var choice = [Int32](repeating: -1, count: n * n)
        for i in 0..<(n - 1) { cost[i * n + i + 1] = 0 }
        for gap in 2..<n {
            for i in 0..<(n - gap) {
                let j = i + gap
                // The chord i–j (unless it is the rim's closing edge) must be new.
                if !(i == 0 && j == n - 1), edges.exists(loop.ring[i], loop.ring[j]) { continue }
                var best = Double.infinity
                var pick: Int32 = -1
                for m in (i + 1)..<j {
                    let sub = cost[i * n + m] + cost[m * n + j]
                    guard sub < best else { continue }
                    let doubled = length(cross(p[m] - p[i], p[j] - p[i]))
                    let u = p[m] - p[i], v = p[j] - p[m], w = p[j] - p[i]
                    let longest = max(dot(u, u), dot(v, v), dot(w, w))
                    let sliver = doubled <= PolygonTriangulation.flatTurn * longest || doubled <= flat * longest.squareRoot()
                    let total = sub + doubled / 2 + (sliver ? longest / 2 : 0)
                    if total < best {
                        best = total
                        pick = Int32(m)
                    }
                }
                cost[i * n + j] = best
                choice[i * n + j] = pick
            }
        }
        guard cost[n - 1].isFinite else { return nil }
        var triangles: [(UInt32, UInt32, UInt32)] = []
        var pending = [(0, n - 1)]
        while let (i, j) = pending.popLast() {
            guard j - i >= 2 else { continue }
            let m = Int(choice[i * n + j])
            guard m > i else { return nil }
            triangles.append((loop.ring[i], loop.ring[m], loop.ring[j]))
            pending.append((i, m))
            pending.append((m, j))
        }
        return triangles
    }

    // MARK: Adding

    /// Adds the triangles when every edge they make that is not a rim edge is new to the mesh.
    mutating func append(_ triangles: [(UInt32, UInt32, UInt32)], rings: [[UInt32]]) -> Bool {
        @inline(__always) func key(_ a: UInt32, _ b: UInt32) -> UInt64 { UInt64(min(a, b)) << 32 | UInt64(max(a, b)) }
        var rim = Set<UInt64>()
        for ring in rings {
            for k in ring.indices { rim.insert(key(ring[k], ring[(k + 1) % ring.count])) }
        }
        for (a, b, c) in triangles {
            guard a != b, b != c, a != c else { return false }
            for (x, y) in [(a, b), (b, c), (c, a)] where !rim.contains(key(x, y)) && edges.exists(x, y) { return false }
        }
        for (a, b, c) in triangles {
            added.append(a)
            added.append(b)
            added.append(c)
        }
        return true
    }
}

// MARK: - Double vectors (no `simd` module on Linux)

@inline(__always) private func dot(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double { (a * b).sum() }

@inline(__always) private func cross(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> SIMD3<Double> {
    SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
}

@inline(__always) private func length(_ a: SIMD3<Double>) -> Double { (a * a).sum().squareRoot() }

/// Two unit vectors with `u × v = normal`, so a ring turning anticlockwise about the normal has a
/// positive area in (u, v).
private func basis(_ normal: SIMD3<Double>) -> (SIMD3<Double>, SIMD3<Double>) {
    let axis: SIMD3<Double> = abs(normal.x) < 0.6 ? SIMD3(1, 0, 0) : SIMD3(0, 1, 0)
    let u = cross(normal, axis)
    let unit = u / length(u)
    return (unit, cross(normal, unit))
}
