/// Ear clipping of flat polygons with holes: the caps and hole fills of `PrintRepair` and the room
/// hole fills of FusionCore's `SpaceCleanup`.
///
/// Every ring vertex is used and no vertex is added, so a fill meets its rim edge for edge and the
/// mesh stays manifold. Holes are joined to the outer ring by bridges (D. Eberly, «Triangulation by
/// Ear Clipping»: the hole's rightmost vertex to a vertex of the outer ring it can see), then ears
/// are cut. A uniform grid over the ring keeps each ear test local, so a rim of thousands of
/// vertices takes milliseconds rather than seconds.
public enum PolygonTriangulation {
    /// Triangles covering `outer` (anticlockwise) minus `holes` (each clockwise and inside it), as
    /// index triples into `points`, anticlockwise. An index may appear in two rings where they touch.
    /// Collinear rim vertices are kept, and so are nearly collinear ones (a cut through a mesh's
    /// planar quads puts one on each diagonal): their ears, slivers a float rounding can flatten,
    /// are cut only when nothing else is left. `allows(a, b)`, when given, vetoes a new diagonal
    /// between points a and b (a mesh that already has that edge). `flatDistance`: a tip closer
    /// than this to the line through its neighbours is flat too (the coordinates' own rounding).
    /// Nil when no ear can be found (the rings are not a simple polygon with holes, or the vetoes
    /// leave no way).
    public static func triangulate(
        _ points: [SIMD2<Double>], outer: [Int], holes: [[Int]] = [], allows: ((Int, Int) -> Bool)? = nil,
        flatDistance: Double = 0
    ) -> [(Int, Int, Int)]? {
        guard outer.count >= 3 else { return nil }
        var ring = Ring()
        ring.flatDistance = flatDistance
        let start = ring.addLoop(outer, points)
        let holeStarts = holes.filter { $0.count >= 3 }.map { ring.addLoop($0, points) }
        // Rightmost hole first (Eberly): each bridge then lands on the outer ring or an earlier hole.
        let ordered = holeStarts.map { ($0, ring.rightmost(of: $0)) }.sorted { ring.x[$0.1] > ring.x[$1.1] }
        for (_, rightmost) in ordered {
            guard ring.bridge(rightmost, into: start) else { return nil }
        }
        return ring.clipEars(from: start, allows: allows)
    }

    /// A simple anticlockwise polygon given by its corners: triangles as index triples into it.
    public static func triangulate(_ polygon: [SIMD2<Float>]) -> [(Int, Int, Int)]? {
        triangulate(polygon.map { SIMD2(Double($0.x), Double($0.y)) }, outer: Array(polygon.indices))
    }

    /// Twice the signed area of `ring` (positive when anticlockwise).
    public static func doubledArea(_ points: [SIMD2<Double>], ring: [Int]) -> Double {
        var sum = 0.0
        for i in ring.indices {
            let a = points[ring[i]], b = points[ring[(i + 1) % ring.count]]
            sum += a.x * b.y - b.x * a.y
        }
        return sum
    }

    /// True when no two edges of the closed `ring` meet except neighbours at their shared corner.
    /// A sweep over x keeps it close to linear for rims, quadratic only for pathological shapes.
    public static func isSimple(_ points: [SIMD2<Double>], ring: [Int]) -> Bool {
        let n = ring.count
        guard n >= 3 else { return false }
        var minX = [Double](repeating: 0, count: n), maxX = [Double](repeating: 0, count: n)
        for i in 0..<n {
            let a = points[ring[i]], b = points[ring[(i + 1) % n]]
            minX[i] = min(a.x, b.x)
            maxX[i] = max(a.x, b.x)
        }
        let order = (0..<n).sorted { minX[$0] < minX[$1] }
        for (position, i) in order.enumerated() {
            let a0 = ring[i], a1 = ring[(i + 1) % n]
            let p = points[a0], q = points[a1]
            let lowY = min(p.y, q.y), highY = max(p.y, q.y)
            var next = position + 1
            while next < n {
                let j = order[next]
                next += 1
                if minX[j] > maxX[i] { break }
                let b0 = ring[j], b1 = ring[(j + 1) % n]
                // Neighbours share a corner; so do edges through a vertex the ring visits twice.
                if a0 == b0 || a0 == b1 || a1 == b0 || a1 == b1 { continue }
                let r = points[b0], s = points[b1]
                if max(r.y, s.y) < lowY || min(r.y, s.y) > highY { continue }
                if segmentsMeet(p, q, r, s) { return false }
            }
        }
        return true
    }

