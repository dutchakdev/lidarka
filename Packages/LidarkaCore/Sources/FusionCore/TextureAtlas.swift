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

/// What a texture plan did with every triangle and why the ones without a picture have none
/// (the finalize's `ql_finalize` fields, `lidarka-replay`'s texture lines).
public struct TextureStats: Equatable, Sendable {
    public var triangles = 0
    /// Keyframes the plan scored, chose (the budget's greedy cover) and used in some chart (the bake
    /// decodes these).
    public var scoredKeyframes = 0
    public var chosenKeyframes = 0
    public var usedKeyframes = 0
    /// The budget stopped the choice while some keyframe would still have added surface.
    public var keyframeBudgetHit = false
    /// Triangles with a picture: seen whole and frontally, or only by the fallback pass (obliquely,
    /// or cut by the picture's edge and clamped to it).
    public var texturedTriangles = 0
    public var fallbackTriangles = 0
    /// Triangles without a picture: coloured from their textured neighbours, or the neutral colour
    /// (no textured triangle reaches them).
    public var diffusedTriangles = 0
    public var neutralTriangles = 0
    /// Why the strict pass gave a triangle no picture, one reason each (they add up to fallback +
    /// diffused + neutral): no keyframe had it in the picture facing the camera; one faced it but the
    /// picture's edge cut it; it was in a picture but seen too obliquely; something nearer hid it; a
    /// keyframe saw it well but the budget left that keyframe out.
    public var missOutside = 0
    public var missPartial = 0
    public var missOblique = 0
    public var missOccluded = 0
    public var missBudget = 0
    /// The model's surface and the part of it without a picture, square metres (the triangle counts
    /// overweight small triangles: a noisy patch has many).
    public var area: Double = 0
    public var unseenArea: Double = 0

    public init() {}

    /// Triangles without a picture of their own.
    public var unseenTriangles: Int { diffusedTriangles + neutralTriangles }
    /// Their share of the model.
    public var unseenShare: Double { triangles > 0 ? Double(unseenTriangles) / Double(triangles) : 0 }
}

/// The plan of a texture: a mesh with UVs into a square atlas, and where each part of the atlas
/// comes from. Baking is then only copying pixels (`TextureAtlas.bake`), one keyframe at a time, so
/// a bake never holds more than one decoded keyframe; `TextureAtlas.harmonize` evens out the
/// keyframes' exposure and white balance and levels the seams; `TextureAtlas.fill` then colours the
/// triangles no keyframe saw from their neighbours.
public struct TextureAtlasPlan: Sendable {
    /// The mesh with UVs (OBJ convention); a vertex used by several charts is stored once per chart.
    /// Triangles keep the source mesh's order.
    public var mesh: TriangleMesh
    public var atlasSize: Int
    public var charts: [AtlasChart]
    /// The neutral square that triangles nothing colours point to.
    public var fallback: (x: Int, y: Int, width: Int, height: Int)
    /// The atlas region for the colours `fill` gives unseen triangles: `TextureAtlas.paletteCell`-
    /// texel squares after a `gutter`; nil when every triangle has a picture.
    public var palette: (x: Int, y: Int, width: Int, height: Int)?
    /// Atlas texels per keyframe pixel.
    public var scale: Float
    public var stats: TextureStats
    /// Whether `fill` has coloured the unseen triangles yet.
    public internal(set) var isFilled = false
    /// The colour step's numbers (`TextureAtlas.harmonize`); nil before it ran, or when it is off or
    /// had nothing to do.
    public internal(set) var colour: TextureColourStats?
    /// Whether `harmonize` has run (it runs once).
    public internal(set) var isHarmonized = false
    /// Per keyframe (the plan's index), the gain `harmonize` gave its charts; empty before it ran.
    public internal(set) var keyframeGains: [SIMD3<Float>] = []
    /// `Options.harmonizesColour` of the plan.
    var harmonizesColour = true
    /// Where the bake samples the keyframes' colours for the gains.
    var colourProbes = TextureColourProbes()
    /// Per triangle: its chart, −1 without a picture.
    let chartOf: [Int32]
    /// The source mesh's edge adjacency, compressed rows: triangle t's neighbours are
    /// `neighbours[neighbourStart[t]..<neighbourStart[t + 1]]`.
    let neighbourStart: [Int32]
    let neighbours: [Int32]
    let gutter: Int

    /// Triangles without a picture of their own (diffused or neutral).
    public var unseenTriangles: Int { stats.unseenTriangles }

    /// The keyframes the charts use, in order.
    public var usedKeyframes: [Int] { Array(Set(charts.map(\.keyframe))).sorted() }
}

