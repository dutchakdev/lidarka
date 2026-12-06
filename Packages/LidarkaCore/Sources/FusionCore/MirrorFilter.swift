import Foundation
import MeshCore

/// The numbers of `MirrorFilter`. Lengths that scale with the scan are in voxels.
public struct MirrorPolicy: Equatable, Sendable {
    /// A wall worth checking has at least this much flat area (m²)…
    public var minWallArea: Float = 0.3
    /// …of triangles facing within this angle of its normal (degrees)…
    public var wallAngleDegrees: Float = 20
    /// …and this close to its plane (voxels).
    public var wallThicknessVoxels: Float = 1.5
    /// At most this many walls are checked, the largest first…
    public var maxWalls = 16
    /// …and only those within this angle of vertical (degrees): mirrors hang on walls, and a
    /// table's top would see the floor and the ceiling as each other's reflection.
    public var maxWallSlopeDegrees: Float = 30
    /// Geometry farther than this behind a wall counts as seen through it (voxels).
    public var behindVoxels: Float = 2
    /// Where the mirror's plane may be relative to the wall it hangs on (voxels, + toward the room):
    /// glass and its mount stand a few centimetres proud. Searched in half-voxel steps.
    public var mirrorOffsetVoxels: ClosedRange<Float> = -2...8
    /// …and how far its plane may tilt from the wall's (degrees): the wall's fit is a little off,
    /// and a mirror is not always flush.
    public var maxTiltDegrees: Float = 6
    /// A reflected triangle matches when there is surface this close (voxels, at least
    /// `minMatchTolerance` metres: what LiDAR measures through a mirror is noisier than the room)…
    public var matchToleranceVoxels: Float = 3
    public var minMatchTolerance: Float = 0.05
    /// …facing the same way within this angle (degrees).
    public var matchAngleDegrees: Float = 60
    /// A triangle is evidence when reflecting it moves it off its own plane by at least this many
    /// match tolerances: surfaces square to the wall (floor, ceiling, side walls) or close to it
    /// land on themselves whatever is behind the wall, so they prove nothing.
    public var evidenceTolerances: Float = 3
    /// A piece behind a wall is a reflection when at least this share of its evidence matches…
    public var minMatchedShare: Float = 0.5
    /// …and it has at least this much evidence (m²).
    public var minEvidenceArea: Float = 0.02
    /// A wall is a mirror when its reflections seen through it match at least this much area in
    /// all (m²).
    public var minMirrorArea: Float = 0.1
    /// Inside a mirror's reflections (their box grown by `reflectionMargin` metres), a piece goes
    /// with this share already, or with less evidence than `minEvidenceArea`.
    public var nearbyMatchedShare: Float = 0.3
    public var reflectionMargin: Float = 0.15
    /// A reflection is never visited: a wall is not checked when the camera was behind it within
    /// its extent grown by this (m), and a piece behind a wall is real when the camera was inside
    /// its box grown by this.
    public var cameraMargin: Float = 0.5
    /// Only pieces seen through the wall, not past its edge, make it a mirror: from the cameras that
    /// had a piece in view (within `viewAngleDegrees` of where they looked, `viewRange` metres away),
    /// the line to it crosses the wall's plane inside the wall's box grown by `windowMargin`
    /// (metres) at least half the time. Once it is one, reflections seen past its edge go too: a
    /// mirror may reach the wall's end.
    public var viewAngleDegrees: Float = 40
    public var viewRange: Float = 6
    public var windowMargin: Float = 0.1
    /// At most this many evidence triangles are tried per offset in the plane search.
    public var offsetSamples = 4000

    public init() {}

    /// The match tolerance in metres for a voxel size.
    public func matchTolerance(voxelSize: Float) -> Float {
        max(matchToleranceVoxels * voxelSize, minMatchTolerance)
    }
}

/// Removes the room a flat mirror shows behind the wall it hangs on.
///
/// LiDAR measures the path a ray travels, so a mirror reads as a hole in its wall with the room
/// reflected behind it: the same at every viewpoint, so fusion keeps it as surface. A doorway into
/// another room looks the same from one view; what tells them apart is that the mirror's room is
/// this room reflected. So, on the welded mesh before simplification:
///
/// 1. **Walls.** Triangles are grouped by normal (a cube-map histogram, greedy peaks), then each
///    group by offset along it; peaks with ≥ `minWallArea` are planes, refitted on their triangles.
///    The normal faces the side the wall was seen from (marching cubes winds toward free space).
/// 2. **Behind.** Triangles more than `behindVoxels` behind a wall, split into connected pieces.
///    A wall the camera stood behind is not checked; a piece with a camera inside its box is real.
/// 3. **Reflection.** Each piece's evidence triangles (see `evidenceTolerances`) are reflected across
///    the mirror plane, the wall moved by an offset searched in `mirrorOffsetVoxels` and refined
///    (tilt ≤ `maxTiltDegrees`), and matched against the surface: within `matchToleranceVoxels`,
///    facing the reflected way.
/// 4. **Removal.** A piece whose evidence matches by ≥ `minMatchedShare` is a reflection. When those
///    seen through the wall match `minMirrorArea`, the wall is a mirror: its reflections go, with
///    weaker pieces among them and the strip between them and the mirror.
///
/// Curved mirrors, glass and a mirror without wall around it are not found (docs/dev/quick-lidar.md).
public enum MirrorFilter {
    /// A wall that had something behind it, and what its reflection test found.
    public struct Wall: Equatable, Sendable {
        /// Unit, toward the side the wall was seen from; the wall is `dot(normal, p) = wallOffset`.
        public var normal: SIMD3<Float>
        public var wallOffset: Float
        /// The wall's flat area (m²) and the area-weighted centre of it.
        public var area: Float
        public var centre: SIMD3<Float>
        /// The best mirror plane found: `dot(mirrorNormal, p) = mirrorOffset`.
        public var mirrorNormal: SIMD3<Float>
        public var mirrorOffset: Float
        /// Evidence behind the wall seen through it and never visited by the camera, and how much
        /// of it the reflection matched (m²).
        public var evidenceArea: Float = 0
        public var matchedArea: Float = 0
        /// The camera stood behind it: not checked.
        public var visited = false
        /// A mirror: its reflections went.
        public var isMirror = false
        public var removedTriangles = 0
        public var removedArea: Float = 0
    }