    /// The point is inside the closed ring (crossing number; a point on an edge may go either way).
    static func contains(_ points: [SIMD2<Double>], ring: [Int], _ point: SIMD2<Double>) -> Bool {
        var inside = false
        var j = ring.count - 1
        for i in ring.indices {
            let a = points[ring[i]], b = points[ring[j]]
            if (a.y > point.y) != (b.y > point.y) {
                let x = a.x + (point.y - a.y) / (b.y - a.y) * (b.x - a.x)
                if point.x < x { inside.toggle() }
            }
            j = i
        }
        return inside
    }

    /// An ear whose tip turns by less than this (the sine of the turn) is a sliver, cut only in the
    /// last resort. Well below a dense rim's turn (a 20 000-gon turns by 3e-4 at each vertex).
    static let flatTurn = 1e-5

    /// Twice the signed area of a, b, c: positive for a left turn.
    @inline(__always)
    static func orient(_ a: SIMD2<Double>, _ b: SIMD2<Double>, _ c: SIMD2<Double>) -> Double {
        (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
    }

    /// Segments pq and rs cross or touch.
    static func segmentsMeet(_ p: SIMD2<Double>, _ q: SIMD2<Double>, _ r: SIMD2<Double>, _ s: SIMD2<Double>) -> Bool {
        let o1 = orient(p, q, r), o2 = orient(p, q, s), o3 = orient(r, s, p), o4 = orient(r, s, q)
        if ((o1 > 0 && o2 < 0) || (o1 < 0 && o2 > 0)) && ((o3 > 0 && o4 < 0) || (o3 < 0 && o4 > 0)) { return true }
        func onSegment(_ a: SIMD2<Double>, _ b: SIMD2<Double>, _ c: SIMD2<Double>) -> Bool {
            c.x >= min(a.x, b.x) && c.x <= max(a.x, b.x) && c.y >= min(a.y, b.y) && c.y <= max(a.y, b.y)
        }
        return (o1 == 0 && onSegment(p, q, r)) || (o2 == 0 && onSegment(p, q, s))
            || (o3 == 0 && onSegment(r, s, p)) || (o4 == 0 && onSegment(r, s, q))
    }
}

/// The polygon as a doubly linked ring of nodes; bridges add a copy of each of their two ends.
private struct Ring {
    var point: [Int] = []
    var x: [Double] = []
    var y: [Double] = []
    var prev: [Int] = []
    var next: [Int] = []
    var alive: [Bool] = []
    /// A tip this close to the line through its neighbours is flat (`triangulate`'s `flatDistance`).
    var flatDistance = 0.0

    func xy(_ node: Int) -> SIMD2<Double> { SIMD2(x[node], y[node]) }

    mutating func add(_ index: Int, _ position: SIMD2<Double>) -> Int {
        point.append(index)
        x.append(position.x)
        y.append(position.y)
        prev.append(-1)
        next.append(-1)
        alive.append(true)
        return point.count - 1
    }

    /// Links `indices` into a closed ring and returns its first node.
    mutating func addLoop(_ indices: [Int], _ points: [SIMD2<Double>]) -> Int {
        let first = point.count
        for index in indices { _ = add(index, points[index]) }
        let count = indices.count
        for k in 0..<count {
            next[first + k] = first + (k + 1) % count
            prev[first + k] = first + (k + count - 1) % count
        }
        return first
    }

    func rightmost(of start: Int) -> Int {
        var best = start
        var node = next[start]
        while node != start {
            if x[node] > x[best] || (x[node] == x[best] && y[node] < y[best]) { best = node }
            node = next[node]
        }
        return best
    }

    @inline(__always) func orient(_ a: Int, _ b: Int, _ c: Int) -> Double {
        PolygonTriangulation.orient(xy(a), xy(b), xy(c))
    }

    func isReflex(_ node: Int) -> Bool { orient(prev[node], node, next[node]) <= 0 }

    /// The direction from `node` to `target` leaves into the polygon's interior.
    func locallyInside(_ node: Int, towards target: Int) -> Bool {
        let a = prev[node], b = next[node]
        if orient(a, node, b) > 0 {
            return orient(node, b, target) >= 0 && orient(a, node, target) >= 0
        }
        return orient(node, b, target) >= 0 || orient(a, node, target) >= 0
    }

