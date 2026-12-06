import Foundation
import MeshCore

/// Holes in the structure's planes for `SpaceCleanup` (spike S-AI-3): the kept mesh's border loops
/// that lie on one plane, go round a hole (not the scan's outer edge) and are small, filled flat by
/// ear clipping with no new vertices (the fill meets the rim exactly).
enum SpaceHoles {
    /// A loop with more vertices than this is not a hole worth filling.
    static let maxLoopVertices = 1500

    struct Fills: Sendable {
        /// New vertices (copies of the rims'), their normals (the plane's), UVs when the mesh has them.
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var uvs: [SIMD2<Float>] = []
        /// Three per fill triangle, into `positions`.
        var indices: [UInt32] = []
        var loops = 0
        var filled = 0
        var area: Float = 0
        var skips: [String: Int] = [:]
    }

    /// One vertex of a border loop: its welded id and the mesh vertex (corner) of the kept triangle
    /// whose border edge leaves it.
    struct Rim {
        var welded: Int32
        var vertex: Int32
        var triangle: Int32
    }

    static func fill(
        mesh: TriangleMesh, positions: [SIMD3<Float>], welded: WeldedMesh, keep: [Bool], planes: [SpacePlanes.Plane],
        snappedPlanes masks: [UInt64], labels: [Int8]?, options: SpaceCleanup.Options
    ) -> Fills {
        var fills = Fills()
        let tolerance = options.snapTolerance
        var point = welded.positions
        for v in 0..<positions.count { point[Int(welded.id[v])] = positions[v] }

        for loop in loops(mesh: mesh, welded: welded, keep: keep) {
            fills.loops += 1
            func skip(_ reason: String) { fills.skips[reason, default: 0] += 1 }
            guard loop.count >= 3 else { skip("degenerate"); continue }
            guard loop.count <= maxLoopVertices else { skip("too_large"); continue }

            // The plane most of its vertices are on (the rest: frayed edges, small relief), and all
            // of them near it.
            var votes = [Int](repeating: 0, count: min(planes.count, SpacePlanes.maxPlanes))
            for rim in loop {
                let mask = masks[Int(rim.welded)]
                guard mask != 0 else { continue }
                for i in votes.indices where mask & (1 << UInt64(i)) != 0 { votes[i] += 1 }
            }
            guard let best = votes.indices.max(by: { votes[$0] < votes[$1] }), Float(votes[best]) >= 0.5 * Float(loop.count) else {
                skip("not_planar")
                continue
            }
            let plane = planes[best]
            guard loop.allSatisfy({ abs(plane.distance(point[Int($0.welded)])) <= 2 * tolerance }) else {
                skip("not_planar")
                continue
            }

            // In the plane's coordinates: a hole goes clockwise seen from the room (the surface is on
            // the border's left), the scan's outer edge anticlockwise.
            let (u, v) = SpacePlanes.axes(plane.normal)
            let flat = loop.map { rim -> SIMD2<Float> in
                let p = point[Int(rim.welded)]
                return SIMD2(dot(u, p), dot(v, p))
            }
            var signed: Float = 0
            for i in flat.indices {
                let a = flat[i], b = flat[(i + 1) % flat.count]
                signed += a.x * b.y - b.x * a.y
            }
            signed /= 2
            guard signed < 0 else { skip("outer_border"); continue }
            let area = -signed
            let lower = flat.reduce(SIMD2<Float>(repeating: .greatestFiniteMagnitude)) { pointwiseMin($0, $1) }
            let upper = flat.reduce(SIMD2<Float>(repeating: -.greatestFiniteMagnitude)) { pointwiseMax($0, $1) }
            guard area <= options.maxHoleArea, max(upper.x - lower.x, upper.y - lower.y) <= options.maxHoleSpan else {
                skip("too_large")
                continue
            }
            if let labels {
                let openings = loop.filter { rim in
                    let label = labels[Int(rim.triangle)]
                    return label == Int8(SurfaceClass.window.rawValue) || label == Int8(SurfaceClass.door.rawValue)
                }.count
                if Float(openings) >= 0.2 * Float(loop.count) {
                    skip("window_or_door")
                    continue
                }
            }
            // Anticlockwise for the ear clipping, so the fill faces the room.
            let order = Array(flat.indices.reversed())
            guard let triangles = earClip(order.map { flat[$0] }) else {
                skip("not_triangulated")
                continue
            }

            let base = UInt32(fills.positions.count)
            for rim in loop {
                fills.positions.append(point[Int(rim.welded)])
                fills.normals.append(plane.normal)
            }
            if let uvs = mesh.uvs {
                fills.uvs += rimUVs(loop.map { uvs[Int($0.vertex)] }, flat: flat)
            }
            for (a, b, c) in triangles {
                fills.indices += [base + UInt32(order[a]), base + UInt32(order[b]), base + UInt32(order[c])]
            }
            fills.filled += 1
            fills.area += area
        }
        return fills
    }