    public struct Report: Equatable, Sendable {
        /// Walls large enough to be checked.
        public var wallsChecked = 0
        /// Those with geometry behind them, mirrors or not.
        public var walls: [Wall] = []
        public var mirrors: [Wall] { walls.filter(\.isMirror) }
        public var removedTriangles: Int { walls.reduce(0) { $0 + $1.removedTriangles } }

        public init() {}
    }

    /// The mesh without the reflections. `cameras` are the capture's camera poses (camera to world);
    /// without them nothing is removed. The mesh must be welded (marching cubes output is).
    public static func filter(
        _ mesh: TriangleMesh, cameras: [RigidTransform], voxelSize: Float, policy: MirrorPolicy = MirrorPolicy()
    ) -> (mesh: TriangleMesh, report: Report) {
        var report = Report()
        guard !cameras.isEmpty, mesh.triangleCount > 0, voxelSize > 0, voxelSize.isFinite else { return (mesh, report) }
        let faces = Faces(mesh)
        let upright = sin(policy.maxWallSlopeDegrees * .pi / 180)
        let walls = WallFinder.walls(faces, voxelSize: voxelSize, policy: policy).filter { abs($0.normal.y) <= upright }
        report.wallsChecked = walls.count
        guard !walls.isEmpty else { return (mesh, report) }

        let surface = SurfaceGrid(mesh: mesh, radius: policy.matchTolerance(voxelSize: voxelSize))
        let adjacency = VertexTriangles(mesh)
        let positions = cameras.map(\.translation)
        let views = View.sample(cameras)
        var removed = [Bool](repeating: false, count: mesh.triangleCount)
        var scratch = [Int32](repeating: -1, count: mesh.vertexCount)
        for wall in walls {
            if let result = check(
                wall, mesh: mesh, faces: faces, surface: surface, adjacency: adjacency, cameras: positions, views: views,
                voxelSize: voxelSize, policy: policy, removed: &removed, scratch: &scratch)
            {
                report.walls.append(result)
            }
        }
        guard report.removedTriangles > 0 else { return (mesh, report) }
        return (mesh.keepingTriangles { !removed[$0] }, report)
    }

    /// The triangles of `mesh` that `kept` (a subset of it, as `filter` returns) no longer has:
    /// what the filter removed, for `lidarka-replay --mirrors-ply`.
    public static func difference(_ mesh: TriangleMesh, _ kept: TriangleMesh) -> TriangleMesh {
        struct Corners: Hashable {
            var a: SIMD3<Float>, b: SIMD3<Float>, c: SIMD3<Float>
        }
        var remaining = Set<Corners>(minimumCapacity: kept.triangleCount)
        for t in 0..<kept.triangleCount {
            let (a, b, c) = kept.triangle(t)
            remaining.insert(Corners(a: a, b: b, c: c))
        }
        return mesh.keepingTriangles { t in
            let (a, b, c) = mesh.triangle(t)
            return !remaining.contains(Corners(a: a, b: b, c: c))
        }
    }

    // MARK: - One wall

    /// Evidence of one triangle reflected across a plane.
    struct Evidence {
        var area: Float = 0
        var matched: Float = 0

        static func + (lhs: Evidence, rhs: Evidence) -> Evidence {
            Evidence(area: lhs.area + rhs.area, matched: lhs.matched + rhs.matched)
        }
    }