    /// Joins the hole whose rightmost node is `hole` to the ring through `outer`, by a bridge to a
    /// node it sees along the ray to +x. False when the ray meets no edge (the hole is not inside).
    mutating func bridge(_ hole: Int, into outer: Int) -> Bool {
        let m = xy(hole)
        var bestX = Double.infinity
        var edge = -1
        var hit = -1
        var a = outer
        repeat {
            let b = next[a]
            let ay = y[a], by = y[b]
            if (ay <= m.y && m.y <= by) || (by <= m.y && m.y <= ay) {
                if ay == by {
                    for v in [a, b] where x[v] >= m.x && x[v] < bestX {
                        bestX = x[v]
                        edge = a
                        hit = v
                    }
                } else {
                    let crossing = x[a] + (m.y - ay) / (by - ay) * (x[b] - x[a])
                    if crossing >= m.x && crossing < bestX {
                        bestX = crossing
                        edge = a
                        hit = (crossing == x[a] && ay == m.y) ? a : (crossing == x[b] && by == m.y) ? b : -1
                    }
                }
            }
            a = b
        } while a != outer
        guard edge >= 0 else { return false }

        var target: Int
        if hit >= 0 {
            target = hit
        } else {
            let b = next[edge]
            target = x[edge] > x[b] ? edge : b
            // A reflex node inside the triangle (M, I, P) blocks the view: take the one nearest the ray.
            let i = SIMD2(bestX, m.y)
            let p = xy(target)
            var bestSlope = abs(p.y - m.y) / max(p.x - m.x, .leastNonzeroMagnitude)
            var node = outer
            repeat {
                if node != target, alive[node], x[node] > m.x, isReflex(node) {
                    let r = xy(node)
                    let inside = p.y >= m.y
                        ? PolygonTriangulation.orient(m, i, r) >= 0 && PolygonTriangulation.orient(i, p, r) >= 0
                            && PolygonTriangulation.orient(p, m, r) >= 0
                        : PolygonTriangulation.orient(m, p, r) >= 0 && PolygonTriangulation.orient(p, i, r) >= 0
                            && PolygonTriangulation.orient(i, m, r) >= 0
                    if inside {
                        let slope = abs(r.y - m.y) / (r.x - m.x)
                        if slope < bestSlope || (slope == bestSlope && r.x < x[target]) {
                            bestSlope = slope
                            target = node
                        }
                    }
                }
                node = next[node]
            } while node != outer
        }
        // An earlier bridge may have left copies of the target: use the copy whose corner opens towards M.
        if !locallyInside(target, towards: hole) {
            var node = outer
            repeat {
                if node != target, x[node] == x[target], y[node] == y[target], locallyInside(node, towards: hole) {
                    target = node
                    break
                }
                node = next[node]
            } while node != outer
        }
        splice(target, hole)
        return true
    }

    /// target → hole → (around the hole) → hole' → target' → target's old next.
    mutating func splice(_ target: Int, _ hole: Int) {
        let target2 = add(point[target], xy(target))
        let hole2 = add(point[hole], xy(hole))
        let targetNext = next[target], holePrev = prev[hole]
        next[target] = hole
        prev[hole] = target
        next[holePrev] = hole2
        prev[hole2] = holePrev
        next[hole2] = target2
        prev[target2] = hole2
        next[target2] = targetNext
        prev[targetNext] = target2
        // Where the hole touches the ring at a shared vertex the bridge has no length: drop the copies.
        if point[target] == point[hole] {
            remove(hole)
            remove(hole2)
        }
    }

    mutating func remove(_ node: Int) {
        next[prev[node]] = next[node]
        prev[next[node]] = prev[node]
        alive[node] = false
    }

    /// Ear clipping over the merged ring, with a grid of the reflex nodes for the containment tests:
    /// only a reflex node can lie inside an ear, and cutting ears never makes a convex node reflex.
    mutating func clipEars(from start: Int, allows: ((Int, Int) -> Bool)?) -> [(Int, Int, Int)]? {
        var nodes: [Int] = []
        var node = start
        repeat {
            nodes.append(node)
            node = next[node]
        } while node != start && nodes.count <= point.count
        guard nodes.count <= point.count else { return nil }
        var count = nodes.count
        var triangles: [(Int, Int, Int)] = []
        triangles.reserveCapacity(max(0, count - 2))
        let grid = Grid(self, nodes.filter { isReflex($0) })

        func emit(_ a: Int, _ b: Int, _ c: Int) {
            let pa = point[a], pb = point[b], pc = point[c]
            if pa != pb, pb != pc, pa != pc { triangles.append((pa, pb, pc)) }
        }

        var ear = start
        var stop = ear
        var allowFlat = false
        while count > 3 {
            let a = prev[ear], c = next[ear]
            if isEar(ear, allowFlat: allowFlat, grid: grid), allows.map({ $0(point[a], point[c]) }) ?? true {
                emit(a, ear, c)
                remove(ear)
                count -= 1
                allowFlat = false
                ear = next[c]
                stop = ear
                continue
            }
            ear = c
            if ear == stop {
                guard !allowFlat else { return nil }
                allowFlat = true
            }
        }
        emit(prev[ear], ear, next[ear])
        return triangles
    }

