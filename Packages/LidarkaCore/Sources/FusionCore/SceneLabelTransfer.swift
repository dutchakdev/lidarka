import Foundation
import MeshCore

/// ARKit's classes on our own mesh (spike S-AI-3). ARKit's classified mesh is coarse (faces of a few
/// centimetres, a few centimetres off the surface) and our fused mesh is fine, so each of our
/// triangles takes the class of the nearest ARKit face within `tolerance` (a face not roughly parallel
/// counts `normalPenalty` times farther: at a corner the wall's face wins for a wall triangle), then
/// the labels are smoothed by the majority of each triangle's neighbours (area-weighted, `smoothingRounds`
/// times), and triangles with no ARKit face near take their neighbours' majority, layer by layer.
public enum SceneLabelTransfer {
    public struct Options: Codable, Equatable, Sendable {
        /// Metres: ARKit's mesh sits within a few centimetres of the surface.
        public var tolerance: Float
        /// A face whose normal is within this (cosine, either side) is parallel enough…
        public var normalCosine: Float
        /// …else its distance counts this many times.
        public var normalPenalty: Float
        public var smoothingRounds: Int
        /// Layers of unlabelled triangles that take their neighbours' majority.
        public var fillLayers: Int

        public init(tolerance: Float = 0.06, normalCosine: Float = 0.5, normalPenalty: Float = 2, smoothingRounds: Int = 2, fillLayers: Int = 6) {
            self.tolerance = tolerance
            self.normalCosine = normalCosine
            self.normalPenalty = normalPenalty
            self.smoothingRounds = smoothingRounds
            self.fillLayers = fillLayers
        }

        public init(from decoder: any Decoder) throws {
            self.init()
            let c = try decoder.container(keyedBy: CodingKeys.self)
            tolerance = try c.decodeIfPresent(Float.self, forKey: .tolerance) ?? tolerance
            normalCosine = try c.decodeIfPresent(Float.self, forKey: .normalCosine) ?? normalCosine
            normalPenalty = try c.decodeIfPresent(Float.self, forKey: .normalPenalty) ?? normalPenalty
            smoothingRounds = try c.decodeIfPresent(Int.self, forKey: .smoothingRounds) ?? smoothingRounds
            fillLayers = try c.decodeIfPresent(Int.self, forKey: .fillLayers) ?? fillLayers
        }
    }

    public struct Report: Codable, Equatable, Sendable {
        public var anchors = 0
        public var retiredAnchors = 0
        public var faces = 0
        public var triangles = 0
        /// Triangles with an ARKit face within the tolerance.
        public var matched = 0
        /// Changed by their neighbours' majority.
        public var smoothed = 0
        /// Without a face near, labelled by their neighbours.
        public var filled = 0
        public var unlabelled = 0
        /// Square metres of our mesh per class name, and `unlabelled`.
        public var area: [String: Float] = [:]
        public var seconds: Double = 0

        public init() {}

        /// The share of the mesh's area that got a label.
        public var coverage: Float {
            let total = area.values.reduce(0, +)
            return total > 0 ? 1 - (area["unlabelled"] ?? 0) / total : 0
        }
    }

    /// A class per triangle of `mesh` (nil where none could be given) and what happened.
    public static func transfer(
        _ mesh: TriangleMesh, from scene: ClassifiedSceneMesh, options: Options = Options()
    ) -> (labels: [SurfaceClass?], report: Report) {
        let result = transfer(TriangleGeometry(mesh), from: scene, options: options)
        return (result.labels.map { $0 >= 0 ? SurfaceClass(rawValue: UInt8($0)) : nil }, result.report)
    }

