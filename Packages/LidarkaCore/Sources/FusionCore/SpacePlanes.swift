import Foundation
import MeshCore

/// The structure's planes for `SpaceCleanup` (spike S-AI-3): found, fitted, split into regions, and
/// the regions on a plane flattened onto it.
enum SpacePlanes {
    static let up = SIMD3<Float>(0, 1, 0)
    /// A vertex flattens onto at most this many planes' bits (`vertexPlanes`).
    static let maxPlanes = 64

    struct Plane: Sendable {
        var kind: SpaceCleanup.PlaneKind
        /// Unit, toward the room; the plane is `dot(normal, p) = offset`.
        var normal: SIMD3<Float>
        var offset: Float
        var report: SpaceCleanup.PlaneReport

        init(kind: SpaceCleanup.PlaneKind, normal: SIMD3<Float>, offset: Float, area: Float) {
            self.kind = kind
            self.normal = normal
            self.offset = offset
            report = SpaceCleanup.PlaneReport(kind: kind, normal: normal, offset: offset, area: area)
        }

        @inline(__always)
        func distance(_ p: SIMD3<Float>) -> Float { dot(normal, p) - offset }
    }

    struct Structure: Sendable {
        var planes: [Plane]
        /// Per triangle: the plane its region lies on, −1 for none (relief, furniture, the rest).
        var regionPlane: [Int]
    }

    // MARK: - Finding them

    /// Candidates by the normals' and offsets' histograms (`WallFinder`), per class when there are
    /// labels; each refitted robustly; duplicates merged; then the regions.
    static func find(
        mesh: TriangleMesh, geometry: TriangleGeometry, welded: WeldedMesh, labels: [Int8]?, tolerance: Float,
        options: SpaceCleanup.Options
    ) -> Structure {
        let faces = Faces(mesh)
        let voxel = max(0.005, options.voxelSize)
        let level = cos(options.orientationDegrees * .pi / 180)
        let upright = sin(options.orientationDegrees * .pi / 180)

        func detect(minArea: Float, member: (Int) -> Bool) -> [WallFinder.Wall] {
            var subset = faces
            for t in 0..<subset.count where !member(t) { subset.area[t] = 0 }
            var policy = MirrorPolicy()
            policy.minWallArea = minArea
            policy.wallAngleDegrees = options.planeAngleDegrees
            policy.wallThicknessVoxels = max(1.5, 2 * tolerance / voxel)
            policy.maxWalls = maxPlanes
            return WallFinder.walls(subset, voxelSize: voxel, policy: policy)
        }
        func kind(of normal: SIMD3<Float>) -> SpaceCleanup.PlaneKind? {
            let c = dot(normal, up)
            if c >= level { return .floor }
            if c <= -level { return .ceiling }
            if abs(c) <= upright { return .wall }
            return nil
        }

        var candidates: [Plane] = []
        if let labels {
            // ARKit says what is what: its walls, floors and ceilings, each as planes.
            for wanted in SpaceCleanup.PlaneKind.allCases {
                let raw = Int8(wanted.surface.rawValue)
                for wall in detect(minArea: options.minPlaneArea, member: { labels[$0] == raw }) where kind(of: wall.normal) == wanted {
                    candidates.append(Plane(kind: wanted, normal: wall.normal, offset: wall.offset, area: wall.area))
                }
            }
        } else {
            // Geometry alone: the lowest large plane facing up is the floor, the highest facing down
            // the ceiling, upright ones as tall as `minWallHeight` walls (a sofa's back is not).
            let walls = detect(minArea: options.minPlaneArea) { _ in true }
            let floor = walls.filter { kind(of: $0.normal) == .floor && $0.area >= options.minFloorArea }.min { $0.offset < $1.offset }
            let ceiling = walls.filter { kind(of: $0.normal) == .ceiling && $0.area >= options.minFloorArea }.min { $0.offset < $1.offset }
            if let floor { candidates.append(Plane(kind: .floor, normal: floor.normal, offset: floor.offset, area: floor.area)) }
            if let ceiling { candidates.append(Plane(kind: .ceiling, normal: ceiling.normal, offset: ceiling.offset, area: ceiling.area)) }
            for wall in walls where kind(of: wall.normal) == .wall {
                candidates.append(Plane(kind: .wall, normal: wall.normal, offset: wall.offset, area: wall.area))
            }
        }

        // Refit each on its own triangles, robustly; the bigger of two the same goes on.
        let cosine = cos(options.planeAngleDegrees * .pi / 180)
        var planes: [Plane] = []
        for var plane in candidates.sorted(by: { $0.report.area > $1.report.area }) {
            refit(&plane, geometry: geometry, labels: labels, cosine: cosine, tolerance: tolerance)
            guard kind(of: plane.normal) == plane.kind else { continue }
            if labels == nil, plane.kind == .wall,
               height(of: plane, geometry: geometry, cosine: cosine, tolerance: tolerance) < options.minWallHeight { continue }
            let duplicate = planes.contains { other in
                other.kind == plane.kind && dot(other.normal, plane.normal) >= cos(5 * Float.pi / 180)
                    && abs(other.offset - plane.offset) <= 2 * tolerance
            }
            if !duplicate { planes.append(plane) }
            if planes.count == maxPlanes { break }
        }
        let regionPlane = regions(
            geometry: geometry, planes: &planes, labels: labels, cosine: cos(options.regionAngleDegrees * .pi / 180), tolerance: tolerance)
        return Structure(planes: planes, regionPlane: regionPlane)
    }