    static func check(
        _ wall: WallFinder.Wall, mesh: TriangleMesh, faces: Faces, surface: SurfaceGrid, adjacency: VertexTriangles,
        cameras: [SIMD3<Float>], views: [View], voxelSize: Float, policy: MirrorPolicy, removed: inout [Bool], scratch: inout [Int32]
    ) -> Wall? {
        let n = wall.normal
        let behindLimit = -policy.behindVoxels * voxelSize
        var behind: [Int32] = []
        for t in 0..<faces.count where !removed[t] && faces.area[t] > 0 {
            if dot(n, faces.centroid[t]) - wall.offset < behindLimit { behind.append(Int32(t)) }
        }
        guard !behind.isEmpty else { return nil }
        var result = Wall(normal: n, wallOffset: wall.offset, area: wall.area, centre: wall.centre, mirrorNormal: n, mirrorOffset: wall.offset)

        // The room behind the wall was visited: what is there may all be real.
        let camerasBehind = cameras.filter { dot(n, $0) - wall.offset < behindLimit }
        let reach = (lower: wall.lower - policy.cameraMargin, upper: wall.upper + policy.cameraMargin)
        if camerasBehind.contains(where: { camera in
            let foot = camera - (dot(n, camera) - wall.offset) * n
            return all(foot .>= reach.lower) && all(foot .<= reach.upper)
        }) {
            result.visited = true
            return result
        }

        // Connected pieces behind the wall. Those the camera stood among are real. The rest place the
        // mirror's plane, but only those seen through the wall (not past its edge) decide whether it
        // holds a mirror.
        let pieces = Pieces(mesh: mesh, faces: faces, triangles: behind, parent: &scratch)
        var eligible = [Bool](repeating: true, count: pieces.count)
        var through = [Bool](repeating: false, count: pieces.count)
        let window = (lower: wall.lower - policy.windowMargin, upper: wall.upper + policy.windowMargin)
        for piece in 0..<pieces.count {
            let lower = pieces.lower[piece] - policy.cameraMargin, upper = pieces.upper[piece] + policy.cameraMargin
            if camerasBehind.contains(where: { all($0 .>= lower) && all($0 .<= upper) }) {
                eligible[piece] = false
            } else {
                through[piece] = seenThrough(
                    pieces.members(of: piece), pieces: pieces, faces: faces, wall: wall, window: window, views: views, policy: policy)
            }
        }
        guard through.contains(true) else { return nil }
        let candidates = pieces.triangles.indices.filter { eligible[Int(pieces.pieceOf[$0])] }

        // The mirror's plane: the wall moved along its normal to where reflections match best, in
        // whole voxels first, then in half voxels around the best; then refined.
        let reflector = Reflector(
            minCosine: cos(policy.matchAngleDegrees * .pi / 180),
            evidenceDisplacement: policy.evidenceTolerances * surface.radius)
        let stride = max(1, candidates.count / max(1, policy.offsetSamples))
        let sample = Swift.stride(from: 0, to: candidates.count, by: stride).map { Int(pieces.triangles[candidates[$0]]) }
        var tried: [Float: Float] = [:]
        func matched(atStep step: Float) -> Float {
            if let known = tried[step] { return known }
            let offset = wall.offset + step * voxelSize
            let value = sample.reduce(Float(0)) { $0 + reflector.evidence(of: $1, faces: faces, normal: n, offset: offset, surface: surface).matched }
            tried[step] = value
            return value
        }
        let range = policy.mirrorOffsetVoxels
        var bestStep = range.lowerBound
        for step in Swift.stride(from: range.lowerBound, through: range.upperBound, by: 1) where matched(atStep: step) > matched(atStep: bestStep) {
            bestStep = step
        }
        for step in [bestStep - 0.5, bestStep + 0.5] where range.contains(step) && matched(atStep: step) > matched(atStep: bestStep) {
            bestStep = step
        }
        let plane = refine(
            MirrorPlane(normal: n, offset: wall.offset + bestStep * voxelSize), samples: sample, faces: faces, surface: surface,
            reflector: reflector, wall: wall, shifts: range.lowerBound * voxelSize...range.upperBound * voxelSize, maxTilt: policy.maxTiltDegrees)
        result.mirrorNormal = plane.normal
        result.mirrorOffset = plane.offset

        // Every eligible piece at that plane.
        var evidence = [Evidence](repeating: Evidence(), count: pieces.count)
        for slot in pieces.triangles.indices where eligible[Int(pieces.pieceOf[slot])] {
            let piece = Int(pieces.pieceOf[slot])
            evidence[piece] = evidence[piece] + reflector.evidence(
                of: Int(pieces.triangles[slot]), faces: faces, normal: plane.normal, offset: plane.offset, surface: surface)
        }
        // Reflections: pieces whose evidence matches. Those seen through the wall make it a mirror;
        // then those seen past its edge go too (a mirror reaching the wall's end).
        var reflections = [Bool](repeating: false, count: pieces.count)
        var matchedThrough: Float = 0
        for piece in 0..<pieces.count where eligible[piece] {
            let e = evidence[piece]
            if through[piece] {
                result.evidenceArea += e.area
                result.matchedArea += e.matched
            }
            guard e.area >= policy.minEvidenceArea, e.matched >= policy.minMatchedShare * e.area else { continue }
            reflections[piece] = true
            if through[piece] { matchedThrough += e.matched }
        }
        guard result.evidenceArea > 0 else { return nil }  // nothing behind it would prove anything
        guard matchedThrough >= policy.minMirrorArea else { return result }
        result.isMirror = true

        // Among the reflections, pieces need less: a weaker match, or nothing to prove either way
        // (a shelf's top, a patch of the reflected floor).
        var lower = SIMD3<Float>(repeating: .greatestFiniteMagnitude), upper = -lower
        for piece in 0..<pieces.count where reflections[piece] {
            lower = pointwiseMin(lower, pieces.lower[piece])
            upper = pointwiseMax(upper, pieces.upper[piece])
        }
        lower -= policy.reflectionMargin
        upper += policy.reflectionMargin
        for piece in 0..<pieces.count where eligible[piece] && !reflections[piece] {
            let e = evidence[piece]
            guard e.area < policy.minEvidenceArea || e.matched >= policy.nearbyMatchedShare * e.area else { continue }
            if all(pieces.lower[piece] .>= lower) && all(pieces.upper[piece] .<= upper) { reflections[piece] = true }
        }

        // Remove the reflections, then the strip between them and the mirror (behind the mirror's
        // plane, not yet behind the wall, not the wall itself).
        var queue: [Int32] = []
        for slot in pieces.triangles.indices where reflections[Int(pieces.pieceOf[slot])] {
            let t = Int(pieces.triangles[slot])
            removed[t] = true
            queue.append(Int32(t))
        }
        let thickness = policy.wallThicknessVoxels * voxelSize
        // Never farther into the room than the mirror may stand.
        let stripLimit = policy.mirrorOffsetVoxels.upperBound * voxelSize
        let wallCosine = cos(policy.wallAngleDegrees * .pi / 180)
        func inStrip(_ t: Int) -> Bool {
            let p = faces.centroid[t]
            let fromWall = dot(n, p) - wall.offset
            guard dot(plane.normal, p) - plane.offset < 0, fromWall >= behindLimit, fromWall <= stripLimit else { return false }
            let onWall = abs(fromWall) <= thickness && dot(faces.normal[t], n) >= wallCosine
            return !onWall
        }
        var head = 0
        while head < queue.count {
            let t = Int(queue[head])
            head += 1
            for corner in 0..<3 {
                for other in adjacency.triangles(of: Int(mesh.indices[3 * t + corner])) where !removed[Int(other)] && inStrip(Int(other)) {
                    removed[Int(other)] = true
                    queue.append(other)
                }
            }
        }
        result.removedTriangles = queue.count
        result.removedArea = queue.reduce(0) { $0 + faces.area[Int($1)] }
        return result
    }

