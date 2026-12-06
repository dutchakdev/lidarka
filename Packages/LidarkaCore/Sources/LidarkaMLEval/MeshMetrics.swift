import Foundation
import FusionCore
import MeshCore

// FusionCore's vector helpers are internal; these are this module's own.
@inline(__always) func vdot(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float { (a * b).sum() }
@inline(__always) func vcross(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> {
    SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
}
@inline(__always) func vlength(_ a: SIMD3<Float>) -> Float { vdot(a, a).squareRoot() }
@inline(__always) func vnormalize(_ a: SIMD3<Float>) -> SIMD3<Float> {
    let l = vlength(a)
    return l > 0 ? a / l : .zero
}

/// Size and openness of a surface: area, and the boundary (edges with one triangle) that holes and
/// ragged borders leave.
public struct SurfaceStats: Equatable, Sendable {
    public var triangles = 0
    public var vertices = 0
    /// m².
    public var area: Double = 0
    public var boundaryEdges = 0
    /// m.
    public var boundaryLength: Double = 0

    public init() {}

    /// The mesh must be welded (marching cubes output is).
    public init(_ mesh: TriangleMesh) {
        triangles = mesh.triangleCount
        vertices = mesh.vertexCount
        var keys = [UInt64]()
        keys.reserveCapacity(mesh.indices.count)
        for t in 0..<mesh.triangleCount {
            let i = mesh.indices[3 * t], j = mesh.indices[3 * t + 1], k = mesh.indices[3 * t + 2]
            let a = mesh.positions[Int(i)], b = mesh.positions[Int(j)], c = mesh.positions[Int(k)]
            area += Double(vlength(vcross(b - a, c - a))) / 2
            for (p, q) in [(i, j), (j, k), (k, i)] {
                keys.append(UInt64(Swift.min(p, q)) << 32 | UInt64(Swift.max(p, q)))
            }
        }
        keys.sort()
        var start = 0
        while start < keys.count {
            var end = start + 1
            while end < keys.count && keys[end] == keys[start] { end += 1 }
            if end - start == 1 {
                boundaryEdges += 1
                let p = mesh.positions[Int(keys[start] >> 32)], q = mesh.positions[Int(keys[start] & 0xFFFF_FFFF)]
                boundaryLength += Double(vlength(q - p))
            }
            start = end
        }
    }

    /// Boundary metres per square metre of surface: more holes and tatters, higher.
    public var boundaryPerArea: Double { area > 0 ? boundaryLength / area : 0 }
}

/// A large flat region of a reference mesh (a wall, the floor, a counter top): the plane and the cells
/// of a grid in it that the region covers, eroded by one cell so its edges and corners stay out.
public struct ReferencePlane: Sendable {
    public var normal: SIMD3<Float>
    /// `normal · x = offset` on the plane.
    public var offset: Float
    public var axes: (SIMD3<Float>, SIMD3<Float>)
    public var cellSize: Float
    public var cells: Set<SIMD2<Int32>>

    public var area: Float { Float(cells.count) * cellSize * cellSize }

    @inline(__always) public func distance(_ point: SIMD3<Float>) -> Float { vdot(normal, point) - offset }

    @inline(__always) func cell(_ point: SIMD3<Float>) -> SIMD2<Int32> {
        SIMD2(Int32((vdot(axes.0, point) / cellSize).rounded(.down)), Int32((vdot(axes.1, point) / cellSize).rounded(.down)))
    }

    init(normal: SIMD3<Float>, offset: Float, cellSize: Float) {
        self.normal = normal
        self.offset = offset
        self.cellSize = cellSize
        let helper: SIMD3<Float> = abs(normal.y) < 0.9 ? SIMD3(0, 1, 0) : SIMD3(1, 0, 0)
        let u = vnormalize(vcross(helper, normal))
        axes = (u, vcross(normal, u))
        cells = []
    }
}

/// Finds the dominant planes of a mesh (RANSAC on vertices with their normals, deterministic) and
/// measures any mesh's flatness against them.
public enum PlaneMetrics {
    public struct Options: Sendable {
        /// Inlier distance for detection, metres.
        public var threshold: Float = 0.015
        /// |n · N| a vertex normal needs to count for a plane.
        public var normalAgreement: Float = 0.8
        public var maxPlanes = 6
        /// Smaller regions (after erosion) are not "large planes".
        public var minArea: Float = 0.25
        public var cellSize: Float = 0.05
        /// A cell belongs to the region with at least this many inlier vertices.
        public var minVerticesPerCell = 4
        public var iterations = 300
        /// Measuring: vertices within this distance of a reference plane, metres.
        public var band: Float = 0.03
        /// Measuring local roughness: square patches of this side, metres.
        public var patch: Float = 0.1

        public init() {}
    }

    /// Planes of `mesh` (with vertex normals), largest first; normals face `viewpoint` (the cameras).
    public static func detect(_ mesh: TriangleMesh, viewpoint: SIMD3<Float>, options: Options = Options()) -> [ReferencePlane] {
        guard let normals = mesh.normals, mesh.vertexCount > 100 else { return [] }
        let positions = mesh.positions
        var remaining = Array(0..<positions.count)
        var random = SplitMix64(seed: 42)
        var planes: [ReferencePlane] = []
        while planes.count < options.maxPlanes && remaining.count > 1000 {
            // Hypotheses from single vertices (point + normal), scored on a subsample.
            let sample = remaining.count > 60_000 ? (0..<60_000).map { _ in remaining[Int(random.next() % UInt64(remaining.count))] } : remaining
            var best: (normal: SIMD3<Float>, offset: Float, score: Int)?
            for _ in 0..<options.iterations {
                let seed = remaining[Int(random.next() % UInt64(remaining.count))]
                let n = normals[seed]
                let d = vdot(n, positions[seed])
                var score = 0
                for v in sample where abs(vdot(n, positions[v]) - d) < options.threshold && abs(vdot(n, normals[v])) > options.normalAgreement {
                    score += 1
                }
                if score > (best?.score ?? 0) { best = (n, d, score) }
            }
            guard let best else { break }
            // Refit on all inliers, then collect them again with the refined plane.
            var inliers = remaining.filter { abs(vdot(best.normal, positions[$0]) - best.offset) < options.threshold && abs(vdot(best.normal, normals[$0])) > options.normalAgreement }
            guard inliers.count > 200, let fit = fitPlane(inliers.map { positions[$0] }) else { break }
            var normal = fit.normal
            if vdot(normal, viewpoint - fit.centroid) < 0 { normal = -normal }
            var plane = ReferencePlane(normal: normal, offset: vdot(normal, fit.centroid), cellSize: options.cellSize)
            inliers = remaining.filter { abs(plane.distance(positions[$0])) < options.threshold && abs(vdot(normal, normals[$0])) > options.normalAgreement }
            var counts: [SIMD2<Int32>: Int] = [:]
            for v in inliers { counts[plane.cell(positions[v]), default: 0] += 1 }
            let filled = Set(counts.filter { $0.value >= options.minVerticesPerCell }.keys)
            plane.cells = filled.filter { c in
                [SIMD2<Int32>(1, 0), SIMD2(-1, 0), SIMD2(0, 1), SIMD2(0, -1)].allSatisfy { filled.contains(c &+ $0) }
            }
            let taken = Set(inliers)
            remaining.removeAll { taken.contains($0) }
            if plane.area >= options.minArea { planes.append(plane) }
            if inliers.count < 2000 { break }
        }
        return planes.sorted { $0.area > $1.area }
    }

    public struct Noise: Equatable, Sendable {
        public var vertices = 0
        /// RMS distance of the region's vertices to their own best-fit plane, millimetres.
        public var rmsMillimetres: Double = 0
        /// The best-fit plane's signed shift from the reference along its normal (+ toward the
        /// cameras), millimetres.
        public var shiftMillimetres: Double = 0
        /// The median over `patch`-sized squares of the RMS distance to each square's own plane:
        /// depth noise without the region's slow waves (pose drift, a wall that is not flat).
        public var localRmsMillimetres: Double = 0
    }

    /// The flatness of `mesh` on each reference plane's region: vertices within `band` of the plane,
    /// in its cells, with a normal along it. nil where fewer than 100 vertices qualify.
    public static func noise(_ mesh: TriangleMesh, planes: [ReferencePlane], options: Options = Options()) -> [Noise?] {
        guard let normals = mesh.normals else { return planes.map { _ in nil } }
        return planes.map { plane in
            var points: [SIMD3<Float>] = []
            for (v, p) in mesh.positions.enumerated()
            where abs(plane.distance(p)) < options.band && abs(vdot(plane.normal, normals[v])) > options.normalAgreement && plane.cells.contains(plane.cell(p)) {
                points.append(p)
            }
            guard points.count >= 100, let fit = fitPlane(points) else { return nil }
            var patches: [SIMD2<Int32>: [SIMD3<Float>]] = [:]
            for p in points {
                let key = SIMD2(Int32((vdot(plane.axes.0, p) / options.patch).rounded(.down)), Int32((vdot(plane.axes.1, p) / options.patch).rounded(.down)))
                patches[key, default: []].append(p)
            }
            let local = patches.values.filter { $0.count >= 12 }.compactMap { patch in fitPlane(patch).map { rms(patch, $0) } }.sorted()
            return Noise(
                vertices: points.count,
                rmsMillimetres: rms(points, fit) * 1000,
                shiftMillimetres: Double(plane.distance(fit.centroid)) * 1000,
                localRmsMillimetres: local.isEmpty ? .nan : local[local.count / 2] * 1000)
        }
    }

    static func rms(_ points: [SIMD3<Float>], _ fit: (normal: SIMD3<Float>, centroid: SIMD3<Float>)) -> Double {
        var sum = 0.0
        for p in points {
            let d = Double(vdot(fit.normal, p - fit.centroid))
            sum += d * d
        }
        return (sum / Double(points.count)).squareRoot()
    }

    /// Least squares plane: the centroid and the covariance's smallest eigenvector.
    static func fitPlane(_ points: [SIMD3<Float>]) -> (normal: SIMD3<Float>, centroid: SIMD3<Float>)? {
        guard points.count >= 3 else { return nil }
        var centroid = SIMD3<Double>.zero
        for p in points { centroid += SIMD3<Double>(p) }
        centroid /= Double(points.count)
        var c = [[Double]](repeating: [0, 0, 0], count: 3)
        for p in points {
            let d = SIMD3<Double>(p) - centroid
            c[0][0] += d.x * d.x; c[0][1] += d.x * d.y; c[0][2] += d.x * d.z
            c[1][1] += d.y * d.y; c[1][2] += d.y * d.z; c[2][2] += d.z * d.z
        }
        c[1][0] = c[0][1]; c[2][0] = c[0][2]; c[2][1] = c[1][2]
        guard let normal = smallestEigenvector(c) else { return nil }
        return (SIMD3<Float>(normal), SIMD3<Float>(centroid))
    }

    /// Jacobi rotations on a symmetric 3×3.
    static func smallestEigenvector(_ matrix: [[Double]]) -> SIMD3<Double>? {
        var a = matrix
        var v: [[Double]] = [[1, 0, 0], [0, 1, 0], [0, 0, 1]]
        for _ in 0..<50 {
            var p = 0, q = 1
            var largest = abs(a[0][1])
            if abs(a[0][2]) > largest { p = 0; q = 2; largest = abs(a[0][2]) }
            if abs(a[1][2]) > largest { p = 1; q = 2; largest = abs(a[1][2]) }
            if largest < 1e-15 { break }
            let theta = (a[q][q] - a[p][p]) / (2 * a[p][q])
            let t = (theta >= 0 ? 1 : -1) / (abs(theta) + (theta * theta + 1).squareRoot())
            let cosine = 1 / (t * t + 1).squareRoot(), sine = t * cosine
            for k in 0..<3 {
                let akp = a[k][p], akq = a[k][q]
                a[k][p] = cosine * akp - sine * akq
                a[k][q] = sine * akp + cosine * akq
            }
            for k in 0..<3 {
                let apk = a[p][k], aqk = a[q][k]
                a[p][k] = cosine * apk - sine * aqk
                a[q][k] = sine * apk + cosine * aqk
            }
            for k in 0..<3 {
                let vkp = v[k][p], vkq = v[k][q]
                v[k][p] = cosine * vkp - sine * vkq
                v[k][q] = sine * vkp + cosine * vkq
            }
        }
        let i = [a[0][0], a[1][1], a[2][2]].enumerated().min { $0.element < $1.element }!.offset
        let n = SIMD3(v[0][i], v[1][i], v[2][i])
        let l = (n * n).sum().squareRoot()
        return l > 0 && l.isFinite ? n / l : nil
    }
}