    /// How tall the plane's own triangles stand: the area-weighted 5th to 95th percentile of their
    /// height (a few strays do not make a sofa's back a wall).
    static func height(of plane: Plane, geometry: TriangleGeometry, cosine: Float, tolerance: Float) -> Float {
        var samples: [(y: Float, area: Float)] = []
        var total: Float = 0
        for t in 0..<geometry.count where geometry.area[t] > 0 && dot(geometry.normal[t], plane.normal) >= cosine
            && abs(plane.distance(geometry.centroid[t])) <= 2 * tolerance {
            samples.append((dot(geometry.centroid[t], up), geometry.area[t]))
            total += geometry.area[t]
        }
        guard total > 0 else { return 0 }
        samples.sort { $0.y < $1.y }
        var low: Float?, high: Float = 0, running: Float = 0
        for sample in samples {
            running += sample.area
            if low == nil, running >= 0.05 * total { low = sample.y }
            if running <= 0.95 * total { high = sample.y }
        }
        return max(0, high - (low ?? high))
    }

    /// Iteratively reweighted least squares (Tukey's biweight) on the triangles facing the plane's
    /// way near it: the noise and the waves average out, the relief and the furniture weigh nothing.
    static func refit(_ plane: inout Plane, geometry: TriangleGeometry, labels: [Int8]?, cosine: Float, tolerance: Float) {
        let raw = Int8(plane.kind.surface.rawValue)
        var sample: [Int] = []
        for t in 0..<geometry.count where geometry.area[t] > 0 && dot(geometry.normal[t], plane.normal) >= cosine {
            if let labels, labels[t] >= 0, labels[t] != raw { continue }
            if abs(plane.distance(geometry.centroid[t])) <= 4 * tolerance { sample.append(t) }
        }
        guard sample.count >= 3 else { return }
        for iteration in 0..<5 {
            let (u, v) = axes(plane.normal)
            let scale = Double((iteration == 0 ? 3 : 2) * tolerance)
            var m = [Double](repeating: 0, count: 9), r = [Double](repeating: 0, count: 3)
            for t in sample {
                let p = geometry.centroid[t]
                let z = Double(dot(plane.normal, p))
                let residual = (z - Double(plane.offset)) / scale
                guard abs(residual) < 1 else { continue }
                let w = Double(geometry.area[t]) * (1 - residual * residual) * (1 - residual * residual)
                let x = Double(dot(u, p)), y = Double(dot(v, p))
                let row = [x, y, 1.0]
                for i in 0..<3 {
                    for j in 0..<3 { m[i * 3 + j] += w * row[i] * row[j] }
                    r[i] += w * row[i] * z
                }
            }
            guard let solution = solve3(m, r) else { return }
            // z = a x + b y + c  ⇔  dot(n − a u − b v, p) = c.
            let tilted = plane.normal - Float(solution[0]) * u - Float(solution[1]) * v
            let size = length(tilted)
            guard size > 0.5, size.isFinite else { return }
            plane.normal = tilted / size
            plane.offset = Float(solution[2]) / size
        }
        plane.report.normal = plane.normal
        plane.report.offset = plane.offset
    }