    /// A plane `dot(normal, p) = offset`.
    struct MirrorPlane {
        var normal: SIMD3<Float>
        var offset: Float
    }

    /// The plane that reflects the samples onto the surface best: point-to-plane ICP on the
    /// reflection, with correspondences searched in a shrinking radius. The normal stays within
    /// `maxTilt` degrees of the wall's, and the plane within `shifts` of the wall at its centre.
    static func refine(
        _ start: MirrorPlane, samples: [Int], faces: Faces, surface: SurfaceGrid, reflector: Reflector,
        wall: WallFinder.Wall, shifts: ClosedRange<Float>, maxTilt: Float
    ) -> MirrorPlane {
        let wallNormal = wall.normal
        guard !samples.isEmpty else { return start }
        // Rotations turn the plane about a point among the samples, not about the world's origin.
        var pivot = samples.reduce(SIMD3<Float>.zero) { $0 + faces.centroid[$1] } / Float(samples.count)
        pivot -= (dot(start.normal, pivot) - start.offset) * start.normal
        var n = start.normal
        var h: Float = 0
        let minTiltCosine = cos(maxTilt * .pi / 180)
        for scale: Float in [3, 2, 1.4, 1, 1] {
            let radius = surface.radius * scale
            let helper: SIMD3<Float> = abs(n.x) < 0.9 ? SIMD3(1, 0, 0) : SIMD3(0, 1, 0)
            let e1 = normalized(cross(n, helper)), e2 = cross(n, e1)
            var ata = [Float](repeating: 0, count: 9), atb = SIMD3<Float>.zero
            var pairs = 0
            for t in samples {
                let p = faces.centroid[t] - pivot, m = faces.normal[t]
                let distance = dot(n, p) - h
                guard 2 * abs(distance * dot(m, n)) >= reflector.evidenceDisplacement else { continue }
                let reflected = p - 2 * distance * n
                let reflectedNormal = m - 2 * dot(m, n) * n
                guard let hit = surface.nearest(to: reflected + pivot, normal: reflectedNormal, minCosine: reflector.minCosine, within: radius)
                else { continue }
                let q = hit.point - pivot, mq = hit.normal
                let residual = dot(reflected - q, mq)
                let nm = dot(n, mq)
                let gradient = -2 * nm * p - 2 * distance * mq
                let row = SIMD3(dot(gradient, e1), dot(gradient, e2), 2 * nm)
                let w = faces.area[t]
                for i in 0..<3 {
                    for j in 0..<3 { ata[3 * i + j] += w * row[i] * row[j] }
                }
                atb += w * residual * row
                pairs += 1
            }
            guard pairs >= 20, let step = solve3(ata, -atb) else { break }
            let candidate = normalized(n + step.x * e1 + step.y * e2)
            let shift = dot(candidate, pivot) + h + step.z - dot(candidate, wall.centre)
            guard dot(candidate, wallNormal) >= minTiltCosine, step.z.isFinite, shifts.contains(shift) else { break }
            n = candidate
            h += step.z
        }
        return MirrorPlane(normal: n, offset: dot(n, pivot) + h)
    }

    /// Solves the symmetric 3×3 system `a · x = b` (row-major), lightly damped; nil when singular.
    static func solve3(_ a: [Float], _ b: SIMD3<Float>) -> SIMD3<Float>? {
        let trace = a[0] + a[4] + a[8]
        guard trace > 0, trace.isFinite else { return nil }
        let damping = trace * 1e-6
        let m00 = Double(a[0] + damping), m01 = Double(a[1]), m02 = Double(a[2])
        let m10 = Double(a[3]), m11 = Double(a[4] + damping), m12 = Double(a[5])
        let m20 = Double(a[6]), m21 = Double(a[7]), m22 = Double(a[8] + damping)
        let det = m00 * (m11 * m22 - m12 * m21) - m01 * (m10 * m22 - m12 * m20) + m02 * (m10 * m21 - m11 * m20)
        guard abs(det) > 1e-30, det.isFinite else { return nil }
        let bx = Double(b.x), by = Double(b.y), bz = Double(b.z)
        let x = (bx * (m11 * m22 - m12 * m21) - m01 * (by * m22 - m12 * bz) + m02 * (by * m21 - m11 * bz)) / det
        let y = (m00 * (by * m22 - m12 * bz) - bx * (m10 * m22 - m12 * m20) + m02 * (m10 * bz - by * m20)) / det
        let z = (m00 * (m11 * bz - by * m21) - m01 * (m10 * bz - by * m20) + bx * (m10 * m21 - m11 * m20)) / det
        let result = SIMD3<Float>(Float(x), Float(y), Float(z))
        return result.x.isFinite && result.y.isFinite && result.z.isFinite ? result : nil
    }

