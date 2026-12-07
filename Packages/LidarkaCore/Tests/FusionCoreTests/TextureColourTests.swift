import Foundation
import MeshCore
import Testing
@testable import FusionCore

/// The colour step (`TextureAtlas.harmonize`): a box painted with a known albedo, every keyframe taken
/// at its own exposure and white balance.
@Suite("Texture colour: keyframe gains and seam levelling")
struct TextureColourTests {
    static let centre = SIMD3<Float>(0, 1, 0)
    static let box = SyntheticScene([.box(min: SIMD3(-0.15, 0.85, -0.15), max: SIMD3(0.15, 1.15, 0.15))])
    static let color = CameraIntrinsics.lidarDepth.scaled(toWidth: 480, height: 360)

    /// The true colour: smooth gradients (where seams show) under a mild 5 cm checker (detail the
    /// levelling must not take for light). The cells are offset by half a cell: the box's faces lie
    /// mid-cell, not on a cell's border.
    static func albedo(_ p: SIMD3<Float>) -> SIMD3<Float> {
        let q = p - centre
        let base = SIMD3<Float>(150 + 40 * sinf(9 * q.x + 1), 130 + 35 * sinf(11 * q.y), 110 + 30 * cosf(10 * q.z))
        let cell = checkerCell(p).rounded(.down)
        return (Int(cell.x) + Int(cell.y) + Int(cell.z)) & 1 == 1 ? base * 0.85 : base
    }

    static func checkerCell(_ p: SIMD3<Float>) -> SIMD3<Float> { (p + 0.025) / 0.05 }

    struct Scan {
        var mesh: TriangleMesh
        var keyframes: [TextureKeyframe]
        var images: [RGBAImage]
        /// Each keyframe's exposure × white balance (geometric mean 1 per channel).
        var exposures: [SIMD3<Float>]
    }

    /// The fused box and its keyframes, keyframe k's picture = albedo × `exposure(k)` (clipped).
    /// `extra(k, pose, point, colour)` changes keyframe k's colour of a point further.
    static func scan(
        exposure: (Int, inout SplitMix64) -> SIMD3<Float> = randomExposure,
        extra: ((Int, RigidTransform, SIMD3<Float>, SIMD3<Float>) -> SIMD3<Float>)? = nil
    ) -> Scan {
        var poses: [RigidTransform] = []
        for (ring, height) in [Float(0.25), 0.6].enumerated() {
            poses += SyntheticScene.orbit(target: centre, radius: 0.8, height: height, count: 6, startAngle: Float(ring) * 0.5)
        }
        var random = SplitMix64(seed: 11)
        var exposures = poses.indices.map { exposure($0, &random) }
        // Geometric mean 1: the texture should come out at the albedo's own level.
        var logMean = SIMD3<Float>.zero
        for e in exposures { logMean += SIMD3(logf(e.x), logf(e.y), logf(e.z)) }
        logMean /= Float(exposures.count)
        let norm = SIMD3(expf(logMean.x), expf(logMean.y), expf(logMean.z))
        exposures = exposures.map { $0 / norm }
        let volume = TSDFVolume(parameters: FusionParameters(voxelSize: 0.01))
        var keyframes: [TextureKeyframe] = []
        var images: [RGBAImage] = []
        for (index, pose) in poses.enumerated() {
            let depth = box.depthFrame(intrinsics: .lidarDepth, cameraToWorld: pose)
            volume.integrate(depth)
            keyframes.append(TextureKeyframe(intrinsics: color, cameraToWorld: pose, depth: depth))
            let gain = exposures[index]
            images.append(box.colorImage(intrinsics: color, cameraToWorld: pose) { point in
                var value = albedo(point) * gain
                if let extra { value = extra(index, pose, point, value) }
                let c = pointwiseMin(pointwiseMax(value.rounded(.toNearestOrAwayFromZero), .zero), SIMD3(repeating: 255))
                return SIMD3<UInt8>(UInt8(c.x), UInt8(c.y), UInt8(c.z))
            })
        }
        let (mesh, _) = QuickLidarReconstruction.geometry(from: volume.field, options: .init(targetTriangles: 6000))
        return Scan(mesh: mesh, keyframes: keyframes, images: images, exposures: exposures)
    }

    /// Exposure ×0.67…1.5, white balance ±8 % per channel.
    static func randomExposure(_ index: Int, _ random: inout SplitMix64) -> SIMD3<Float> {
        func uniform(_ range: Float) -> Float { (Float(random.next() >> 40) / Float(1 << 24) * 2 - 1) * range }
        let exposure = expf(uniform(0.4))
        return SIMD3(exposure * expf(uniform(0.08)), exposure * expf(uniform(0.08)), exposure * expf(uniform(0.08)))
    }