    /// The rim's own texture coordinates when one affine map of the plane explains them (the rim is in
    /// one chart of the atlas: a crop of one keyframe, so the fill shows what that picture saw in the
    /// hole), else the first rim vertex's everywhere (one texel: the rim spans charts).
    static func rimUVs(_ uvs: [SIMD2<Float>], flat: [SIMD2<Float>]) -> [SIMD2<Float>] {
        var m = [Double](repeating: 0, count: 9)
        var ru = [Double](repeating: 0, count: 3), rv = [Double](repeating: 0, count: 3)
        for (p, uv) in zip(flat, uvs) {
            let row = [Double(p.x), Double(p.y), 1.0]
            for i in 0..<3 {
                for j in 0..<3 { m[i * 3 + j] += row[i] * row[j] }
                ru[i] += row[i] * Double(uv.x)
                rv[i] += row[i] * Double(uv.y)
            }
        }
        if let a = SpacePlanes.solve3(m, ru), let b = SpacePlanes.solve3(m, rv) {
            let lower = uvs.reduce(SIMD2<Float>(repeating: .greatestFiniteMagnitude)) { pointwiseMin($0, $1) }
            let upper = uvs.reduce(SIMD2<Float>(repeating: -.greatestFiniteMagnitude)) { pointwiseMax($0, $1) }
            let extent = max(upper.x - lower.x, upper.y - lower.y)
            let worst = zip(flat, uvs).map { p, uv -> Float in
                let predicted = SIMD2(
                    Float(a[0] * Double(p.x) + a[1] * Double(p.y) + a[2]), Float(b[0] * Double(p.x) + b[1] * Double(p.y) + b[2]))
                let error = predicted - uv
                return (error.x * error.x + error.y * error.y).squareRoot()
            }.max() ?? .infinity
            if worst <= 0.05 * extent + 0.001 { return uvs }
        }
        return [SIMD2<Float>](repeating: uvs[0], count: uvs.count)
    }

    // MARK: - Border loops