    /// A camera for the visibility test: where it was and where it looked.
    struct View {
        var position: SIMD3<Float>
        var forward: SIMD3<Float>

        /// At most `limit` of the poses, evenly spread.
        static func sample(_ poses: [RigidTransform], limit: Int = 128) -> [View] {
            let stride = max(1, (poses.count + limit - 1) / limit)
            return Swift.stride(from: 0, to: poses.count, by: stride).map { View(position: poses[$0].translation, forward: poses[$0].forward) }
        }
    }

    /// Whether a piece behind the wall was seen through it (a reflection in it or a doorway) rather
    /// than past its edge: from the views that had the piece's triangles in sight, the lines to them
    /// cross the wall's plane inside `window` at least half the time.
    static func seenThrough(
        _ members: ArraySlice<Int32>, pieces: Pieces, faces: Faces, wall: WallFinder.Wall,
        window: (lower: SIMD3<Float>, upper: SIMD3<Float>), views: [View], policy: MirrorPolicy
    ) -> Bool {
        let n = wall.normal
        let cosine = cos(policy.viewAngleDegrees * .pi / 180)
        let samples = 16
        let stride = max(1, members.count / samples)
        var inside = 0, outside = 0
        for slot in Swift.stride(from: members.startIndex, to: members.endIndex, by: stride) {
            let p = faces.centroid[Int(pieces.triangles[Int(members[slot])])]
            let behind = dot(n, p) - wall.offset
            for view in views {
                let front = dot(n, view.position) - wall.offset
                guard front > 0 else { continue }
                let ray = p - view.position
                let distance = length(ray)
                guard distance > 0, distance <= policy.viewRange, dot(ray, view.forward) >= cosine * distance else { continue }
                let crossing = view.position + ray * (front / (front - behind))
                if all(crossing .>= window.lower) && all(crossing .<= window.upper) { inside += 1 } else { outside += 1 }
            }
        }
        return inside > 0 && inside >= outside
    }

    /// Reflects triangles across a plane and looks for the surface they should land on.
    struct Reflector {
        var minCosine: Float
        var evidenceDisplacement: Float

        @inline(__always)
        func evidence(of t: Int, faces: Faces, normal n: SIMD3<Float>, offset: Float, surface: SurfaceGrid) -> Evidence {
            let p = faces.centroid[t], m = faces.normal[t]
            let distance = dot(n, p) - offset
            // How far the reflection moves the triangle off its own plane.
            guard 2 * abs(distance * dot(m, n)) >= evidenceDisplacement else { return Evidence() }
            let area = faces.area[t]
            let reflected = p - 2 * distance * n
            let reflectedNormal = m - 2 * dot(m, n) * n
            let hit = surface.contains(near: reflected, normal: reflectedNormal, minCosine: minCosine)
            return Evidence(area: area, matched: hit ? area : 0)
        }
    }
}

// MARK: - Mesh data

/// Per-triangle area, unit normal and centroid.
struct Faces {
    var area: [Float]
    var normal: [SIMD3<Float>]
    var centroid: [SIMD3<Float>]
    var count: Int { area.count }

    init(_ mesh: TriangleMesh) {
        let count = mesh.triangleCount
        area = [Float](repeating: 0, count: count)
        normal = [SIMD3<Float>](repeating: .zero, count: count)
        centroid = [SIMD3<Float>](repeating: .zero, count: count)
        for t in 0..<count {
            let (a, b, c) = mesh.triangle(t)
            let doubled = cross(b - a, c - a)
            let size = length(doubled)
            centroid[t] = (a + b + c) / 3
            guard size > 0, size.isFinite else { continue }
            area[t] = size / 2
            normal[t] = doubled / size
        }
    }
}

/// The triangles around each vertex (CSR).
struct VertexTriangles {
    var starts: [Int32]
    var items: [Int32]

    init(_ mesh: TriangleMesh) {
        var counts = [Int32](repeating: 0, count: mesh.vertexCount + 1)
        for index in mesh.indices { counts[Int(index) + 1] += 1 }
        for v in 0..<mesh.vertexCount { counts[v + 1] += counts[v] }
        starts = counts
        var fill = counts
        items = [Int32](repeating: 0, count: mesh.indices.count)
        for (corner, index) in mesh.indices.enumerated() {
            items[Int(fill[Int(index)])] = Int32(corner / 3)
            fill[Int(index)] += 1
        }
    }

    @inline(__always)
    func triangles(of vertex: Int) -> ArraySlice<Int32> {
        items[Int(starts[vertex])..<Int(starts[vertex + 1])]
    }
}

/// Connected pieces (through shared vertices) of a set of triangles, with their boxes.
struct Pieces {
    /// The triangles, and the piece of each (same order).
    var triangles: [Int32]
    var pieceOf: [Int32]
    var lower: [SIMD3<Float>] = []
    var upper: [SIMD3<Float>] = []
    /// Slots (indices into `triangles`) grouped by piece: piece `i` owns `order[starts[i]..<starts[i + 1]]`.
    private var order: [Int32] = []
    private var starts: [Int32] = []
    var count: Int { lower.count }

