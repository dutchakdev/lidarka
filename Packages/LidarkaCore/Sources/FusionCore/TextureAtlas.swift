import Foundation
import MeshCore

/// A colour keyframe as the texture bake sees it: the camera of `capturedImage` (full resolution
/// intrinsics) and, for the occlusion test, the depth map taken with it.
public struct TextureKeyframe: Sendable {
    public var intrinsics: CameraIntrinsics
    public var cameraToWorld: RigidTransform
    public var depth: DepthFrame?

    public init(intrinsics: CameraIntrinsics, cameraToWorld: RigidTransform, depth: DepthFrame? = nil) {
        self.intrinsics = intrinsics
        self.cameraToWorld = cameraToWorld
        self.depth = depth
    }
}

/// One rectangle of the atlas: a crop of one keyframe, scaled.
public struct AtlasChart: Equatable, Sendable {
    /// Index into the keyframes.
    public var keyframe: Int
    /// The crop in the keyframe's full-resolution pixel space (continuous: 0 is the left edge of the
    /// first pixel), padding included.
    public var source: (x: Float, y: Float, width: Float, height: Float)
    /// Where it lands in the atlas, whole pixels.
    public var destination: (x: Int, y: Int, width: Int, height: Int)
    public var triangles: Int

    public static func == (lhs: AtlasChart, rhs: AtlasChart) -> Bool {
        lhs.keyframe == rhs.keyframe && lhs.source == rhs.source && lhs.destination == rhs.destination
            && lhs.triangles == rhs.triangles
    }
}

/// The plan of a texture: a mesh with UVs into a square atlas, and where each part of the atlas
/// comes from. Baking is then only copying pixels (`TextureAtlas.bake`), one keyframe at a time, so
/// a bake never holds more than one decoded keyframe.
public struct TextureAtlasPlan: Sendable {
    /// The mesh with UVs (OBJ convention); a vertex used by several charts is stored once per chart.
    public var mesh: TriangleMesh
    public var atlasSize: Int
    public var charts: [AtlasChart]
    /// The neutral square that triangles no keyframe sees point to.
    public var fallback: (x: Int, y: Int, width: Int, height: Int)
    /// Triangles textured with the neutral colour.
    public var unseenTriangles: Int
    /// Atlas texels per keyframe pixel.
    public var scale: Float

    /// The keyframes the charts use, in order.
    public var usedKeyframes: [Int] { Array(Set(charts.map(\.keyframe))).sorted() }
}

/// Projective texturing: every triangle takes its colour from the keyframe that sees it best (most
/// frontal, nearest, not occluded), neighbours are nudged onto the same keyframe to keep seams few,
/// connected triangles of one keyframe become one chart (the crop of that keyframe around them), and
/// the charts are shelf-packed into a square atlas at one common scale.
public enum TextureAtlas {
    public struct Options: Sendable {
        /// The atlas side in pixels.
        public var atlasSize: Int
        /// A keyframe must see a triangle at least this frontally (cosine of the angle to the normal).
        public var minViewCosine: Float
        /// A triangle is occluded in a keyframe when the keyframe's depth there is nearer by more
        /// than this (metres) plus 2 % of the distance.
        public var occlusionTolerance: Float
        /// Atlas texels per keyframe pixel at most (no upscaling past the camera's resolution).
        public var maxScale: Float
        /// Pixels around each chart in the atlas, against bleeding when mip-mapped.
        public var gutter: Int
        /// The neutral colour of unseen triangles.
        public var fallbackColor: SIMD3<UInt8>

        public init(
            atlasSize: Int = 2048, minViewCosine: Float = 0.25, occlusionTolerance: Float = 0.03,
            maxScale: Float = 1, gutter: Int = 2, fallbackColor: SIMD3<UInt8> = SIMD3(160, 160, 156)
        ) {
            self.atlasSize = atlasSize
            self.minViewCosine = minViewCosine
            self.occlusionTolerance = occlusionTolerance
            self.maxScale = maxScale
            self.gutter = gutter
            self.fallbackColor = fallbackColor
        }
    }

    // MARK: Plan