    /// Plan, bake every used keyframe, harmonize (or not).
    static func bake(_ scan: Scan, harmonizes: Bool = true, keyframes: [Int]? = nil) -> (plan: TextureAtlasPlan, atlas: RGBAImage) {
        let chosen = keyframes ?? Array(scan.keyframes.indices)
        var plan = TextureAtlas.plan(
            scan.mesh, keyframes: chosen.map { scan.keyframes[$0] }, options: .init(atlasSize: 1024, harmonizesColour: harmonizes))
        var atlas = TextureAtlas.emptyAtlas(for: plan)
        for k in plan.usedKeyframes {
            TextureAtlas.bake(&plan, keyframe: k, image: scan.images[chosen[k]], fullWidth: color.width, into: &atlas)
        }
        TextureAtlas.harmonize(&plan, atlas: &atlas)
        return (plan, atlas)
    }

    /// Mean |texture − albedo| (levels) over pictured triangles away from the checker's edges, after
    /// the best global gain per channel (a texture's overall exposure is arbitrary).
    static func albedoError(_ plan: TextureAtlasPlan, _ atlas: RGBAImage) -> Double {
        let mesh = plan.mesh
        guard let uvs = mesh.uvs else { return .infinity }
        var pairs: [(texture: SIMD3<Float>, truth: SIMD3<Float>)] = []
        for t in 0..<mesh.triangleCount where plan.chartOf[t] >= 0 {
            let (a, b, c) = mesh.triangle(t)
            let centroid = (a + b + c) / 3
            let cell = checkerCell(centroid)
            let fraction = cell - cell.rounded(.down)
            if [fraction.x, fraction.y, fraction.z].contains(where: { $0 < 0.2 || $0 > 0.8 }) { continue }
            let uv = (uvs[Int(mesh.indices[t * 3])] + uvs[Int(mesh.indices[t * 3 + 1])] + uvs[Int(mesh.indices[t * 3 + 2])]) / 3
            let texel = atlas.color(atUV: uv)
            pairs.append((SIMD3(Float(texel.x), Float(texel.y), Float(texel.z)), albedo(centroid)))
        }
        var dot = SIMD3<Float>.zero, square = SIMD3<Float>.zero
        for pair in pairs {
            dot += pair.texture * pair.truth
            square += pair.texture * pair.texture
        }
        guard pairs.count > 100 else { return .infinity }
        let scale = dot / square
        let error = pairs.reduce(0.0) { $0 + Double(absolute($1.texture * scale - $1.truth).sum() / 3) }
        return error / Double(pairs.count)
    }

    @Test func gainsAndLevellingBringTheTextureBackToTheAlbedo() throws {
        let scan = Self.scan()
        let (rawPlan, rawAtlas) = Self.bake(scan, harmonizes: false)
        #expect(rawPlan.colour == nil)
        let (plan, atlas) = Self.bake(scan)
        let colour = try #require(plan.colour)
        #expect(!colour.identity)
        #expect(colour.keyframes == plan.usedKeyframes.count)
        #expect(colour.solvedKeyframes == colour.keyframes)
        #expect(colour.samples > 300 && colour.seamEdges > 100)
        // Overlaps: the same triangle in two keyframes.
        #expect(colour.overlapAfter < 0.2 * colour.overlapBefore, "overlap \(colour.overlapBefore) → \(colour.overlapAfter)")
        // Seams: most of the step gone.
        #expect(colour.seamAfter < 0.35 * colour.seamBefore, "seams \(colour.seamBefore) → \(colour.seamGains) → \(colour.seamAfter)")
        #expect(colour.seamGains < colour.seamBefore && colour.seamAfter <= colour.seamGains)
        // The texture against the true albedo.
        let before = Self.albedoError(rawPlan, rawAtlas), after = Self.albedoError(plan, atlas)
        #expect(after < 0.4 * before, "albedo error \(before) → \(after)")
        #expect(after < 6, "albedo error \(after)")
        // The gains undo the exposures: g · e is the same for every keyframe.
        let logs = plan.usedKeyframes.map { k -> SIMD3<Float> in
            let product = plan.keyframeGains[k] * scan.exposures[k]
            return SIMD3(logf(product.x), logf(product.y), logf(product.z))
        }
        let mean = logs.reduce(.zero, +) / Float(logs.count)
        let spread = logs.map { absolute($0 - mean).max() }.max() ?? 0
        #expect(spread < 0.05, "log(gain × exposure) spread \(spread)")
        print("colour: overlap \(colour.overlapBefore) → \(colour.overlapAfter) · seams \(colour.seamBefore) → \(colour.seamGains) → \(colour.seamCharts) → \(colour.seamAfter) · albedo error \(before) → \(after) · gain spread \(spread)")
    }