/// Projective texturing:
///
/// 1. **Sight.** Every keyframe scores every triangle it sees whole, frontally (`minViewCosine`) and
///    unoccluded (its depth map): the strict pass. A triangle seen only obliquely (down to
///    `fallbackViewCosine`) or cut by the picture's edge (corners clamped to it, at most
///    `maxFallbackOvershoot` out) is a fallback candidate.
/// 2. **Choice.** At most `maxKeyframes` keyframes, greedily: first the ones that add the most
///    surface (m²) seen strictly, then by the fallback, then the ones that improve the score most.
/// 3. **Assignment.** Every triangle takes the chosen keyframe that sees it best, strict before
///    fallback; neighbours are nudged onto the same keyframe to keep seams few.
/// 4. **Charts.** Connected triangles of one keyframe are one chart (the crop of that keyframe around
///    them), shelf-packed into a square atlas at one common scale.
/// 5. **Colour** (`harmonize`, after the bake): a gain per keyframe and channel from triangles several
///    keyframes see, and the seams levelled (`TextureColour.swift`).
/// 6. **Diffusion** (`fill`): triangles without a picture take the colour of their textured
///    neighbours, layer by layer, smoothed; those no textured triangle reaches stay neutral.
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
        /// The neutral colour of triangles nothing colours.
        public var fallbackColor: SIMD3<UInt8>
        /// Keyframes the plan uses at most (the bake decodes each): the greedy choice's budget.
        public var maxKeyframes: Int
        /// The fallback pass: a triangle no keyframe sees strictly takes one that sees it at least
        /// this frontally…
        public var fallbackViewCosine: Float
        /// …with its centre in the picture and its corners in front of the camera, at most this
        /// share of the picture's side outside it (they are clamped to the edge).
        public var maxFallbackOvershoot: Float
        /// The choice stops adding keyframes for quality when one would add less than this share of
        /// the score so far.
        public var minQualityGain: Float
        /// Unseen triangles get their neighbours' colours (`fill`); off, they stay neutral.
        public var diffuses: Bool
        /// Keyframes' gains and seam levelling (`harmonize`); off, the charts keep the pictures' colours.
        public var harmonizesColour: Bool
        /// What a seam costs, as the surface it is worth per its length (metres): regions join until fewer seams
        /// no longer pay (`joinRegions`). 0: only the neighbours' vote. For a thing, whose label a seam breaks; a
        /// room has too many triangles for it.
        public var seamCost: Float

        public init(
            atlasSize: Int = 2048, minViewCosine: Float = 0.25, occlusionTolerance: Float = 0.03,
            maxScale: Float = 1, gutter: Int = 2, fallbackColor: SIMD3<UInt8> = SIMD3(160, 160, 156),
            maxKeyframes: Int = .max, fallbackViewCosine: Float = 0.05, maxFallbackOvershoot: Float = 0.5,
            minQualityGain: Float = 0.002, diffuses: Bool = true, harmonizesColour: Bool = true, seamCost: Float = 0
        ) {
            self.atlasSize = atlasSize
            self.minViewCosine = minViewCosine
            self.occlusionTolerance = occlusionTolerance
            self.maxScale = maxScale
            self.gutter = gutter
            self.fallbackColor = fallbackColor
            self.maxKeyframes = maxKeyframes
            self.fallbackViewCosine = fallbackViewCosine
            self.maxFallbackOvershoot = maxFallbackOvershoot
            self.minQualityGain = minQualityGain
            self.diffuses = diffuses
            self.harmonizesColour = harmonizesColour
            self.seamCost = seamCost
        }
    }

    /// The side of one diffused colour's square in the palette, texels.
    public static let paletteCell = 4
    /// Diffused colours the palette holds at most (`fill` quantizes more coarsely past it).
    static let maxPaletteColours = 1024

    // MARK: Sight

    /// The per-triangle geometry the sight test needs.
    struct Geometry {
        var centroids: [SIMD3<Float>]
        var normals: [SIMD3<Float>]
        var areas: [Float]

        init(_ mesh: TriangleMesh) {
            let count = mesh.triangleCount
            centroids = []
            normals = []
            areas = []
            centroids.reserveCapacity(count)
            normals.reserveCapacity(count)
            areas.reserveCapacity(count)
            for t in 0..<count {
                let (a, b, c) = mesh.triangle(t)
                centroids.append((a + b + c) / 3)
                normals.append(faceNormal(a, b, c))
                areas.append(length(cross(b - a, c - a)) / 2)
            }
        }
    }

    /// What one keyframe sees: the triangles it textures strictly and as a fallback (with their
    /// scores), and the ones it misses for a reason (the diagnostics).
    struct Sight: Sendable {
        var strict: [UInt32] = []
        var strictScore: [Float] = []
        var relaxed: [UInt32] = []
        var relaxedScore: [Float] = []
        var occluded: [UInt32] = []
        var partial: [UInt32] = []
        var oblique: [UInt32] = []
    }

    static let seenStrictly: UInt8 = 1, seenOccluded: UInt8 = 2, seenPartially: UInt8 = 4, seenObliquely: UInt8 = 8

    static func sight(of mesh: TriangleMesh, geometry: Geometry, keyframe: TextureKeyframe, options: Options) -> Sight {
        var sight = Sight()
        let viewer = keyframe.cameraToWorld.inverse
        let eye = keyframe.cameraToWorld.translation
        let intrinsics = keyframe.intrinsics
        let low: Float = 1
        let highX = Float(intrinsics.width - 2), highY = Float(intrinsics.height - 2)
        let overX = options.maxFallbackOvershoot * Float(intrinsics.width)
        let overY = options.maxFallbackOvershoot * Float(intrinsics.height)
        // Every vertex's pixel and depth (depth ≤ 0: behind the camera).
        var projected = [SIMD3<Float>](repeating: SIMD3(0, 0, -1), count: mesh.vertexCount)
        for (index, position) in mesh.positions.enumerated() {
            let p = viewer.apply(position)
            let z = -p.z
            if z > 1e-4 {
                projected[index] = SIMD3(intrinsics.fx * p.x / z + intrinsics.cx, intrinsics.fy * -p.y / z + intrinsics.cy, z)
            }
        }
        for t in 0..<mesh.triangleCount {
            let normal = geometry.normals[t]
            let centroid = geometry.centroids[t]
            let toCamera = eye - centroid
            let facing = dot(normal, toCamera)
            guard facing > 0 else { continue }
            let local = viewer.apply(centroid)
            guard let centre = intrinsics.project(local)?.pixel,
                  centre.x >= low, centre.y >= low, centre.x <= highX, centre.y <= highY
            else { continue }
            let distance = length(toCamera)
            let cosine = facing / distance
            var inside = 0
            var usable = true
            for corner in 0..<3 {
                let q = projected[Int(mesh.indices[t * 3 + corner])]
                guard q.z > 0 else {
                    usable = false
                    break
                }
                if q.x >= low, q.y >= low, q.x <= highX, q.y <= highY {
                    inside += 1
                } else if q.x < low - overX || q.y < low - overY || q.x > highX + overX || q.y > highY + overY {
                    usable = false
                }
            }
            var occluded = false
            if let depth = keyframe.depth, let projection = depth.intrinsics.project(local) {
                let pixel = nearestPixel(projection.pixel)
                if depth.intrinsics.contains(pixel) {
                    let measured = depth.depth[pixel.y * depth.width + pixel.x]
                    occluded = measured.isFinite && measured > 0
                        && projection.depth > measured + options.occlusionTolerance + 0.02 * projection.depth
                }
            }
            let frontal = cosine >= options.minViewCosine
            let score = cosine * cosine / distance
            if frontal, inside == 3 {
                if occluded {
                    sight.occluded.append(UInt32(t))
                } else {
                    sight.strict.append(UInt32(t))
                    sight.strictScore.append(score)
                }
                continue
            }
            if frontal { sight.partial.append(UInt32(t)) } else { sight.oblique.append(UInt32(t)) }
            guard usable, !occluded, cosine >= options.fallbackViewCosine else { continue }
            sight.relaxed.append(UInt32(t))
            // Fewer corners in the picture: more of the chart is clamped edge.
            sight.relaxedScore.append(score * Float(inside + 1) / 4)
        }
        return sight
    }

    /// Every keyframe's sight, as many at once as there are cores.
    static func sights(of mesh: TriangleMesh, geometry: Geometry, keyframes: [TextureKeyframe], options: Options) -> [Sight] {
        var slots = [Sight](repeating: Sight(), count: keyframes.count)
        slots.withUnsafeMutableBufferPointer { buffer in
            guard buffer.count > 0 else { return }
            let shared = SharedSlots(buffer)
            DispatchQueue.concurrentPerform(iterations: keyframes.count) { k in
                shared[k] = sight(of: mesh, geometry: geometry, keyframe: keyframes[k], options: options)
            }
        }
        return slots
    }

    // MARK: Choice

    /// The keyframes the plan uses, greedily (`Options.maxKeyframes` at most): the most new surface
    /// seen strictly, then the most new surface seen by the fallback, then the largest gain in score
    /// (area × score) while it is worth `minQualityGain` of the total. Coverage and the score's gain
    /// are submodular, so a keyframe's gain only shrinks as others are chosen: gains are recomputed
    /// lazily, for the best candidate only.
    static func choose(_ sights: [Sight], areas: [Float], budget: Int, minQualityGain: Float) -> (chosen: [Int], budgetHit: Bool) {
        let count = sights.count
        var chosen: [Int] = []
        var isChosen = [Bool](repeating: false, count: count)
        var bestStrict = [Float](repeating: 0, count: areas.count)
        var covered = [Bool](repeating: false, count: areas.count)
        var quality: Double = 0

        func newStrictArea(_ k: Int) -> Double {
            var gain: Double = 0
            for t in sights[k].strict where bestStrict[Int(t)] == 0 { gain += Double(areas[Int(t)]) }
            return gain
        }
        func newArea(_ k: Int) -> Double {
            var gain: Double = 0
            for t in sights[k].strict where !covered[Int(t)] { gain += Double(areas[Int(t)]) }
            for t in sights[k].relaxed where !covered[Int(t)] { gain += Double(areas[Int(t)]) }
            return gain
        }
        func qualityGain(_ k: Int) -> Double {
            var gain: Double = 0
            let sight = sights[k]
            for (i, t) in sight.strict.enumerated() {
                let better = sight.strictScore[i] - bestStrict[Int(t)]
                if better > 0 { gain += Double(areas[Int(t)] * better) }
            }
            return gain
        }
        func take(_ k: Int) {
            chosen.append(k)
            isChosen[k] = true
            let sight = sights[k]
            for (i, t) in sight.strict.enumerated() {
                let index = Int(t)
                let score = sight.strictScore[i]
                if score > bestStrict[index] {
                    quality += Double(areas[index] * (score - bestStrict[index]))
                    bestStrict[index] = score
                }
                covered[index] = true
            }
            for t in sight.relaxed { covered[Int(t)] = true }
        }
        /// Lazy greedy: `bound` holds each candidate's last known gain (an upper bound of its gain now).
        func greedy(_ gain: (Int) -> Double, worth: () -> Double) {
            var bound = (0..<count).map { isChosen[$0] ? -1 : gain($0) }
            while chosen.count < budget {
                var best = -1
                for k in 0..<count where !isChosen[k] && (best < 0 || bound[k] > bound[best]) { best = k }
                guard best >= 0, bound[best] > worth() else { return }
                let fresh = gain(best)
                bound[best] = fresh
                var rival: Double = -1
                for k in 0..<count where k != best && !isChosen[k] { rival = max(rival, bound[k]) }
                guard fresh >= rival else { continue }
                guard fresh > worth() else { return }
                take(best)
            }
        }
        greedy(newStrictArea, worth: { 0 })
        greedy(newArea, worth: { 0 })
        greedy(qualityGain, worth: { quality * Double(minQualityGain) })
        var budgetHit = false
        if chosen.count >= budget {
            budgetHit = (0..<count).contains { !isChosen[$0] && newArea($0) > 0 }
        }
        return (chosen.sorted(), budgetHit)
    }

    // MARK: Plan

    /// Plans the atlas for a welded mesh (shared vertices: MC output or `MeshSimplifier`'s).
    public static func plan(_ mesh: TriangleMesh, keyframes: [TextureKeyframe], options: Options = Options()) -> TextureAtlasPlan {
        let triangleCount = mesh.triangleCount
        let geometry = Geometry(mesh)
        let viewers = keyframes.map { $0.cameraToWorld.inverse }
        var stats = TextureStats()
        stats.triangles = triangleCount
        stats.scoredKeyframes = keyframes.count

        // 1. What every keyframe sees, and why triangles go unseen.
        var views = sights(of: mesh, geometry: geometry, keyframes: keyframes, options: options)
        var seen = [UInt8](repeating: 0, count: triangleCount)
        for sight in views {
            for t in sight.strict { seen[Int(t)] |= seenStrictly }
            for t in sight.occluded { seen[Int(t)] |= seenOccluded }
            for t in sight.partial { seen[Int(t)] |= seenPartially }
            for t in sight.oblique { seen[Int(t)] |= seenObliquely }
        }

        // 2. The keyframes the plan uses.
        let (chosen, budgetHit) = choose(views, areas: geometry.areas, budget: max(0, options.maxKeyframes), minQualityGain: options.minQualityGain)
        stats.chosenKeyframes = chosen.count
        stats.keyframeBudgetHit = budgetHit

        // 3. Every triangle's candidates among them (compressed rows; strict before fallback), and the best.
        var candidateStart = [Int32](repeating: 0, count: triangleCount + 1)
        for k in chosen {
            for t in views[k].strict { candidateStart[Int(t) + 1] += 1 }
            for t in views[k].relaxed { candidateStart[Int(t) + 1] += 1 }
        }
        for t in 0..<triangleCount { candidateStart[t + 1] += candidateStart[t] }
        let candidates = Int(candidateStart[triangleCount])
        var candidateKeyframe = [Int32](repeating: 0, count: candidates)
        var candidateScore = [Float](repeating: 0, count: candidates)
        var candidateStrict = [Bool](repeating: false, count: candidates)
        var cursor = Array(candidateStart.dropLast())
        for k in chosen {
            let sight = views[k]
            for (i, t) in sight.strict.enumerated() {
                let slot = Int(cursor[Int(t)])
                candidateKeyframe[slot] = Int32(k)
                candidateScore[slot] = sight.strictScore[i]
                candidateStrict[slot] = true
                cursor[Int(t)] += 1
            }
            for (i, t) in sight.relaxed.enumerated() {
                let slot = Int(cursor[Int(t)])
                candidateKeyframe[slot] = Int32(k)
                candidateScore[slot] = sight.relaxedScore[i]
                cursor[Int(t)] += 1
            }
        }
        views = []
        cursor = []
        var choice = [Int](repeating: -1, count: triangleCount)
        var strictChoice = [Bool](repeating: false, count: triangleCount)
        for t in 0..<triangleCount {
            var best = -1
            for slot in Int(candidateStart[t])..<Int(candidateStart[t + 1]) {
                guard best >= 0 else {
                    best = slot
                    continue
                }
                if candidateStrict[slot] != candidateStrict[best] ? candidateStrict[slot] : candidateScore[slot] > candidateScore[best] {
                    best = slot
                }
            }
            if best >= 0 {
                choice[t] = Int(candidateKeyframe[best])
                strictChoice[t] = candidateStrict[best]
            }
        }
        func candidate(_ t: Int, _ k: Int) -> (score: Float, strict: Bool)? {
            for slot in Int(candidateStart[t])..<Int(candidateStart[t + 1]) where Int(candidateKeyframe[slot]) == k {
                return (candidateScore[slot], candidateStrict[slot])
            }
            return nil
        }

        // 4. Fewer seams: a triangle follows the keyframe most of its neighbours use when that
        //    keyframe sees it almost as well (and as strictly).
        let (neighbourStart, neighbours) = triangleAdjacency(mesh)
        var tally: [(keyframe: Int, votes: Int)] = []
        for _ in 0..<2 {
            var next = choice
            for triangle in 0..<triangleCount where choice[triangle] >= 0 {
                tally.removeAll(keepingCapacity: true)
                for n in Int(neighbourStart[triangle])..<Int(neighbourStart[triangle + 1]) {
                    let k = choice[Int(neighbours[n])]
                    guard k >= 0 else { continue }
                    if let i = tally.firstIndex(where: { $0.keyframe == k }) { tally[i].votes += 1 } else { tally.append((k, 1)) }
                }
                guard let popular = tally.max(by: { ($0.votes, -$0.keyframe) < ($1.votes, -$1.keyframe) }),
                      popular.keyframe != choice[triangle], popular.votes >= 2,
                      let theirs = candidate(triangle, popular.keyframe), theirs.strict || !strictChoice[triangle]
                else { continue }
                let own = candidate(triangle, choice[triangle])?.score ?? 0
                if theirs.score >= own * 0.6 { next[triangle] = popular.keyframe }
            }
            choice = next
        }
        if options.seamCost > 0 {
            joinRegions(
                &choice, mesh: mesh, areas: geometry.areas,
                candidates: Candidates(start: candidateStart, keyframe: candidateKeyframe, score: candidateScore, strict: candidateStrict),
                adjacency: (neighbourStart, neighbours), cost: options.seamCost)
            for t in 0..<triangleCount where choice[t] >= 0 { strictChoice[t] = candidate(t, choice[t])?.strict ?? strictChoice[t] }
        }

        // 5. Charts: connected triangles of one keyframe.
        var chartOf = [Int32](repeating: -1, count: triangleCount)
        var members: [[Int]] = []
        for seed in 0..<triangleCount where choice[seed] >= 0 && chartOf[seed] < 0 {
            let chart = Int32(members.count)
            var stack = [seed]
            var list: [Int] = []
            chartOf[seed] = chart
            while let triangle = stack.popLast() {
                list.append(triangle)
                for n in Int(neighbourStart[triangle])..<Int(neighbourStart[triangle + 1]) {
                    let neighbour = Int(neighbours[n])
                    if chartOf[neighbour] < 0 && choice[neighbour] == choice[seed] {
                        chartOf[neighbour] = chart
                        stack.append(neighbour)
                    }
                }
            }
            members.append(list)
        }

        // Each chart's crop: the bounding box of its vertices' projections (clamped to the picture).
        var crops: [(keyframe: Int, x0: Float, y0: Float, x1: Float, y1: Float)] = []
        for list in members {
            let k = choice[list[0]]
            var lower = SIMD2<Float>(repeating: .infinity), upper = SIMD2<Float>(repeating: -.infinity)
            for triangle in list {
                for corner in 0..<3 {
                    let p = clampedPixel(of: mesh.positions[Int(mesh.indices[triangle * 3 + corner])], in: keyframes[k], worldToCamera: viewers[k])
                    lower = pointwiseMin(lower, p)
                    upper = pointwiseMax(upper, p)
                }
            }
            crops.append((k, lower.x, lower.y, upper.x, upper.y))
        }

        // 6. One scale for all charts, shrunk until the shelves fit, with the palette and the neutral
        //    square after them.
        let size = options.atlasSize
        let gutter = Float(options.gutter)
        var unseen = (0..<triangleCount).filter { chartOf[$0] < 0 }.count
        var paletteSize: (width: Int, height: Int)?
        if options.diffuses, unseen > 0, unseen < triangleCount {
            let columns = 32
            let rows = (min(maxPaletteColours, unseen) + columns - 1) / columns
            paletteSize = (columns * paletteCell + 2 * options.gutter, rows * paletteCell + 2 * options.gutter)
        }
        let usable = Float(size * size) * 0.8
        let area = crops.reduce(Float(0)) { $0 + ($1.x1 - $1.x0 + 1) * ($1.y1 - $1.y0 + 1) }
        var scale = area > 0 ? min(options.maxScale, (usable / area).squareRoot()) : options.maxScale
        var placement: [(x: Int, y: Int, w: Int, h: Int)] = []
        let extras = [paletteSize.map { ($0.width, $0.height) }, (4 + 2 * options.gutter, 4 + 2 * options.gutter)].compactMap { $0 }
        for _ in 0..<40 {
            let sizes = crops.map { crop -> (Int, Int) in
                (Int(((crop.x1 - crop.x0 + 1) * scale).rounded(.up)) + 2 * options.gutter + 1,
                 Int(((crop.y1 - crop.y0 + 1) * scale).rounded(.up)) + 2 * options.gutter + 1)
            } + extras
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
            paletteSize = nil
            chartOf = [Int32](repeating: -1, count: triangleCount)
            unseen = triangleCount
        }
        var charts: [AtlasChart] = []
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
        let fallback = (x: last.x, y: last.y, width: last.w, height: last.h)
        let palette = paletteSize.map { _ in
            let place = placement[crops.count]
            return (x: place.x, y: place.y, width: place.w, height: place.h)
        }

        // 7. The textured mesh: one vertex per (vertex, chart).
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
        for triangle in 0..<triangleCount {
            let chart = Int(chartOf[triangle])
            for corner in 0..<3 {
                let vertex = Int(mesh.indices[triangle * 3 + corner])
                let key = Int64(vertex) << 24 | Int64(chart + 1)
                if let existing = remap[key] {
                    indices.append(existing)
                    continue
                }
                let uv: SIMD2<Float>
                if chart >= 0 {
                    let info = charts[chart]
                    let k = info.keyframe
                    let p = clampedPixel(of: mesh.positions[vertex], in: keyframes[k], worldToCamera: viewers[k]) + 0.5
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

        // 8. The numbers: pictures, fallback, diffusion's reach, and why the rest has no picture.
        stats.usedKeyframes = Set(charts.map(\.keyframe)).count
        var reach = [Bool](repeating: false, count: triangleCount)
        if palette != nil {
            var frontier: [Int] = []
            for t in 0..<triangleCount where chartOf[t] < 0 {
                for n in Int(neighbourStart[t])..<Int(neighbourStart[t + 1]) where chartOf[Int(neighbours[n])] >= 0 {
                    reach[t] = true
                    frontier.append(t)
                    break
                }
            }
            while let t = frontier.popLast() {
                for n in Int(neighbourStart[t])..<Int(neighbourStart[t + 1]) {
                    let neighbour = Int(neighbours[n])
                    if chartOf[neighbour] < 0 && !reach[neighbour] {
                        reach[neighbour] = true
                        frontier.append(neighbour)
                    }
                }
            }
        }
        for t in 0..<triangleCount {
            stats.area += Double(geometry.areas[t])
            if chartOf[t] >= 0 && strictChoice[t] {
                stats.texturedTriangles += 1
                continue
            }
            if chartOf[t] < 0 { stats.unseenArea += Double(geometry.areas[t]) }
            if chartOf[t] >= 0 {
                stats.fallbackTriangles += 1
            } else if reach[t] {
                stats.diffusedTriangles += 1
            } else {
                stats.neutralTriangles += 1
            }
            let flags = seen[t]
            if flags & seenStrictly != 0 {
                stats.missBudget += 1
            } else if flags & seenOccluded != 0 {
                stats.missOccluded += 1
            } else if flags & seenPartially != 0 {
                stats.missPartial += 1
            } else if flags & seenObliquely != 0 {
                stats.missOblique += 1
            } else {
                stats.missOutside += 1
            }
        }
        assert(stats.unseenTriangles == unseen, "unseen triangles")

        var result = TextureAtlasPlan(
            mesh: textured, atlasSize: size, charts: charts, fallback: fallback, palette: palette, scale: scale,
            stats: stats, chartOf: chartOf, neighbourStart: neighbourStart, neighbours: neighbours, gutter: options.gutter)

        // 9. Where the bake samples colours for the keyframes' gains.
        result.harmonizesColour = options.harmonizesColour
        result.colourProbes = TextureColourProbes(keyframes: keyframes.count)
        if options.harmonizesColour && !charts.isEmpty {
            var used = [Bool](repeating: false, count: keyframes.count)
            for chart in charts { used[chart.keyframe] = true }
            result.colourProbes = colourProbes(
                mesh: mesh, keyframes: keyframes, viewers: viewers, used: used, candidateStart: candidateStart,
                candidateKeyframe: candidateKeyframe, candidateScore: candidateScore, candidateStrict: candidateStrict)
        }
        return result
    }

    /// How well a keyframe sees a triangle in the strict pass, or nil when it does not (outside the
    /// image, from behind, too oblique, occluded).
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

    /// The pixel of a point, clamped to the picture (the fallback's corners outside it).
    @inline(__always)
    static func clampedPixel(of point: SIMD3<Float>, in keyframe: TextureKeyframe, worldToCamera: RigidTransform) -> SIMD2<Float> {
        let p = pixel(of: point, in: keyframe, worldToCamera: worldToCamera)
        let high = SIMD2(Float(keyframe.intrinsics.width - 2), Float(keyframe.intrinsics.height - 2))
        return pointwiseMin(pointwiseMax(p, SIMD2(repeating: 1)), high)
    }

    /// Triangles sharing an edge, per triangle, as compressed rows.
    static func triangleAdjacency(_ mesh: TriangleMesh) -> (start: [Int32], neighbours: [Int32]) {
        // Every half-edge keyed by its vertices, sorted: equal keys share the edge.
        let count = mesh.triangleCount
        var edges: [(key: Int64, triangle: Int32)] = []
        edges.reserveCapacity(mesh.indices.count)
        for triangle in 0..<count {
            for corner in 0..<3 {
                let a = Int64(mesh.indices[triangle * 3 + corner])
                let b = Int64(mesh.indices[triangle * 3 + (corner + 1) % 3])
                edges.append((min(a, b) << 32 | max(a, b), Int32(triangle)))
            }
        }
        edges.sort { $0.key < $1.key }
        var pairs: [(Int32, Int32)] = []
        pairs.reserveCapacity(edges.count)
        var i = 0
        while i < edges.count {
            var j = i + 1
            while j < edges.count && edges[j].key == edges[i].key { j += 1 }
            if j - i > 1 {
                for a in i..<j {
                    for b in i..<j where a != b && edges[a].triangle != edges[b].triangle {
                        pairs.append((edges[a].triangle, edges[b].triangle))
                    }
                }
            }
            i = j
        }
        var start = [Int32](repeating: 0, count: count + 1)
        for (t, _) in pairs { start[Int(t) + 1] += 1 }
        for t in 0..<count { start[t + 1] += start[t] }
        var neighbours = [Int32](repeating: 0, count: pairs.count)
        var next = Array(start.dropLast())
        for (t, other) in pairs {
            neighbours[Int(next[Int(t)])] = other
            next[Int(t)] += 1
        }
        return (start, neighbours)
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

    /// Copies one keyframe's charts into the atlas and samples its colours for the gains
    /// (`harmonize`). `image` may be the keyframe at any resolution (the app decodes it scaled down);
    /// the charts' source rectangles are in full-resolution pixels.
    public static func bake(_ plan: inout TextureAtlasPlan, keyframe: Int, image: RGBAImage, fullWidth: Int, into atlas: inout RGBAImage) {
        let ratio = Float(image.width) / Float(fullWidth)
        sampleColours(&plan.colourProbes, keyframe: keyframe, image: image, ratio: ratio)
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

    // MARK: Diffusion

    /// After the bake: every triangle without a picture that a textured one reaches (across edges)
    /// takes a colour from its neighbours. Layer by layer outward from the textured triangles, each
    /// one the mean of its already coloured neighbours, then smoothed a few times among themselves.
    /// The colours go into the palette (quantized more coarsely when there are too many) and the
    /// triangles' corners point to their colour's square. Does nothing without a palette or twice.
    /// Runs `harmonize` first if it has not run: the diffused colours come from the corrected charts.
    public static func fill(_ plan: inout TextureAtlasPlan, atlas: inout RGBAImage) {
        harmonize(&plan, atlas: &atlas)
        guard let palette = plan.palette, !plan.isFilled, let uvs = plan.mesh.uvs else { return }
        let count = plan.chartOf.count
        let mesh = plan.mesh
        let start = plan.neighbourStart, neighbours = plan.neighbours
        let side = Float(atlas.width)
        // 0: no colour yet, 1: textured, 2: diffused.
        var state = [UInt8](repeating: 0, count: count)
        var colour = [SIMD3<Float>](repeating: .zero, count: count)
        for t in 0..<count where plan.chartOf[t] >= 0 {
            let uv = (uvs[Int(mesh.indices[t * 3])] + uvs[Int(mesh.indices[t * 3 + 1])] + uvs[Int(mesh.indices[t * 3 + 2])]) / 3
            colour[t] = atlas.sample(x: uv.x * side - 0.5, y: (1 - uv.y) * side - 0.5)
            state[t] = 1
        }
        var queued = state.map { $0 != 0 }
        var layer: [Int] = []
        for t in 0..<count where state[t] == 0 {
            for n in Int(start[t])..<Int(start[t + 1]) where state[Int(neighbours[n])] == 1 {
                layer.append(t)
                queued[t] = true
                break
            }
        }
        var diffused: [Int] = []
        while !layer.isEmpty {
            let colours = layer.map { t -> SIMD3<Float> in
                var sum = SIMD3<Float>.zero, n: Float = 0
                for i in Int(start[t])..<Int(start[t + 1]) where state[Int(neighbours[i])] != 0 {
                    sum += colour[Int(neighbours[i])]
                    n += 1
                }
                return n > 0 ? sum / n : .zero
            }
            var next: [Int] = []
            for (i, t) in layer.enumerated() {
                colour[t] = colours[i]
                state[t] = 2
                diffused.append(t)
                for n in Int(start[t])..<Int(start[t + 1]) where !queued[Int(neighbours[n])] {
                    queued[Int(neighbours[n])] = true
                    next.append(Int(neighbours[n]))
                }
            }
            layer = next
        }
        guard !diffused.isEmpty else {
            plan.isFilled = true
            return
        }
        // Smoothing: the layers' fronts would show as bands.
        for _ in 0..<4 {
            let smoothed = diffused.map { t -> SIMD3<Float> in
                var sum = colour[t], n: Float = 1
                for i in Int(start[t])..<Int(start[t + 1]) where state[Int(neighbours[i])] != 0 {
                    sum += colour[Int(neighbours[i])]
                    n += 1
                }
                return sum / n
            }
            for (i, t) in diffused.enumerated() { colour[t] = smoothed[i] }
        }

        // The palette: colours quantized until they fit, each square the mean of its colours.
        let cell = paletteCell, gutter = plan.gutter
        let columns = max(1, (palette.width - 2 * gutter) / cell)
        let rows = max(1, (palette.height - 2 * gutter) / cell)
        let capacity = columns * rows
        var step: Float = 4
        var slotOf = [Int](repeating: -1, count: count)
        var sums: [SIMD4<Float>] = []
        while true {
            var slots: [Int32: Int] = [:]
            sums.removeAll(keepingCapacity: true)
            for t in diffused {
                let q = (colour[t] / step).rounded(.down)
                let key = Int32(q.x) << 20 | Int32(q.y) << 10 | Int32(q.z)
                let slot: Int
                if let existing = slots[key] {
                    slot = existing
                } else {
                    slot = sums.count
                    slots[key] = slot
                    sums.append(.zero)
                }
                slotOf[t] = slot
                sums[slot] += SIMD4(colour[t], 1)
            }
            if sums.count <= capacity || step >= 256 { break }
            step *= 2
        }
        for (slot, sum) in sums.enumerated() where slot < capacity {
            let mean = SIMD3(sum.x, sum.y, sum.z) / max(sum.w, 1)
            let c = pointwiseMin(pointwiseMax(mean.rounded(.toNearestOrAwayFromZero), .zero), SIMD3(repeating: 255))
            let texel = SIMD3<UInt8>(UInt8(c.x), UInt8(c.y), UInt8(c.z))
            let x0 = palette.x + gutter + (slot % columns) * cell, y0 = palette.y + gutter + (slot / columns) * cell
            for y in y0..<min(y0 + cell, atlas.height) {
                for x in x0..<min(x0 + cell, atlas.width) { atlas.setTexel(x, y, texel) }
            }
        }

        // The mesh again: diffused triangles get their own corners at their colour's square.
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>]? = mesh.normals.map { _ in [] }
        var newUVs: [SIMD2<Float>] = []
        var indices: [UInt32] = []
        positions.reserveCapacity(mesh.vertexCount + diffused.count)
        newUVs.reserveCapacity(positions.capacity)
        indices.reserveCapacity(mesh.indices.count)
        var kept = [Int32](repeating: -1, count: mesh.vertexCount)
        var split: [Int64: UInt32] = [:]
        func append(_ vertex: Int, uv: SIMD2<Float>) -> UInt32 {
            let index = UInt32(positions.count)
            positions.append(mesh.positions[vertex])
            normals?.append(mesh.normals![vertex])
            newUVs.append(uv)
            return index
        }
        for t in 0..<count {
            let slot = state[t] == 2 ? min(slotOf[t], capacity - 1) : -1
            for corner in 0..<3 {
                let vertex = Int(mesh.indices[t * 3 + corner])
                if slot >= 0 {
                    let key = Int64(vertex) << 16 | Int64(slot)
                    if let existing = split[key] {
                        indices.append(existing)
                    } else {
                        let x = Float(palette.x + gutter + (slot % columns) * cell) + Float(cell) / 2
                        let y = Float(palette.y + gutter + (slot / columns) * cell) + Float(cell) / 2
                        let index = append(vertex, uv: SIMD2(x / side, 1 - y / side))
                        split[key] = index
                        indices.append(index)
                    }
                } else if kept[vertex] >= 0 {
                    indices.append(UInt32(kept[vertex]))
                } else {
                    let index = append(vertex, uv: uvs[vertex])
                    kept[vertex] = Int32(index)
                    indices.append(index)
                }
            }
        }
        if let filled = try? TriangleMesh(positions: positions, indices: indices, normals: normals, uvs: newUVs, material: mesh.material) {
            plan.mesh = filled
        }
        plan.isFilled = true
    }
}