    func isEar(_ ear: Int, allowFlat: Bool, grid: Grid) -> Bool {
        let a = prev[ear], c = next[ear]
        if point[a] == point[c] || point[a] == point[ear] || point[ear] == point[c] { return false }
        let turn = orient(a, ear, c)
        let pa = xy(a), pb = xy(ear), pc = xy(c)
        if allowFlat {
            if turn < 0 { return false }
        } else {
            // turn = |ba| |bc| sin(tip's turn) = |ac| × the tip's distance from the line ac.
            let sides = ((pa - pb) * (pa - pb)).sum() * ((pc - pb) * (pc - pb)).sum()
            let base = ((pc - pa) * (pc - pa)).sum()
            if turn <= 0 || turn * turn <= PolygonTriangulation.flatTurn * PolygonTriangulation.flatTurn * sides
                || turn * turn <= flatDistance * flatDistance * base { return false }
        }
        let low = pointwiseMin(pointwiseMin(pa, pb), pc), high = pointwiseMax(pointwiseMax(pa, pb), pc)
        return !grid.anyNode(in: low, high) { r in
            guard alive[r], r != a, r != ear, r != c else { return false }
            let pr = xy(r)
            if pr == pa || pr == pb || pr == pc { return false }
            // Only a reflex (or flat) node can be the one inside an ear.
            guard orient(prev[r], r, next[r]) <= 0 else { return false }
            return PolygonTriangulation.orient(pa, pb, pr) >= 0 && PolygonTriangulation.orient(pb, pc, pr) >= 0
                && PolygonTriangulation.orient(pc, pa, pr) >= 0
        }
    }
}

/// The ring's nodes bucketed in a uniform grid of about one node per cell.
private struct Grid {
    let origin: SIMD2<Double>
    let cell: SIMD2<Double>
    let columns: Int
    let rows: Int
    let starts: [Int]
    let nodes: [Int]

    init(_ ring: Ring, _ members: [Int]) {
        var low = SIMD2<Double>(0, 0), high = SIMD2<Double>(1, 1)
        if let first = members.first {
            low = ring.xy(first)
            high = low
        }
        for node in members {
            low = pointwiseMin(low, ring.xy(node))
            high = pointwiseMax(high, ring.xy(node))
        }
        let side = Int(Double(members.count).squareRoot().rounded(.up))
        columns = max(1, min(side, 1024))
        rows = columns
        origin = low
        let size = high - low
        cell = SIMD2(max(size.x / Double(columns), .leastNormalMagnitude), max(size.y / Double(rows), .leastNormalMagnitude))
        var counts = [Int](repeating: 0, count: columns * rows + 1)
        var cellOf = [Int](repeating: 0, count: members.count)
        for (k, node) in members.enumerated() {
            let index = Self.index(ring.xy(node), origin, cell, columns, rows)
            cellOf[k] = index
            counts[index + 1] += 1
        }
        for i in 0..<(columns * rows) { counts[i + 1] += counts[i] }
        var fill = counts
        var nodes = [Int](repeating: 0, count: members.count)
        for (k, node) in members.enumerated() {
            nodes[fill[cellOf[k]]] = node
            fill[cellOf[k]] += 1
        }
        starts = counts
        self.nodes = nodes
    }

    static func index(_ p: SIMD2<Double>, _ origin: SIMD2<Double>, _ cell: SIMD2<Double>, _ columns: Int, _ rows: Int) -> Int {
        clamped((p.y - origin.y) / cell.y, rows) * columns + clamped((p.x - origin.x) / cell.x, columns)
    }

    /// A cell coordinate in 0..<count (clamped as a Double: far points divide into huge values).
    static func clamped(_ value: Double, _ count: Int) -> Int {
        guard value.isFinite else { return value > 0 ? count - 1 : 0 }
        return Int(min(Double(count - 1), max(0, value)))
    }

    /// Whether `test` holds for a node in a cell overlapping the box `low`…`high`.
    func anyNode(in low: SIMD2<Double>, _ high: SIMD2<Double>, where test: (Int) -> Bool) -> Bool {
        guard !nodes.isEmpty else { return false }
        let c0 = Self.clamped((low.x - origin.x) / cell.x, columns), c1 = Self.clamped((high.x - origin.x) / cell.x, columns)
        let r0 = Self.clamped((low.y - origin.y) / cell.y, rows), r1 = Self.clamped((high.y - origin.y) / cell.y, rows)
        for row in r0...r1 {
            for column in c0...c1 {
                let index = row * columns + column
                for k in starts[index]..<starts[index + 1] where test(nodes[k]) { return true }
            }
        }
        return false
    }
}