    /// The kept triangles' border loops (edges no other kept triangle shares, the other way round),
    /// walked with the surface on the left; a loop through a vertex twice is cut into two.
    static func loops(mesh: TriangleMesh, welded: WeldedMesh, keep: [Bool]) -> [[Rim]] {
        @inline(__always) func key(_ a: Int32, _ b: Int32) -> Int64 { Int64(a) << 32 | Int64(UInt32(bitPattern: b)) }
        var directed = Set<Int64>()
        directed.reserveCapacity(keep.count * 3)
        for t in 0..<keep.count where keep[t] {
            for corner in 0..<3 {
                let a = welded.corners[t * 3 + corner], b = welded.corners[t * 3 + (corner + 1) % 3]
                if a != b { directed.insert(key(a, b)) }
            }
        }
        // Border edges leaving each vertex.
        var leaving: [Int32: [(to: Int32, rim: Rim)]] = [:]
        for t in 0..<keep.count where keep[t] {
            for corner in 0..<3 {
                let a = welded.corners[t * 3 + corner], b = welded.corners[t * 3 + (corner + 1) % 3]
                guard a != b, !directed.contains(key(b, a)) else { continue }
                leaving[a, default: []].append((b, Rim(welded: a, vertex: Int32(mesh.indices[t * 3 + corner]), triangle: Int32(t))))
            }
        }
        var result: [[Rim]] = []
        for start in leaving.keys.sorted() {
            while let first = leaving[start]?.popLast() {
                var path = [first.rim]
                var position: [Int32: Int] = [start: 0]
                var next = first.to
                var steps = 0
                while steps < 1_000_000 {
                    steps += 1
                    if let k = position[next] {
                        // Closed: the loop from `next` back to it.
                        result.append(Array(path[k...]))
                        for rim in path[k...] { position[rim.welded] = nil }
                        path.removeSubrange(k...)
                        if path.isEmpty { break }
                        position[next] = nil
                        // Go on from `next`: it is still the end of the remaining path.
                        position[path.last!.welded] = path.count - 1
                        guard let edge = leaving[next]?.popLast() else { break }
                        position[next] = path.count
                        path.append(edge.rim)
                        next = edge.to
                        continue
                    }
                    guard let edge = leaving[next]?.popLast() else { break }  // an open chain: not a loop
                    position[next] = path.count
                    path.append(edge.rim)
                    next = edge.to
                }
            }
        }
        return result
    }

    // MARK: - Ear clipping

    /// Triangles (indices into `polygon`) covering a simple anticlockwise polygon, nil when it is not one.
    static func earClip(_ polygon: [SIMD2<Float>]) -> [(Int, Int, Int)]? {
        let n = polygon.count
        guard n >= 3 else { return nil }
        @inline(__always) func turn(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ c: SIMD2<Float>) -> Float {
            (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
        }
        let lower = polygon.reduce(SIMD2<Float>(repeating: .greatestFiniteMagnitude)) { pointwiseMin($0, $1) }
        let upper = polygon.reduce(SIMD2<Float>(repeating: -.greatestFiniteMagnitude)) { pointwiseMax($0, $1) }
        let size = max(upper.x - lower.x, upper.y - lower.y)
        let epsilon = 1e-9 * size * size
        var ring = Array(0..<n)
        var triangles: [(Int, Int, Int)] = []
        triangles.reserveCapacity(n - 2)
        func inside(_ p: SIMD2<Float>, _ a: SIMD2<Float>, _ b: SIMD2<Float>, _ c: SIMD2<Float>) -> Bool {
            turn(a, b, p) >= -epsilon && turn(b, c, p) >= -epsilon && turn(c, a, p) >= -epsilon
        }
        func isEar(_ i: Int, allowFlat: Bool) -> Bool {
            let m = ring.count
            let ia = ring[(i + m - 1) % m], ib = ring[i], ic = ring[(i + 1) % m]
            let a = polygon[ia], b = polygon[ib], c = polygon[ic]
            let t = turn(a, b, c)
            guard allowFlat ? t >= -epsilon : t > epsilon else { return false }
            for j in ring where j != ia && j != ib && j != ic {
                let p = polygon[j]
                if p == a || p == b || p == c { continue }
                if t > epsilon, inside(p, a, b, c) { return false }
            }
            return true
        }
        var cursor = 0
        while ring.count > 3 {
            let m = ring.count
            var found = -1
            for step in 0..<m where isEar((cursor + step) % m, allowFlat: false) {
                found = (cursor + step) % m
                break
            }
            if found < 0 {
                for step in 0..<m where isEar((cursor + step) % m, allowFlat: true) {
                    found = (cursor + step) % m
                    break
                }
            }
            guard found >= 0 else { return nil }
            triangles.append((ring[(found + m - 1) % m], ring[found], ring[(found + 1) % m]))
            ring.remove(at: found)
            cursor = found % ring.count
        }
        triangles.append((ring[0], ring[1], ring[2]))
        return triangles
    }
}