    @Test func chartOffsetsAndLevellingTakeWhatOneGainCannot() throws {
        // Each picture 30 % brighter on one side than on the other (vignetting, the camera's local tone
        // mapping), the side alternating: no single gain per keyframe fits.
        let scan = Self.scan(extra: { index, pose, point, value in
            let local = pose.inverse.apply(point)
            guard let pixel = Self.color.project(local)?.pixel else { return value }
            let across = pixel.x / Float(Self.color.width) - 0.5
            return value * (1 + 0.3 * across * (index % 2 == 0 ? 1 : -1))
        })
        let (rawPlan, rawAtlas) = Self.bake(scan, harmonizes: false)
        let (plan, atlas) = Self.bake(scan)
        let colour = try #require(plan.colour)
        #expect(colour.seamCharts < colour.seamGains)
        #expect(colour.seamAfter < 0.75 * colour.seamGains, "seams \(colour.seamBefore) → \(colour.seamGains) → \(colour.seamCharts) → \(colour.seamAfter)")
        #expect(colour.seamAfter < 0.35 * colour.seamBefore)
        let before = Self.albedoError(rawPlan, rawAtlas), after = Self.albedoError(plan, atlas)
        #expect(after < 0.5 * before, "albedo error \(before) → \(after)")
        print("colour, uneven pictures: seams \(colour.seamBefore) → \(colour.seamGains) → \(colour.seamCharts) → \(colour.seamAfter) · albedo error \(before) → \(after)")
    }

    @Test func oneKeyframeChangesNothingAndNoOverlapKeepsTheGainsAtOne() throws {
        let scan = Self.scan()
        // One keyframe: nothing to compare.
        let (plan, atlas) = Self.bake(scan, keyframes: [0])
        let (_, raw) = Self.bake(scan, harmonizes: false, keyframes: [0])
        let colour = try #require(plan.colour)
        #expect(colour.identity && colour.seamEdges == 0)
        #expect(atlas == raw)
        // Two keyframes on opposite sides: (almost) no triangle seen by both, so no gains; where their
        // charts meet (the box's edges) the chart offsets and the levelling still even the step out.
        let (opposite, _) = Self.bake(scan, keyframes: [0, 3])
        let stats = try #require(opposite.colour)
        #expect(stats.identity && stats.samples < TextureAtlas.minGainSamples)
        #expect(opposite.keyframeGains.allSatisfy { $0 == SIMD3(repeating: 1) })
        #expect(stats.seamEdges > 0 && stats.seamAfter < stats.seamBefore, "seams \(stats.seamBefore) → \(stats.seamAfter)")
    }

    @Test func aWildExposureIsClampedAndAHighlightIsAnOutlier() throws {
        // Keyframe 4 four times brighter (clipped), keyframe 7 with a highlight on part of what it sees.
        let scan = Self.scan(exposure: { index, random in
            index == 4 ? SIMD3(repeating: 4) : Self.randomExposure(index, &random)
        }, extra: { index, _, point, value in
            guard index == 7, point.y > 1.05 else { return value }
            return value + SIMD3(repeating: 90)
        })
        let (plan, atlas) = Self.bake(scan)
        let colour = try #require(plan.colour)
        let gains = plan.keyframeGains
        #expect(gains.allSatisfy { $0.min() >= 0.5 - 1e-4 && $0.max() <= 2 + 1e-4 })
        #expect(colour.outliers > 0)
        // The others still agree.
        let used = plan.usedKeyframes.filter { $0 != 4 && $0 != 7 }
        let logs = used.map { k -> SIMD3<Float> in
            let product = gains[k] * scan.exposures[k]
            return SIMD3(logf(product.x), logf(product.y), logf(product.z))
        }
        let mean = logs.reduce(.zero, +) / Float(max(logs.count, 1))
        let spread = logs.map { absolute($0 - mean).max() }.max() ?? 0
        #expect(spread < 0.08, "log(gain × exposure) spread \(spread)")
        #expect(colour.seamAfter < colour.seamBefore)
        #expect(atlas.width == 1024)
    }