    func members(of piece: Int) -> ArraySlice<Int32> {
        order[Int(starts[piece])..<Int(starts[piece + 1])]
    }

    /// `parent` is scratch space, one entry per vertex, all −1; it is left that way.
    init(mesh: TriangleMesh, faces: Faces, triangles: [Int32], parent: inout [Int32]) {
        self.triangles = triangles
        func find(_ x: Int32) -> Int32 {
            var x = x
            while parent[Int(x)] != x {
                let grand = parent[Int(parent[Int(x)])]
                parent[Int(x)] = grand
                x = grand
            }
            return x
        }
        for t in triangles {
            for corner in 0..<3 {
                let v = Int(mesh.indices[3 * Int(t) + corner])
                if parent[v] < 0 { parent[v] = Int32(v) }
            }
            let a = find(Int32(mesh.indices[3 * Int(t)]))
            for corner in 1..<3 {
                let b = find(Int32(mesh.indices[3 * Int(t) + corner]))
                if a != b { parent[Int(b)] = a }
            }
        }
        var rootOf = [Int32](repeating: 0, count: triangles.count)
        for (slot, t) in triangles.enumerated() { rootOf[slot] = find(Int32(mesh.indices[3 * Int(t)])) }
        var pieceOfRoot: [Int32: Int32] = [:]
        pieceOf = [Int32](repeating: 0, count: triangles.count)
        for (slot, t) in triangles.enumerated() {
            let root = rootOf[slot]
            let piece: Int32
            if let known = pieceOfRoot[root] {
                piece = known
            } else {
                piece = Int32(lower.count)
                pieceOfRoot[root] = piece
                lower.append(SIMD3(repeating: .greatestFiniteMagnitude))
                upper.append(SIMD3(repeating: -.greatestFiniteMagnitude))
            }
            pieceOf[slot] = piece
            let c = faces.centroid[Int(t)]
            lower[Int(piece)] = pointwiseMin(lower[Int(piece)], c)
            upper[Int(piece)] = pointwiseMax(upper[Int(piece)], c)
        }
        for t in triangles {
            for corner in 0..<3 { parent[Int(mesh.indices[3 * Int(t) + corner])] = -1 }
        }
        starts = [Int32](repeating: 0, count: lower.count + 1)
        for piece in pieceOf { starts[Int(piece) + 1] += 1 }
        for i in 0..<lower.count { starts[i + 1] += starts[i] }
        var fill = starts
        order = [Int32](repeating: 0, count: triangles.count)
        for (slot, piece) in pieceOf.enumerated() {
            order[Int(fill[Int(piece)])] = Int32(slot)
            fill[Int(piece)] += 1
        }
    }
}

/// Cell coordinates → slots, open addressing (the grid's lookups are its hot loop).
struct CellTable {
    private var keys: [UInt64]
    private var values: [Int32]
    private let mask: Int
    private(set) var count = 0
    static let empty = UInt64.max

    init(minimumCapacity: Int) {
        var capacity = 16
        while capacity < minimumCapacity * 2 { capacity <<= 1 }
        keys = [UInt64](repeating: Self.empty, count: capacity)
        values = [Int32](repeating: -1, count: capacity)
        mask = capacity - 1
    }

    @inline(__always)
    static func key(_ c: SIMD3<Int32>) -> UInt64 {
        let field: UInt64 = (1 << 21) - 1
        return (UInt64(bitPattern: Int64(c.x)) & field) | (UInt64(bitPattern: Int64(c.y)) & field) << 21
            | (UInt64(bitPattern: Int64(c.z)) & field) << 42
    }

    @inline(__always)
    private func home(_ key: UInt64) -> Int {
        Int(truncatingIfNeeded: (key &* 0x9E37_79B9_7F4A_7C15) >> 32) & mask
    }

    @inline(__always)
    func value(_ key: UInt64) -> Int32? {
        var i = home(key)
        while true {
            let k = keys[i]
            if k == key { return values[i] }
            if k == Self.empty { return nil }
            i = (i + 1) & mask
        }
    }

    /// The key's slot, inserting `next` when it is new (the table never fills: capacity ≥ 2 × keys).
    @inline(__always)
    mutating func slot(_ key: UInt64, orInsert next: Int32) -> (slot: Int32, inserted: Bool) {
        var i = home(key)
        while true {
            let k = keys[i]
            if k == key { return (values[i], false) }
            if k == Self.empty {
                keys[i] = key
                values[i] = next
                count += 1
                return (next, true)
            }
            i = (i + 1) & mask
        }
    }
}

/// The mesh's vertices with smooth normals in a hash of cubic cells, for "is there surface here".
/// Cells are twice the search radius, so a query looks at the 2 × 2 × 2 cells nearest to it.
struct SurfaceGrid {
    let cell: Float
    let radius: Float
    private var table: CellTable
    private var starts: [Int32] = []
    private var points: [SIMD3<Float>] = []
    private var normals: [SIMD3<Float>] = []