    /// Plans the atlas for a welded mesh (shared vertices: MC output or `MeshSimplifier`'s).
    public static func plan(_ mesh: TriangleMesh, keyframes: [TextureKeyframe], options: Options = Options()) -> TextureAtlasPlan {
        let triangleCount = mesh.triangleCount
        let viewers = keyframes.map { $0.cameraToWorld.inverse }

        // 1. The best keyframe of every triangle, with every acceptable keyframe's score.
        var scores = [[(keyframe: Int, score: Float)]](repeating: [], count: triangleCount)
        var choice = [Int](repeating: -1, count: triangleCount)
        for triangle in 0..<triangleCount {
            let (a, b, c) = mesh.triangle(triangle)
            let normal = faceNormal(a, b, c)
            guard normal != .zero else { continue }
            let centroid = (a + b + c) / 3
            var best: (Int, Float) = (-1, 0)
            for (k, keyframe) in keyframes.enumerated() {
                guard let score = score(of: (a, b, c), centroid: centroid, normal: normal, in: keyframe, worldToCamera: viewers[k], options: options) else { continue }
                scores[triangle].append((k, score))
                if score > best.1 { best = (k, score) }
            }
            choice[triangle] = best.0
        }

        // 2. Fewer seams: a triangle follows the keyframe most of its neighbours use when that
        //    keyframe sees it almost as well.
        let adjacency = triangleAdjacency(mesh)
        for _ in 0..<2 {
            var next = choice
            for triangle in 0..<triangleCount where choice[triangle] >= 0 {
                var votes: [Int: Int] = [:]
                for neighbour in adjacency[triangle] where choice[neighbour] >= 0 {
                    votes[choice[neighbour], default: 0] += 1
                }
                guard let (popular, count) = votes.max(by: { ($0.value, -$0.key) < ($1.value, -$1.key) }),
                      popular != choice[triangle], count >= 2 else { continue }
                let own = scores[triangle].first { $0.keyframe == choice[triangle] }?.score ?? 0
                if let theirs = scores[triangle].first(where: { $0.keyframe == popular })?.score, theirs >= own * 0.6 {
                    next[triangle] = popular
                }
            }
            choice = next
        }

        // 3. Charts: connected triangles of one keyframe.
        var chartOf = [Int](repeating: -1, count: triangleCount)
        var members: [[Int]] = []
        for seed in 0..<triangleCount where choice[seed] >= 0 && chartOf[seed] < 0 {
            let chart = members.count
            var stack = [seed]
            var list: [Int] = []
            chartOf[seed] = chart
            while let triangle = stack.popLast() {
                list.append(triangle)
                for neighbour in adjacency[triangle] where chartOf[neighbour] < 0 && choice[neighbour] == choice[seed] {
                    chartOf[neighbour] = chart
                    stack.append(neighbour)
                }
            }
            members.append(list)
        }

        // Each chart's crop: the bounding box of its vertices' projections.
        var crops: [(keyframe: Int, x0: Float, y0: Float, x1: Float, y1: Float)] = []
        for list in members {
            let k = choice[list[0]]
            var lower = SIMD2<Float>(repeating: .infinity), upper = SIMD2<Float>(repeating: -.infinity)
            for triangle in list {
                for corner in 0..<3 {
                    let p = pixel(of: mesh.positions[Int(mesh.indices[triangle * 3 + corner])], in: keyframes[k], worldToCamera: viewers[k])
                    lower = pointwiseMin(lower, p)
                    upper = pointwiseMax(upper, p)
                }
            }
            crops.append((k, lower.x, lower.y, upper.x, upper.y))
        }

        // 4. One scale for all charts, shrunk until the shelves fit.
        let size = options.atlasSize
        let gutter = Float(options.gutter)
        let usable = Float(size * size) * 0.8
        let area = crops.reduce(Float(0)) { $0 + ($1.x1 - $1.x0 + 1) * ($1.y1 - $1.y0 + 1) }
        var scale = area > 0 ? min(options.maxScale, (usable / area).squareRoot()) : options.maxScale
        var placement: [(x: Int, y: Int, w: Int, h: Int)] = []
        var fallback = (x: 0, y: 0, width: 4, height: 4)
        var charts: [AtlasChart] = []
        for _ in 0..<40 {
            let sizes = crops.map { crop -> (Int, Int) in
                (Int(((crop.x1 - crop.x0 + 1) * scale).rounded(.up)) + 2 * options.gutter + 1,
                 Int(((crop.y1 - crop.y0 + 1) * scale).rounded(.up)) + 2 * options.gutter + 1)
            } + [(4 + 2 * options.gutter, 4 + 2 * options.gutter)]
            if let packed = shelfPack(sizes, side: size) {
                placement = packed.map { (x: $0.x, y: $0.y, w: $0.w, h: $0.h) }
                break
            }
            scale *= 0.9
        }
        if placement.isEmpty {
            // Nothing fits even tiny: everything goes neutral.
            placement = [(x: 0, y: 0, w: 4, h: 4)]
            crops = []
            members = []
        }
        for (index, crop) in crops.enumerated() {
            let place = placement[index]
            // The source rectangle grows by the gutter (in keyframe pixels) so the chart's border
            // texels are real image, not bleed.
            let pad = (gutter + 0.5) / scale
            charts.append(AtlasChart(
                keyframe: crop.keyframe,
                source: (crop.x0 + 0.5 - pad, crop.y0 + 0.5 - pad, crop.x1 - crop.x0 + 2 * pad, crop.y1 - crop.y0 + 2 * pad),
                destination: (place.x, place.y, place.w, place.h),
                triangles: members[index].count))
        }
        let last = placement[placement.count - 1]
        fallback = (last.x, last.y, last.w, last.h)

        // 5. The textured mesh: one vertex per (vertex, chart).
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>]? = mesh.normals.map { _ in [] }
        var uvs: [SIMD2<Float>] = []
        var indices: [UInt32] = []
        positions.reserveCapacity(mesh.vertexCount + mesh.vertexCount / 4)
        uvs.reserveCapacity(positions.capacity)
        indices.reserveCapacity(mesh.indices.count)
        var remap: [Int64: UInt32] = [:]
        let atlasSide = Float(size)
        let fallbackUV = SIMD2<Float>(
            (Float(fallback.x) + Float(fallback.width) / 2) / atlasSide,
            1 - (Float(fallback.y) + Float(fallback.height) / 2) / atlasSide)
        var unseen = 0
        for triangle in 0..<triangleCount {
            let chart = chartOf[triangle]
            if chart < 0 || chart >= charts.count { unseen += 1 }
            for corner in 0..<3 {
                let vertex = Int(mesh.indices[triangle * 3 + corner])
                let key = Int64(vertex) << 24 | Int64(chart + 1)
                if let existing = remap[key] {
                    indices.append(existing)
                    continue
                }
                let uv: SIMD2<Float>
                if chart >= 0 && chart < charts.count {
                    let info = charts[chart]
                    let k = info.keyframe
                    let p = pixel(of: mesh.positions[vertex], in: keyframes[k], worldToCamera: viewers[k]) + 0.5
                    let ax = Float(info.destination.x) + (p.x - info.source.x) / info.source.width * Float(info.destination.width)
                    let ay = Float(info.destination.y) + (p.y - info.source.y) / info.source.height * Float(info.destination.height)
                    uv = SIMD2(ax / atlasSide, 1 - ay / atlasSide)
                } else {
                    uv = fallbackUV
                }
                let index = UInt32(positions.count)
                remap[key] = index
                positions.append(mesh.positions[vertex])
                normals?.append(mesh.normals![vertex])
                uvs.append(uv)
                indices.append(index)
            }
        }
        let textured = (try? TriangleMesh(positions: positions, indices: indices, normals: normals, uvs: uvs)) ?? mesh
        return TextureAtlasPlan(
            mesh: textured, atlasSize: size, charts: charts, fallback: fallback,
            unseenTriangles: unseen, scale: scale)
    }

    /// How well a keyframe sees a triangle, or nil when it does not (outside the image, from behind,
    /// too oblique, occluded).
    static func score(
        of corners: (SIMD3<Float>, SIMD3<Float>, SIMD3<Float>), centroid: SIMD3<Float>, normal: SIMD3<Float>,
        in keyframe: TextureKeyframe, worldToCamera: RigidTransform, options: Options
    ) -> Float? {
        let toCamera = keyframe.cameraToWorld.translation - centroid
        let distance = length(toCamera)
        guard distance > 1e-4 else { return nil }
        let cosine = dot(normal, toCamera / distance)
        guard cosine >= options.minViewCosine else { return nil }
        let intrinsics = keyframe.intrinsics
        for corner in [corners.0, corners.1, corners.2] {
            guard let projection = intrinsics.project(worldToCamera.apply(corner)) else { return nil }
            let p = projection.pixel
            guard p.x >= 1, p.y >= 1, p.x <= Float(intrinsics.width - 2), p.y <= Float(intrinsics.height - 2) else { return nil }
        }
        if let depth = keyframe.depth {
            guard let projection = depth.intrinsics.project(worldToCamera.apply(centroid)) else { return nil }
            let pixel = nearestPixel(projection.pixel)
            if depth.intrinsics.contains(pixel) {
                let measured = depth.depth[pixel.y * depth.width + pixel.x]
                if measured.isFinite, measured > 0,
                   projection.depth > measured + options.occlusionTolerance + 0.02 * projection.depth {
                    return nil
                }
            }
        }
        return cosine * cosine / distance
    }

    @inline(__always)
    static func pixel(of point: SIMD3<Float>, in keyframe: TextureKeyframe, worldToCamera: RigidTransform) -> SIMD2<Float> {
        keyframe.intrinsics.project(worldToCamera.apply(point))?.pixel ?? .zero
    }

    /// Triangles sharing an edge, per triangle.
    static func triangleAdjacency(_ mesh: TriangleMesh) -> [[Int]] {
        var byEdge: [Int64: [Int]] = [:]
        byEdge.reserveCapacity(mesh.indices.count)
        for triangle in 0..<mesh.triangleCount {
            for corner in 0..<3 {
                let a = Int64(mesh.indices[triangle * 3 + corner])
                let b = Int64(mesh.indices[triangle * 3 + (corner + 1) % 3])
                byEdge[min(a, b) << 32 | max(a, b), default: []].append(triangle)
            }
        }
        var adjacency = [[Int]](repeating: [], count: mesh.triangleCount)
        for triangles in byEdge.values where triangles.count > 1 {
            for t in triangles {
                for other in triangles where other != t { adjacency[t].append(other) }
            }
        }
        return adjacency
    }

    /// Shelf packing, tallest first; nil when the rectangles do not fit the square.
    static func shelfPack(_ sizes: [(Int, Int)], side: Int) -> [(x: Int, y: Int, w: Int, h: Int)]? {
        let order = sizes.indices.sorted { (sizes[$0].1, sizes[$0].0, -$0) > (sizes[$1].1, sizes[$1].0, -$1) }
        var result = [(x: Int, y: Int, w: Int, h: Int)](repeating: (0, 0, 0, 0), count: sizes.count)
        var x = 0, y = 0, shelf = 0
        for index in order {
            let (w, h) = sizes[index]
            guard w <= side, h <= side else { return nil }
            if x + w > side {
                y += shelf
                x = 0
                shelf = 0
            }
            guard y + h <= side else { return nil }
            result[index] = (x, y, w, h)
            x += w
            shelf = max(shelf, h)
        }
        return result
    }

    // MARK: Bake

    /// Copies one keyframe's charts into the atlas. `image` may be the keyframe at any resolution
    /// (the app decodes it scaled down); the charts' source rectangles are in full-resolution pixels.
    public static func bake(_ plan: TextureAtlasPlan, keyframe: Int, image: RGBAImage, fullWidth: Int, into atlas: inout RGBAImage) {
        let ratio = Float(image.width) / Float(fullWidth)
        for chart in plan.charts where chart.keyframe == keyframe {
            let d = chart.destination, s = chart.source
            for j in 0..<d.height {
                let sy = s.y + (Float(j) + 0.5) / Float(d.height) * s.height
                for i in 0..<d.width {
                    let sx = s.x + (Float(i) + 0.5) / Float(d.width) * s.width
                    let value = image.sample(x: sx * ratio - 0.5, y: sy * ratio - 0.5)
                    let x = d.x + i, y = d.y + j
                    guard x < atlas.width, y < atlas.height else { continue }
                    atlas.setTexel(x, y, SIMD3(UInt8(min(255, value.x + 0.5)), UInt8(min(255, value.y + 0.5)), UInt8(min(255, value.z + 0.5))))
                }
            }
        }
    }

    /// A new atlas: the background and the neutral square in the fallback colour.
    public static func emptyAtlas(for plan: TextureAtlasPlan, options: Options = Options()) -> RGBAImage {
        RGBAImage(width: plan.atlasSize, height: plan.atlasSize, fill: options.fallbackColor)
    }
}