    @Test func diffusionAndCutOutsUseTheCorrectedColours() throws {
        let scan = Self.scan()
        // Colour only from the front half: the back is diffused.
        let front = scan.keyframes.indices.filter { scan.keyframes[$0].cameraToWorld.translation.z > 0.2 }
        var (plan, atlas) = Self.bake(scan, keyframes: front)
        #expect(plan.isHarmonized && plan.unseenTriangles > 0)
        let corrected = atlas
        let mesh = plan.mesh
        let uvs = try #require(mesh.uvs)
        var low = SIMD3<Float>(repeating: 255), high = SIMD3<Float>(repeating: 0)
        for t in 0..<mesh.triangleCount where plan.chartOf[t] >= 0 {
            let uv = (0..<3).map { uvs[Int(mesh.indices[t * 3 + $0])] }.reduce(.zero, +) / 3
            let value = atlas.sample(x: uv.x * 1024 - 0.5, y: (1 - uv.y) * 1024 - 0.5)
            low = pointwiseMin(low, value)
            high = pointwiseMax(high, value)
        }
        TextureAtlas.fill(&plan, atlas: &atlas)
        let filled = try #require(plan.mesh.uvs)
        var diffused = 0
        for t in 0..<plan.mesh.triangleCount where plan.chartOf[t] < 0 {
            let colour = atlas.color(atUV: filled[Int(plan.mesh.indices[t * 3])])
            let value = SIMD3<Float>(Float(colour.x), Float(colour.y), Float(colour.z))
            #expect(all(value .>= low - 1) && all(value .<= high + 1))
            diffused += 1
        }
        #expect(diffused > 20)
        // `fill` alone harmonizes first.
        var (lazy, lazyAtlas) = { () -> (TextureAtlasPlan, RGBAImage) in
            var plan = TextureAtlas.plan(scan.mesh, keyframes: front.map { scan.keyframes[$0] }, options: .init(atlasSize: 1024))
            var atlas = TextureAtlas.emptyAtlas(for: plan)
            for k in plan.usedKeyframes {
                TextureAtlas.bake(&plan, keyframe: k, image: scan.images[front[k]], fullWidth: Self.color.width, into: &atlas)
            }
            return (plan, atlas)
        }()
        TextureAtlas.fill(&lazy, atlas: &lazyAtlas)
        #expect(lazy.isHarmonized && lazy.colour != nil)
        #expect(lazyAtlas == atlas)
        // Twice does nothing.
        let once = atlas
        TextureAtlas.harmonize(&plan, atlas: &atlas)
        #expect(atlas == once)
        // A cut-out keeps the corrected texels as they are.
        let kept = (0..<mesh.triangleCount).filter { plan.chartOf[$0] >= 0 }.prefix(200)
        var indices: [UInt32] = []
        for t in kept { indices += mesh.indices[(t * 3)..<(t * 3 + 3)] }
        let cut = CutOutTexture.apply(uvs: uvs, indices: indices, atlas: corrected, options: .init(maxCropShare: 0))
        let t = try #require(kept.first)
        let uv = (0..<3).map { uvs[Int(mesh.indices[t * 3 + $0])] }.reduce(.zero, +) / 3
        #expect(cut.atlas.color(atUV: uv) == corrected.color(atUV: uv))
    }

    @Test func theSolverPiecesHold() throws {
        // Cholesky on a small SPD system.
        let matrix: [Double] = [4, 1, 0, 1, 3, 1, 0, 1, 2]
        let rhs: [SIMD3<Double>] = [SIMD3(1, 2, 3), SIMD3(2, 0, 1), SIMD3(3, 1, 0)]
        let x = try #require(TextureAtlas.choleskySolve(matrix, rhs, size: 3))
        for i in 0..<3 {
            var y = SIMD3<Double>.zero
            for j in 0..<3 { y += matrix[i * 3 + j] * x[j] }
            #expect(abs(y.x - rhs[i].x) < 1e-9 && abs(y.y - rhs[i].y) < 1e-9 && abs(y.z - rhs[i].z) < 1e-9)
        }
        #expect(TextureAtlas.choleskySolve([1, 2, 2, 1], [.zero, .zero], size: 2) == nil)
        // Clamp: ½…2, and ±25 % between channels.
        let wild = TextureAtlas.clampLogGain(SIMD3(2, 0, -2))
        #expect(wild.max() <= logf(2) + 1e-6 && wild.min() >= -logf(2) - 1e-6)
        let tinted = TextureAtlas.clampLogGain(SIMD3(0.5, 0, 0))
        #expect(abs(tinted.x - 0.5 / 3) <= logf(1.25) + 1e-6 && tinted.y == 0 && tinted.z == 0)
        #expect(TextureAtlas.clampLogGain(SIMD3(0.1, 0.05, 0)) == SIMD3(0.1, 0.05, 0))
    }
}