    /// Splits each plane's triangles (facing its way within `regionAngleDegrees`, the centre within
    /// twice the tolerance τ, the class not another when labelled) into connected regions: neighbours
    /// join when their offsets differ by at most τ/3, so a wave or the noise does not cut a wall but
    /// a step does. A region whose area-weighted mean offset is within τ/2 lies on the plane; one
    /// farther out is relief (a skirting board, a frame: it meets its wall at a step) and keeps its
    /// shape. Per triangle: the plane of its region on a plane, −1 for the rest.
    static func regions(geometry: TriangleGeometry, planes: inout [Plane], labels: [Int8]?, cosine: Float, tolerance: Float) -> [Int] {
        var assigned = [Int32](repeating: -1, count: geometry.count)
        var offset = [Float](repeating: 0, count: geometry.count)
        for t in 0..<geometry.count where geometry.area[t] > 0 {
            var best = (plane: -1, distance: Float.infinity)
            for (i, plane) in planes.enumerated() where dot(geometry.normal[t], plane.normal) >= cosine {
                if let labels, labels[t] >= 0, labels[t] != Int8(plane.kind.surface.rawValue) { continue }
                let d = plane.distance(geometry.centroid[t])
                if abs(d) <= 2 * tolerance, abs(d) < abs(best.distance) { best = (i, d) }
            }
            if best.plane >= 0 {
                assigned[t] = Int32(best.plane)
                offset[t] = best.distance
            }
        }
        let step = tolerance / 3
        var result = [Int](repeating: -1, count: geometry.count)
        var visited = [Bool](repeating: false, count: geometry.count)
        var stack: [Int] = []
        var members: [Int] = []
        for start in 0..<geometry.count where assigned[start] >= 0 && !visited[start] {
            let plane = assigned[start]
            members.removeAll(keepingCapacity: true)
            visited[start] = true
            stack.append(start)
            var area: Float = 0, moment: Float = 0
            while let t = stack.popLast() {
                members.append(t)
                area += geometry.area[t]
                moment += geometry.area[t] * offset[t]
                for n in geometry.neighbours(of: t) where !visited[n] && assigned[n] == plane && abs(offset[n] - offset[t]) <= step {
                    visited[n] = true
                    stack.append(n)
                }
            }
            guard area > 0 else { continue }
            if abs(moment / area) <= tolerance / 2 {
                for t in members { result[t] = Int(plane) }
            } else {
                planes[Int(plane)].report.reliefRegions += 1
                planes[Int(plane)].report.reliefArea += area
            }
        }
        for i in planes.indices { planes[i].report.area = 0 }
        for t in 0..<geometry.count where result[t] >= 0 { planes[result[t]].report.area += geometry.area[t] }
        return result
    }

    // MARK: - Flattening

    struct Moves: Sendable {
        /// Per welded vertex: where it goes, and its new normal (on one plane only), nil: it stays.
        var position: [SIMD3<Float>?]
        var normal: [SIMD3<Float>?]
        var snapped = 0
        var corners = 0
        var eased = 0
        var maxMove: Float = 0
    }

    /// Every vertex of a region on a plane within the tolerance τ of it moves onto it; within τ of
    /// two or three such planes (not parallel), onto their line or point. Between τ and 2τ a vertex
    /// moves part of the way, to `2(|d| − τ)` from the plane: the mapping is continuous, so the edge of
    /// the flattened area is not a step (a hard cut would leave terraces where a wave crosses τ).
    /// Fills each plane's vertex statistics.
    static func flatten(
        welded: WeldedMesh, geometry: TriangleGeometry, planes: [Plane], regionPlane: [Int], tolerance: Float,
        reports: inout [SpaceCleanup.PlaneReport]
    ) -> Moves {
        var moves = Moves(
            position: [SIMD3<Float>?](repeating: nil, count: welded.vertexCount),
            normal: [SIMD3<Float>?](repeating: nil, count: welded.vertexCount))
        var sumBefore = [Double](repeating: 0, count: planes.count)
        var sumAfter = [Double](repeating: 0, count: planes.count)
        for i in reports.indices {
            reports[i].vertices = 0
            reports[i].snapped = 0
        }
        var within = [Int](repeating: 0, count: planes.count)
        let parallel = cos(30 * Float.pi / 180)
        var own: [Int] = []
        for v in 0..<welded.vertexCount {
            own.removeAll(keepingCapacity: true)
            for t in welded.triangles(around: v) {
                let plane = regionPlane[Int(t)]
                if plane >= 0, !own.contains(plane) { own.append(plane) }
            }
            guard !own.isEmpty else { continue }
            let p = welded.positions[v]
            for plane in own {
                let d = planes[plane].distance(p)
                reports[plane].vertices += 1
                sumBefore[plane] += Double(d * d)
                if abs(d) <= tolerance { within[plane] += 1 }
            }
            // The planes it is near; of near-parallel ones, the nearest.
            var near: [Int] = []
            for plane in own.sorted(by: { abs(planes[$0].distance(p)) < abs(planes[$1].distance(p)) })
            where abs(planes[plane].distance(p)) <= 2 * tolerance {
                if near.contains(where: { abs(dot(planes[$0].normal, planes[plane].normal)) >= parallel }) { continue }
                near.append(plane)
            }
            let close = near.filter { abs(planes[$0].distance(p)) <= tolerance }
            var target: SIMD3<Float>?
            switch close.count {
            case 0:
                // Eased: part of the way.
                guard let nearest = near.first else { continue }
                let plane = planes[nearest]
                let d = plane.distance(p)
                let eased = (d > 0 ? 1 : -1) * 2 * (abs(d) - tolerance)
                target = p - (d - eased) * plane.normal
            case 1:
                let plane = planes[close[0]]
                target = p - plane.distance(p) * plane.normal
                moves.normal[v] = plane.normal
            case 2:
                target = line(p, planes[close[0]], planes[close[1]])
            default:
                target = point(planes[close[0]], planes[close[1]], planes[close[2]]) ?? line(p, planes[close[0]], planes[close[1]])
            }
            guard let target, length(target - p) <= 2 * tolerance else {
                moves.normal[v] = nil
                continue
            }
            moves.position[v] = target
            moves.maxMove = max(moves.maxMove, length(target - p))
            if close.isEmpty {
                moves.eased += 1
                continue
            }
            moves.snapped += 1
            if close.count > 1 { moves.corners += 1 }
            for plane in close { reports[plane].snapped += 1 }
        }
        for v in 0..<welded.vertexCount {
            let p = moves.position[v] ?? welded.positions[v]
            var counted: [Int] = []
            for t in welded.triangles(around: v) {
                let plane = regionPlane[Int(t)]
                guard plane >= 0, !counted.contains(plane) else { continue }
                counted.append(plane)
                let d = planes[plane].distance(p)
                sumAfter[plane] += Double(d * d)
            }
        }
        for i in planes.indices where reports[i].vertices > 0 {
            let count = Double(reports[i].vertices)
            reports[i].rmsBefore = Float((sumBefore[i] / count).squareRoot())
            reports[i].rmsAfter = Float((sumAfter[i] / count).squareRoot())
            reports[i].withinTolerance = Float(within[i]) / Float(reports[i].vertices)
        }
        return moves
    }