    /// −1 where unlabelled; `direct`: an ARKit face was within the tolerance (not labelled by the fill).
    static func transfer(
        _ geometry: TriangleGeometry, from scene: ClassifiedSceneMesh, options: Options
    ) -> (labels: [Int8], direct: [Bool], report: Report) {
        let started = Date()
        var report = Report()
        report.anchors = scene.anchors.count
        report.retiredAnchors = scene.anchors.filter(\.retired).count
        let faces = scene.worldFaces()
        report.faces = faces.count
        report.triangles = geometry.count
        var labels = [Int8](repeating: -1, count: geometry.count)

        // ARKit's faces in a grid of `tolerance` cells: a face sits in every cell its box touches.
        let cell = max(options.tolerance, 0.01)
        func key(_ p: SIMD3<Float>) -> SIMD3<Int32> {
            SIMD3(Int32((p.x / cell).rounded(.down)), Int32((p.y / cell).rounded(.down)), Int32((p.z / cell).rounded(.down)))
        }
        var grid: [SIMD3<Int32>: [Int32]] = [:]
        var normals = [SIMD3<Float>](repeating: .zero, count: faces.count)
        for (index, face) in faces.enumerated() {
            let n = cross(face.b - face.a, face.c - face.a)
            let size = length(n)
            guard size > 1e-12, size.isFinite else { continue }
            normals[index] = n / size
            let low = key(pointwiseMin(face.a, pointwiseMin(face.b, face.c)))
            let high = key(pointwiseMax(face.a, pointwiseMax(face.b, face.c)))
            let span = high &- low
            guard span.x < 64, span.y < 64, span.z < 64 else { continue }  // a face metres long is not a surface
            for z in low.z...high.z {
                for y in low.y...high.y {
                    for x in low.x...high.x { grid[SIMD3(x, y, z), default: []].append(Int32(index)) }
                }
            }
        }

        // The nearest face to each triangle's centre.
        let limit = options.tolerance * options.tolerance
        for t in 0..<geometry.count where geometry.area[t] > 0 {
            let p = geometry.centroid[t]
            let home = key(p)
            var best = (score: Float.infinity, label: Int8(-1))
            for dz: Int32 in -1...1 {
                for dy: Int32 in -1...1 {
                    for dx: Int32 in -1...1 {
                        guard let list = grid[home &+ SIMD3(dx, dy, dz)] else { continue }
                        for index in list {
                            let face = faces[Int(index)]
                            let squared = distanceSquared(p, face.a, face.b, face.c)
                            guard squared <= limit else { continue }
                            let parallel = abs(dot(normals[Int(index)], geometry.normal[t])) >= options.normalCosine
                            let score = parallel ? squared : squared * options.normalPenalty * options.normalPenalty
                            if score < best.score { best = (score, Int8(face.surface.rawValue)) }
                        }
                    }
                }
            }
            if best.label >= 0 {
                labels[t] = best.label
                report.matched += 1
            }
        }
        let matched = labels.map { $0 >= 0 }

        // The neighbours' majority, area-weighted: a lone wrong label in a wall goes.
        for _ in 0..<max(0, options.smoothingRounds) {
            var changes: [(Int, Int8)] = []
            for t in 0..<geometry.count where labels[t] >= 0 {
                var weights = [Float](repeating: 0, count: SurfaceClass.allCases.count)
                weights[Int(labels[t])] += geometry.area[t]
                for n in geometry.neighbours(of: t) where labels[n] >= 0 { weights[Int(labels[n])] += geometry.area[n] }
                let winner = weights.indices.max { weights[$0] < weights[$1] }!
                if winner != Int(labels[t]), weights[winner] > weights[Int(labels[t])] { changes.append((t, Int8(winner))) }
            }
            guard !changes.isEmpty else { break }
            for (t, label) in changes { labels[t] = label }
            report.smoothed += changes.count
        }

        // Unlabelled triangles take their labelled neighbours' majority, layer by layer.
        for _ in 0..<max(0, options.fillLayers) {
            var changes: [(Int, Int8)] = []
            for t in 0..<geometry.count where labels[t] < 0 && geometry.area[t] > 0 {
                var weights = [Float](repeating: 0, count: SurfaceClass.allCases.count)
                var any = false
                for n in geometry.neighbours(of: t) where labels[n] >= 0 {
                    weights[Int(labels[n])] += max(geometry.area[n], 1e-9)
                    any = true
                }
                guard any else { continue }
                changes.append((t, Int8(weights.indices.max { weights[$0] < weights[$1] }!)))
            }
            guard !changes.isEmpty else { break }
            for (t, label) in changes { labels[t] = label }
            report.filled += changes.count
        }

        for t in 0..<geometry.count {
            let name = labels[t] >= 0 ? (SurfaceClass(rawValue: UInt8(labels[t]))?.name ?? "none") : "unlabelled"
            report.area[name, default: 0] += geometry.area[t]
            if labels[t] < 0 { report.unlabelled += 1 }
        }
        report.seconds = Date().timeIntervalSince(started)
        return (labels, matched, report)
    }

    /// The squared distance from `p` to the triangle `abc` (Ericson, «Real-Time Collision Detection» 5.1.5).
    static func distanceSquared(_ p: SIMD3<Float>, _ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>) -> Float {
        let ab = b - a, ac = c - a, ap = p - a
        let d1 = dot(ab, ap), d2 = dot(ac, ap)
        if d1 <= 0 && d2 <= 0 { return dot(ap, ap) }
        let bp = p - b
        let d3 = dot(ab, bp), d4 = dot(ac, bp)
        if d3 >= 0 && d4 <= d3 { return dot(bp, bp) }
        let vc = d1 * d4 - d3 * d2
        if vc <= 0 && d1 >= 0 && d3 <= 0 {
            let v = d1 / (d1 - d3)
            let q = p - (a + v * ab)
            return dot(q, q)
        }
        let cp = p - c
        let d5 = dot(ab, cp), d6 = dot(ac, cp)
        if d6 >= 0 && d5 <= d6 { return dot(cp, cp) }
        let vb = d5 * d2 - d1 * d6
        if vb <= 0 && d2 >= 0 && d6 <= 0 {
            let w = d2 / (d2 - d6)
            let q = p - (a + w * ac)
            return dot(q, q)
        }
        let va = d3 * d6 - d5 * d4
        if va <= 0 && (d4 - d3) >= 0 && (d5 - d6) >= 0 {
            let w = (d4 - d3) / ((d4 - d3) + (d5 - d6))
            let q = p - (b + w * (c - b))
            return dot(q, q)
        }
        let denominator = 1 / (va + vb + vc)
        let v = vb * denominator, w = vc * denominator
        let q = p - (a + ab * v + ac * w)
        return dot(q, q)
    }
}