    init(mesh: TriangleMesh, radius: Float) {
        self.radius = radius
        cell = 2 * radius
        // Area-weighted vertex normals.
        var sums = [SIMD3<Float>](repeating: .zero, count: mesh.vertexCount)
        for t in 0..<mesh.triangleCount {
            let ia = Int(mesh.indices[3 * t]), ib = Int(mesh.indices[3 * t + 1]), ic = Int(mesh.indices[3 * t + 2])
            let a = mesh.positions[ia]
            let weighted = cross(mesh.positions[ib] - a, mesh.positions[ic] - a)
            sums[ia] += weighted
            sums[ib] += weighted
            sums[ic] += weighted
        }
        table = CellTable(minimumCapacity: mesh.vertexCount)
        var slots = [Int32](repeating: 0, count: mesh.vertexCount)
        var counts: [Int32] = []
        for (v, p) in mesh.positions.enumerated() {
            let (slot, inserted) = table.slot(CellTable.key(Self.coordinate(p, cell: cell)), orInsert: Int32(counts.count))
            slots[v] = slot
            if inserted { counts.append(1) } else { counts[Int(slot)] += 1 }
        }
        starts = [Int32](repeating: 0, count: counts.count + 1)
        for s in 0..<counts.count { starts[s + 1] = starts[s] + counts[s] }
        var fill = starts
        points = [SIMD3<Float>](repeating: .zero, count: mesh.vertexCount)
        normals = [SIMD3<Float>](repeating: .zero, count: mesh.vertexCount)
        for v in 0..<mesh.vertexCount {
            let at = Int(fill[Int(slots[v])])
            fill[Int(slots[v])] += 1
            points[at] = mesh.positions[v]
            normals[at] = normalized(sums[v])
        }
    }

    @inline(__always)
    static func coordinate(_ p: SIMD3<Float>, cell: Float) -> SIMD3<Int32> {
        let scaled = (p / cell).rounded(.down)
        return SIMD3(Int32(clamping: Int(scaled.x)), Int32(clamping: Int(scaled.y)), Int32(clamping: Int(scaled.z)))
    }

    /// The vertex nearest to `point` within `within` (any distance) whose normal is within the
    /// angle of `normal`: its position and normal.
    func nearest(to point: SIMD3<Float>, normal: SIMD3<Float>, minCosine: Float, within: Float) -> (point: SIMD3<Float>, normal: SIMD3<Float>)? {
        guard point.x.isFinite, point.y.isFinite, point.z.isFinite, abs(point.x) < 1e5, abs(point.y) < 1e5, abs(point.z) < 1e5
        else { return nil }
        let lower = Self.coordinate(point - within, cell: cell), upper = Self.coordinate(point + within, cell: cell)
        var best: (point: SIMD3<Float>, normal: SIMD3<Float>)?
        var best2 = within * within
        for z in lower.z...upper.z {
            for y in lower.y...upper.y {
                for x in lower.x...upper.x {
                    guard let slot = table.value(CellTable.key(SIMD3(x, y, z))) else { continue }
                    for i in Int(starts[Int(slot)])..<Int(starts[Int(slot) + 1]) {
                        let d = points[i] - point
                        let d2 = dot(d, d)
                        if d2 <= best2 && dot(normals[i], normal) >= minCosine {
                            best2 = d2
                            best = (points[i], normals[i])
                        }
                    }
                }
            }
        }
        return best
    }

    /// Whether a vertex lies within `radius` of `point` with its normal within the angle of `normal`.
    func contains(near point: SIMD3<Float>, normal: SIMD3<Float>, minCosine: Float) -> Bool {
        guard point.x.isFinite, point.y.isFinite, point.z.isFinite, abs(point.x) < 1e5, abs(point.y) < 1e5, abs(point.z) < 1e5
        else { return false }
        // The cell holding `point` and its neighbour on the near side along each axis.
        let scaled = point / cell
        let base = (scaled - 0.5).rounded(.down)
        let corner = SIMD3<Int32>(Int32(base.x), Int32(base.y), Int32(base.z))
        let radius2 = radius * radius
        for bits in 0..<8 {
            let c = corner &+ SIMD3<Int32>(Int32(bits & 1), Int32(bits >> 1 & 1), Int32(bits >> 2 & 1))
            guard let slot = table.value(CellTable.key(c)) else { continue }
            for i in Int(starts[Int(slot)])..<Int(starts[Int(slot) + 1]) {
                let d = points[i] - point
                if dot(d, d) <= radius2 && dot(normals[i], normal) >= minCosine { return true }
            }
        }
        return false
    }
}

// MARK: - Walls

/// Large flat surfaces of a mesh: walls, floors, doors, cabinet fronts.
enum WallFinder {
    struct Wall: Equatable {
        /// Unit, toward the side the surface was seen from; the plane is `dot(normal, p) = offset`.
        var normal: SIMD3<Float>
        var offset: Float
        var area: Float
        /// The area-weighted centre of its triangles and their box.
        var centre: SIMD3<Float>
        var lower: SIMD3<Float>
        var upper: SIMD3<Float>
    }

    /// Cube-map cells per face side for the normal histogram (~7.5° each).
    static let grid = 12
    /// Normal groups looked at, the most area first.
    static let maxDirections = 12