    /// The point of the line where two planes meet nearest to `p`.
    static func line(_ p: SIMD3<Float>, _ a: Plane, _ b: Plane) -> SIMD3<Float>? {
        let c = dot(a.normal, b.normal)
        let determinant = 1 - c * c
        guard determinant > 1e-3 else { return nil }
        let ra = a.distance(p), rb = b.distance(p)
        let la = (ra - c * rb) / determinant, lb = (rb - c * ra) / determinant
        return p - la * a.normal - lb * b.normal
    }

    /// Where three planes meet.
    static func point(_ a: Plane, _ b: Plane, _ c: Plane) -> SIMD3<Float>? {
        let bc = cross(b.normal, c.normal)
        let determinant = dot(a.normal, bc)
        guard abs(determinant) > 0.3 else { return nil }
        return (a.offset * bc + b.offset * cross(c.normal, a.normal) + c.offset * cross(a.normal, b.normal)) / determinant
    }

    /// Per welded vertex, the planes (bits, index < 64) of the kept triangles around it on a plane.
    static func vertexPlanes(welded: WeldedMesh, regionPlane: [Int], keep: [Bool], planeCount: Int) -> [UInt64] {
        var masks = [UInt64](repeating: 0, count: welded.vertexCount)
        for t in 0..<keep.count where keep[t] && regionPlane[t] >= 0 && regionPlane[t] < maxPlanes {
            for corner in 0..<3 { masks[Int(welded.corners[t * 3 + corner])] |= 1 << UInt64(regionPlane[t]) }
        }
        return masks
    }

    // MARK: - Small linear algebra

    /// Two unit axes in a plane with this normal, `u × v = normal`.
    static func axes(_ normal: SIMD3<Float>) -> (SIMD3<Float>, SIMD3<Float>) {
        var u = cross(up, normal)
        if length(u) < 1e-3 { u = cross(SIMD3<Float>(1, 0, 0), normal) }
        u = normalized(u)
        return (u, cross(normal, u))
    }

    /// Solves the 3 × 3 system `m x = r` (row-major), nil when singular.
    static func solve3(_ m: [Double], _ r: [Double]) -> [Double]? {
        func det(_ a: [Double]) -> Double {
            a[0] * (a[4] * a[8] - a[5] * a[7]) - a[1] * (a[3] * a[8] - a[5] * a[6]) + a[2] * (a[3] * a[7] - a[4] * a[6])
        }
        let d = det(m)
        let scale = m.map(abs).max() ?? 0
        guard scale > 0, abs(d) > 1e-12 * scale * scale * scale else { return nil }
        var result = [Double](repeating: 0, count: 3)
        for column in 0..<3 {
            var replaced = m
            for row in 0..<3 { replaced[row * 3 + column] = r[row] }
            result[column] = det(replaced) / d
        }
        return result
    }
}