    static func walls(_ faces: Faces, voxelSize: Float, policy: MirrorPolicy) -> [Wall] {
        let cosine = cos(policy.wallAngleDegrees * .pi / 180)
        let thickness = policy.wallThicknessVoxels * voxelSize
        var free = faces.area.map { $0 > 0 }
        var walls: [Wall] = []
        for _ in 0..<maxDirections {
            var histogram = [Float](repeating: 0, count: 6 * grid * grid)
            for t in 0..<faces.count where free[t] { histogram[bin(faces.normal[t])] += faces.area[t] }
            guard let peak = histogram.indices.max(by: { histogram[$0] < histogram[$1] }), histogram[peak] > 0 else { break }
            // The group's direction: the mean normal near the peak, twice.
            var direction = centre(of: peak)
            for _ in 0..<2 {
                var sum = SIMD3<Float>.zero
                for t in 0..<faces.count where free[t] && dot(faces.normal[t], direction) >= cosine {
                    sum += faces.normal[t] * faces.area[t]
                }
                let refined = normalized(sum)
                if refined == .zero { break }
                direction = refined
            }
            var members: [Int] = []
            var area: Float = 0
            for t in 0..<faces.count where free[t] && dot(faces.normal[t], direction) >= cosine {
                free[t] = false
                members.append(t)
                area += faces.area[t]
            }
            if members.isEmpty {
                // The mean drifted off its own peak: drop the peak's cell and go on.
                for t in 0..<faces.count where free[t] && bin(faces.normal[t]) == peak { free[t] = false }
            }
            guard area >= policy.minWallArea else { continue }
            walls += planes(in: members, direction: direction, faces: faces, voxelSize: voxelSize, thickness: thickness, policy: policy)
        }
        return Array(walls.sorted { $0.area > $1.area }.prefix(policy.maxWalls))
    }

    /// Planes among triangles facing one way: peaks of their area along the direction.
    static func planes(
        in members: [Int], direction: SIMD3<Float>, faces: Faces, voxelSize: Float, thickness: Float, policy: MirrorPolicy
    ) -> [Wall] {
        let offsets = members.map { dot(direction, faces.centroid[$0]) }
        guard let lowest = offsets.min(), let highest = offsets.max(), (highest - lowest).isFinite else { return [] }
        let count = Int((highest - lowest) / voxelSize) + 1
        guard count > 0, count < 1_000_000 else { return [] }
        var histogram = [Float](repeating: 0, count: count)
        for (i, t) in members.enumerated() { histogram[min(count - 1, Int((offsets[i] - lowest) / voxelSize))] += faces.area[t] }
        let window = (0..<count).map { i in histogram[max(0, i - 1)...min(count - 1, i + 1)].reduce(0, +) }
        var peaks: [Int] = []
        let separation = Int((4 * thickness / voxelSize).rounded(.up))
        for i in window.indices.sorted(by: { window[$0] > window[$1] }) {
            guard window[i] >= policy.minWallArea else { break }
            if peaks.contains(where: { abs($0 - i) <= separation }) { continue }
            peaks.append(i)
        }
        return peaks.compactMap { peak in
            let level = lowest + (Float(peak) + 0.5) * voxelSize
            var normalSum = SIMD3<Float>.zero
            var inliers: [Int] = []
            for (i, t) in members.enumerated() where abs(offsets[i] - level) <= thickness {
                normalSum += faces.normal[t] * faces.area[t]
                inliers.append(t)
            }
            let normal = normalized(normalSum)
            guard normal != .zero else { return nil }
            var area: Float = 0, centre = SIMD3<Float>.zero
            var lower = SIMD3<Float>(repeating: .greatestFiniteMagnitude), upper = -lower
            for t in inliers {
                area += faces.area[t]
                centre += faces.area[t] * faces.centroid[t]
                lower = pointwiseMin(lower, faces.centroid[t])
                upper = pointwiseMax(upper, faces.centroid[t])
            }
            guard area >= policy.minWallArea else { return nil }
            centre /= area
            return Wall(normal: normal, offset: dot(normal, centre), area: area, centre: centre, lower: lower, upper: upper)
        }
    }

    /// The cube-map cell of a unit vector.
    static func bin(_ n: SIMD3<Float>) -> Int {
        let a = SIMD3(abs(n.x), abs(n.y), abs(n.z))
        let axis = a.x >= a.y && a.x >= a.z ? 0 : (a.y >= a.z ? 1 : 2)
        let major = n[axis]
        guard major != 0 else { return 0 }
        let face = axis * 2 + (major < 0 ? 1 : 0)
        let u = n[(axis + 1) % 3] / abs(major), v = n[(axis + 2) % 3] / abs(major)
        let iu = min(grid - 1, max(0, Int((u + 1) * 0.5 * Float(grid))))
        let iv = min(grid - 1, max(0, Int((v + 1) * 0.5 * Float(grid))))
        return (face * grid + iv) * grid + iu
    }

    /// The unit vector at the centre of a cube-map cell.
    static func centre(of bin: Int) -> SIMD3<Float> {
        let iu = bin % grid, iv = (bin / grid) % grid, face = bin / (grid * grid)
        let axis = face / 2
        let sign: Float = face % 2 == 0 ? 1 : -1
        var v = SIMD3<Float>.zero
        v[axis] = sign
        v[(axis + 1) % 3] = (Float(iu) + 0.5) / Float(grid) * 2 - 1
        v[(axis + 2) % 3] = (Float(iv) + 0.5) / Float(grid) * 2 - 1
        return normalized(v)
    }
}

extension TriangleMesh {
    /// The triangles `keep` says yes to, with unused vertices dropped (positions only).
    func keepingTriangles(_ keep: (Int) -> Bool) -> TriangleMesh {
        var remap = [Int32](repeating: -1, count: vertexCount)
        var kept: [SIMD3<Float>] = []
        var list: [UInt32] = []
        list.reserveCapacity(indices.count)
        for t in 0..<triangleCount where keep(t) {
            for corner in 0..<3 {
                let v = Int(indices[3 * t + corner])
                if remap[v] < 0 {
                    remap[v] = Int32(kept.count)
                    kept.append(positions[v])
                }
                list.append(UInt32(remap[v]))
            }
        }
        return (try? TriangleMesh(positions: kept, indices: list)) ?? self
    }
}
