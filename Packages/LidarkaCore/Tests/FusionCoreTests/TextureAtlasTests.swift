import Foundation
import MeshCore
import Testing
@testable import FusionCore

@Suite("Texture atlas: plan, packing, bake")
struct TextureAtlasTests {
    static let centre = SIMD3<Float>(0, 1, 0)
    static let box = SyntheticScene([.box(min: SIMD3(-0.15, 0.85, -0.15), max: SIMD3(0.15, 1.15, 0.15))])
    static let paint = SyntheticScene.checker(cell: 0.1)
    static let color = CameraIntrinsics.lidarDepth.scaled(toWidth: 480, height: 360)

    /// The fused box, its keyframes (with depth) and their colour images.
    /// `keyframe` picks which of the depth views also keep a colour keyframe.
    static func scan(heights: [Float] = [0.25, 0.6], keyframe: (Int) -> Bool = { _ in true }) -> (mesh: TriangleMesh, keyframes: [TextureKeyframe], images: [RGBAImage]) {
        var poses: [RigidTransform] = []
        for (ring, height) in heights.enumerated() {
            poses += SyntheticScene.orbit(target: centre, radius: 0.8, height: height, count: 6, startAngle: Float(ring) * 0.5)
        }
        let volume = TSDFVolume(parameters: FusionParameters(voxelSize: 0.01))
        var keyframes: [TextureKeyframe] = []
        var images: [RGBAImage] = []
        for (index, pose) in poses.enumerated() {
            let depth = box.depthFrame(intrinsics: .lidarDepth, cameraToWorld: pose)
            volume.integrate(depth)
            guard keyframe(index) else { continue }
            keyframes.append(TextureKeyframe(intrinsics: color, cameraToWorld: pose, depth: depth))
            images.append(box.colorImage(intrinsics: color, cameraToWorld: pose, paint: paint))
        }
        let (mesh, _) = QuickLidarReconstruction.geometry(from: volume.field, options: .init(targetTriangles: 6000))
        return (mesh, keyframes, images)
    }

    static func overlaps(_ a: (x: Int, y: Int, w: Int, h: Int), _ b: (x: Int, y: Int, w: Int, h: Int)) -> Bool {
        a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + b.h && b.y < a.y + a.h
    }

    @Test func shelfPackingNeverOverlapsOrSpills() throws {
        var random = SplitMix64(seed: 7)
        let sizes = (0..<60).map { _ in (Int(random.next() % 90) + 3, Int(random.next() % 90) + 3) }
        let packed = try #require(TextureAtlas.shelfPack(sizes, side: 512))
        for (i, a) in packed.enumerated() {
            #expect(a.w == sizes[i].0 && a.h == sizes[i].1)
            #expect(a.x >= 0 && a.y >= 0 && a.x + a.w <= 512 && a.y + a.h <= 512)
            for b in packed[(i + 1)...] { #expect(!Self.overlaps(a, b)) }
        }
        #expect(TextureAtlas.shelfPack(sizes, side: 64) == nil)
        #expect(TextureAtlas.shelfPack([(600, 4)], side: 512) == nil)
    }

    @Test func thePlanUsesTheAtlasWithoutOverlaps() {
        let (mesh, keyframes, _) = Self.scan()
        let plan = TextureAtlas.plan(mesh, keyframes: keyframes, options: .init(atlasSize: 1024))
        #expect(plan.mesh.triangleCount == mesh.triangleCount)
        #expect(plan.mesh.uvs?.count == plan.mesh.vertexCount)
        #expect(plan.mesh.normals != nil)
        #expect(!plan.charts.isEmpty)
        #expect(plan.scale > 0 && plan.scale <= 1)
        let rects = plan.charts.map { (x: $0.destination.x, y: $0.destination.y, w: $0.destination.width, h: $0.destination.height) }
            + [(x: plan.fallback.x, y: plan.fallback.y, w: plan.fallback.width, h: plan.fallback.height)]
            + (plan.palette.map { [(x: $0.x, y: $0.y, w: $0.width, h: $0.height)] } ?? [])
        for (i, a) in rects.enumerated() {
            #expect(a.x >= 0 && a.y >= 0 && a.x + a.w <= 1024 && a.y + a.h <= 1024)
            for b in rects[(i + 1)...] { #expect(!Self.overlaps(a, b)) }
        }
        for uv in plan.mesh.uvs! {
            #expect(uv.x >= 0 && uv.x <= 1 && uv.y >= 0 && uv.y <= 1)
        }
        #expect(plan.charts.reduce(0) { $0 + $1.triangles } + plan.unseenTriangles == mesh.triangleCount)
        // Seam smoothing keeps charts few: far fewer than triangles.
        #expect(plan.charts.count < mesh.triangleCount / 20)
    }

    /// A flat side two photos see: its left half a little better in the one, its right half in the other.
    @Test(arguments: [(Float(0.9), 1), (Float(0.3), 2)])
    func aSideGoesToOnePhotoThatSeesItWell(_ other: Float, _ photos: Int) throws {
        let side = 10
        var positions: [SIMD3<Float>] = [], indices: [UInt32] = []
        for y in 0...side { for x in 0...side { positions.append(SIMD3(Float(x), Float(y), 0) * 0.01) } }
        for y in 0..<side {
            for x in 0..<side {
                let a = UInt32(y * (side + 1) + x), b = a + 1, c = a + UInt32(side) + 1, d = c + 1
                indices += [a, b, d, a, d, c]
            }
        }
        let mesh = try TriangleMesh(positions: positions, indices: indices)
        let isLeft = (0..<mesh.triangleCount).map { $0 / 2 % side < side / 2 }
        var choice = isLeft.map { $0 ? 4 : 7 }
        TextureAtlas.joinRegions(
            &choice, mesh: mesh, areas: TextureAtlas.Geometry(mesh).areas,
            candidates: .init(
                start: (0...mesh.triangleCount).map { Int32(2 * $0) }, keyframe: isLeft.flatMap { _ in [4, 7] },
                score: isLeft.flatMap { $0 ? [1, other] : [other, 1] }, strict: isLeft.flatMap { _ in [true, true] }),
            adjacency: TextureAtlas.triangleAdjacency(mesh), cost: 0.01)
        #expect(Set(choice).count == photos)
        // Not worth it: as it was.
        if photos == 2 { #expect(choice == isLeft.map { $0 ? 4 : 7 }) }
    }

    @Test func seamsThatCostLeaveFewerCharts() {
        let (mesh, keyframes, _) = Self.scan()
        let voted = TextureAtlas.plan(mesh, keyframes: keyframes, options: .init(atlasSize: 1024))
        let joined = TextureAtlas.plan(mesh, keyframes: keyframes, options: .init(atlasSize: 1024, seamCost: 0.03))
        #expect(joined.charts.count * 2 < voted.charts.count && joined.unseenTriangles == voted.unseenTriangles)
        #expect(joined.charts.reduce(0) { $0 + $1.triangles } + joined.unseenTriangles == mesh.triangleCount)
    }

    @Test func bakedTexelsShowWhatTheCamerasSaw() throws {
        let (mesh, keyframes, images) = Self.scan()
        var plan = TextureAtlas.plan(mesh, keyframes: keyframes, options: .init(atlasSize: 1024))
        var atlas = TextureAtlas.emptyAtlas(for: plan)
        for k in plan.usedKeyframes {
            TextureAtlas.bake(&plan, keyframe: k, image: images[k], fullWidth: Self.color.width, into: &atlas)
        }
        let textured = plan.mesh
        let uvs = try #require(textured.uvs)
        var checked = 0, matching = 0
        for t in 0..<textured.triangleCount {
            let (a, b, c) = textured.triangle(t)
            let centroid = (a + b + c) / 3
            // Skip triangles near a checker border or a box edge, where one texel can go either way.
            let cell = centroid / 0.1
            let fraction = cell - cell.rounded(.down)
            let nearBorder = [fraction.x, fraction.y, fraction.z].contains { $0 < 0.15 || $0 > 0.85 }
            if nearBorder { continue }
            let uv = (uvs[Int(textured.indices[t * 3])] + uvs[Int(textured.indices[t * 3 + 1])] + uvs[Int(textured.indices[t * 3 + 2])]) / 3
            let texel = atlas.color(atUV: uv)
            if texel == TextureAtlas.Options().fallbackColor { continue }
            checked += 1
            if texel == Self.paint(centroid) { matching += 1 }
        }
        #expect(checked > 200)
        #expect(Float(matching) / Float(max(checked, 1)) > 0.9, "\(matching) of \(checked)")
    }

    /// Depth from all around, colour only from the front half (+z): the back face has no keyframe.
    static func frontOnlyScan() -> (mesh: TriangleMesh, keyframes: [TextureKeyframe], images: [RGBAImage]) {
        Self.scan(heights: [0.25, 0.6]) { index in
            let angle = (index < 6 ? 0 : 0.5) + 2 * Float.pi * Float(index % 6) / 6
            return sinf(angle) > 0.5
        }
    }

    @Test func withoutDiffusionSurfacesNoCameraSawGetTheNeutralColour() throws {
        let (mesh, keyframes, images) = Self.frontOnlyScan()
        var plan = TextureAtlas.plan(mesh, keyframes: keyframes, options: .init(atlasSize: 1024, diffuses: false))
        #expect(plan.palette == nil)
        #expect(plan.stats.diffusedTriangles == 0 && plan.stats.neutralTriangles == plan.unseenTriangles)
        #expect(plan.unseenTriangles > 0)
        var atlas = TextureAtlas.emptyAtlas(for: plan)
        for k in plan.usedKeyframes {
            TextureAtlas.bake(&plan, keyframe: k, image: images[k], fullWidth: Self.color.width, into: &atlas)
        }
        let uvs = try #require(plan.mesh.uvs)
        for t in 0..<plan.mesh.triangleCount {
            let (a, b, c) = plan.mesh.triangle(t)
            guard faceNormal(a, b, c).z < -0.9 else { continue }
            #expect(atlas.color(atUV: uvs[Int(plan.mesh.indices[t * 3])]) == TextureAtlas.Options().fallbackColor)
        }
    }

    @Test func anOccludedKeyframeIsNotUsed() {
        // A wall between the camera and a triangle: the keyframe's depth is nearer.
        let wall = SyntheticScene([.box(min: SIMD3(-1, -1, -0.6), max: SIMD3(1, 1, -0.5))])
        let depth = wall.depthFrame(intrinsics: .lidarDepth, cameraToWorld: .identity)
        let keyframe = TextureKeyframe(intrinsics: Self.color, cameraToWorld: .identity, depth: depth)
        let behind = (SIMD3<Float>(-0.05, -0.05, -1), SIMD3<Float>(0.05, -0.05, -1), SIMD3<Float>(0, 0.05, -1))
        let normal = faceNormal(behind.0, behind.1, behind.2)
        let options = TextureAtlas.Options()
        #expect(TextureAtlas.score(of: behind, centroid: SIMD3(0, -0.0167, -1), normal: normal, in: keyframe, worldToCamera: .identity, options: options) == nil)
        let open = TextureKeyframe(intrinsics: Self.color, cameraToWorld: .identity)
        #expect(TextureAtlas.score(of: behind, centroid: SIMD3(0, -0.0167, -1), normal: normal, in: open, worldToCamera: .identity, options: options) != nil)
        // Seen from behind: never.
        let flipped = (behind.0, behind.2, behind.1)
        #expect(TextureAtlas.score(of: flipped, centroid: SIMD3(0, -0.0167, -1), normal: -normal, in: open, worldToCamera: .identity, options: options) == nil)
    }

    @Test func imagePixelsSampleBilinearAndClamp() {
        var image = RGBAImage(width: 2, height: 1, fill: SIMD3(0, 0, 0))
        image.setTexel(1, 0, SIMD3(200, 100, 50))
        #expect(image.texel(1, 0) == SIMD3(200, 100, 50))
        #expect(image.sample(x: 0.5, y: 0) == SIMD3(100, 50, 25))
        #expect(image.sample(x: -3, y: 9) == SIMD3(0, 0, 0))
        #expect(image.sample(x: 7, y: 0) == SIMD3(200, 100, 50))
        #expect(image.isOpaque)
    }

    // MARK: Choice, fallback, diffusion

    @Test func theBudgetGoesToTheKeyframesThatCoverTheMost() {
        let (mesh, all, _) = Self.scan()
        // Eight copies of the first view, then all twelve: picked evenly in time, four keyframes
        // would be three views, one of them twice.
        let bunched = Array(repeating: all[0], count: 8) + all
        let evenly = (0..<4).map { bunched[$0 * bunched.count / 4] }
        let even = TextureAtlas.plan(mesh, keyframes: evenly, options: .init(atlasSize: 1024))
        let covered = TextureAtlas.plan(mesh, keyframes: bunched, options: .init(atlasSize: 1024, maxKeyframes: 4))
        #expect(covered.stats.scoredKeyframes == 20)
        #expect(covered.stats.chosenKeyframes == 4)
        #expect(covered.unseenTriangles < even.unseenTriangles, "\(covered.unseenTriangles) vs \(even.unseenTriangles)")
        #expect(covered.stats.texturedTriangles > even.stats.texturedTriangles)
        // Without a budget, the copies add nothing: at most the twelve views.
        let free = TextureAtlas.plan(mesh, keyframes: bunched, options: .init(atlasSize: 1024))
        #expect(free.stats.chosenKeyframes <= 12)
        #expect(!free.stats.keyframeBudgetHit)
        #expect(free.stats.missBudget == 0)
        #expect(free.unseenTriangles <= covered.unseenTriangles)
        // One keyframe: the others would still add surface, and what only they saw well counts as the budget's.
        let one = TextureAtlas.plan(mesh, keyframes: bunched, options: .init(atlasSize: 1024, maxKeyframes: 1))
        #expect(one.stats.keyframeBudgetHit)
        #expect(one.stats.missBudget > 0)
    }

    @Test func theNumbersAddUp() {
        let (mesh, keyframes, _) = Self.frontOnlyScan()
        let stats = TextureAtlas.plan(mesh, keyframes: keyframes, options: .init(atlasSize: 1024)).stats
        #expect(stats.triangles == mesh.triangleCount)
        #expect(stats.texturedTriangles + stats.fallbackTriangles + stats.diffusedTriangles + stats.neutralTriangles == stats.triangles)
        let missed = stats.missOutside + stats.missPartial + stats.missOblique + stats.missOccluded + stats.missBudget
        #expect(missed == stats.fallbackTriangles + stats.unseenTriangles)
        // The back face: no keyframe in front of it.
        #expect(stats.missOutside > 0)
        #expect(stats.unseenArea > 0 && stats.unseenArea < stats.area)
        #expect(abs(stats.unseenShare - Double(stats.unseenTriangles) / Double(stats.triangles)) < 1e-12)
    }

    @Test func theFallbackTexturesAGrazingWall() throws {
        // A floor 2 × 1 m in cells of 10 cm, the camera 20 cm above its near edge looking along it:
        // most of it is seen at under 15° (cosine ≤ 0.25).
        var positions: [SIMD3<Float>] = [], indices: [UInt32] = []
        for j in 0...10 {
            for i in 0...20 { positions.append(SIMD3(Float(i) * 0.1, Float(j) * 0.1 - 0.5, 0)) }
        }
        for j in 0..<10 {
            for i in 0..<20 {
                let a = UInt32(j * 21 + i), b = a + 1, c = a + 21, d = c + 1
                indices += [a, b, d, a, d, c]
            }
        }
        let floor = try TriangleMesh(positions: positions, indices: indices)
        let keyframe = TextureKeyframe(intrinsics: Self.color, cameraToWorld: .lookAt(eye: SIMD3(-0.3, 0, 0.2), target: SIMD3(2, 0, 0), up: SIMD3(0, 0, 1)))
        let strict = TextureAtlas.plan(floor, keyframes: [keyframe], options: .init(atlasSize: 1024, fallbackViewCosine: 0.25))
        let plan = TextureAtlas.plan(floor, keyframes: [keyframe], options: .init(atlasSize: 1024))
        // Both passes see the same misses; only the fallback textures the oblique ones.
        #expect(plan.stats.missOblique == strict.stats.missOblique && plan.stats.missOblique > 100)
        #expect(plan.stats.fallbackTriangles > strict.stats.fallbackTriangles + 100)
        #expect(plan.stats.texturedTriangles == strict.stats.texturedTriangles)
        #expect(plan.unseenTriangles < strict.unseenTriangles)
        for uv in try #require(plan.mesh.uvs) {
            #expect(uv.x >= 0 && uv.x <= 1 && uv.y >= 0 && uv.y <= 1)
        }
    }

    @Test func aTriangleCutByThePictureIsClampedToIt() throws {
        // One triangle 1 m in front of the camera, two corners outside the picture (by less than half of it).
        let triangle = try TriangleMesh(
            positions: [SIMD3(-0.8, -0.5, -1), SIMD3(0.8, -0.5, -1), SIMD3(0, 0.5, -1)], indices: [0, 1, 2])
        let keyframe = TextureKeyframe(intrinsics: Self.color, cameraToWorld: .identity)
        let plan = TextureAtlas.plan(triangle, keyframes: [keyframe], options: .init(atlasSize: 512))
        #expect(plan.stats.missPartial == 1)
        #expect(plan.stats.fallbackTriangles == 1)
        let chart = try #require(plan.charts.first)
        // The crop stays inside the picture; the UVs inside the chart.
        #expect(chart.source.x >= -2 && chart.source.y >= -2)
        #expect(chart.source.x + chart.source.width <= Float(Self.color.width) + 2)
        #expect(chart.source.y + chart.source.height <= Float(Self.color.height) + 2)
        for uv in try #require(plan.mesh.uvs) {
            let x = uv.x * 512, y = (1 - uv.y) * 512
            #expect(x >= Float(chart.destination.x) && x <= Float(chart.destination.x + chart.destination.width))
            #expect(y >= Float(chart.destination.y) && y <= Float(chart.destination.y + chart.destination.height))
        }
        // Its centre in the picture but its corners metres outside it: no fallback.
        let huge = try TriangleMesh(positions: [SIMD3(-3, -1, -1), SIMD3(3, -1, -1), SIMD3(0, 2, -1)], indices: [0, 1, 2])
        let none = TextureAtlas.plan(huge, keyframes: [keyframe], options: .init(atlasSize: 512))
        #expect(none.stats.missPartial == 1 && none.stats.fallbackTriangles == 0 && none.stats.neutralTriangles == 1)
    }

    @Test func diffusionColoursWhatNoCameraSawFromItsNeighbours() throws {
        let (mesh, keyframes, images) = Self.frontOnlyScan()
        var plan = TextureAtlas.plan(mesh, keyframes: keyframes, options: .init(atlasSize: 1024))
        let palette = try #require(plan.palette)
        #expect(plan.unseenTriangles > 0)
        // The box is one closed surface: every unseen triangle is reached.
        #expect(plan.stats.diffusedTriangles == plan.unseenTriangles)
        #expect(plan.stats.neutralTriangles == 0)
        var atlas = TextureAtlas.emptyAtlas(for: plan)
        for k in plan.usedKeyframes {
            TextureAtlas.bake(&plan, keyframe: k, image: images[k], fullWidth: Self.color.width, into: &atlas)
        }
        let before = plan.mesh
        let beforeUVs = try #require(before.uvs)
        // The colours diffusion starts from: the textured triangles' (at their centres, as `fill` reads them).
        var low = SIMD3<Float>(repeating: 255), high = SIMD3<Float>(repeating: 0)
        for t in 0..<before.triangleCount where plan.chartOf[t] >= 0 {
            let uv = (0..<3).map { beforeUVs[Int(before.indices[t * 3 + $0])] }.reduce(.zero, +) / 3
            let source = atlas.sample(x: uv.x * 1024 - 0.5, y: (1 - uv.y) * 1024 - 0.5)
            low = pointwiseMin(low, source)
            high = pointwiseMax(high, source)
        }
        TextureAtlas.fill(&plan, atlas: &atlas)
        #expect(plan.isFilled)
        let after = plan.mesh
        let uvs = try #require(after.uvs)
        #expect(after.triangleCount == mesh.triangleCount)
        let neutral = TextureAtlas.Options().fallbackColor
        var back = 0
        for t in 0..<after.triangleCount {
            let corners = (0..<3).map { uvs[Int(after.indices[t * 3 + $0])] }
            let (a, b, c) = after.triangle(t)
            guard faceNormal(a, b, c).z < -0.9 else {
                // Textured triangles keep their UVs.
                if plan.chartOf[t] >= 0 {
                    #expect(corners == (0..<3).map { beforeUVs[Int(before.indices[t * 3 + $0])] })
                }
                continue
            }
            back += 1
            // A flat colour from the palette, a blend of the textured colours, not the neutral grey.
            #expect(corners[0] == corners[1] && corners[1] == corners[2])
            let x = corners[0].x * 1024, y = (1 - corners[0].y) * 1024
            #expect(x > Float(palette.x) && x < Float(palette.x + palette.width))
            #expect(y > Float(palette.y) && y < Float(palette.y + palette.height))
            let colour = atlas.color(atUV: corners[0])
            #expect(colour != neutral)
            let value = SIMD3<Float>(Float(colour.x), Float(colour.y), Float(colour.z))
            #expect(all(value .>= low - 1) && all(value .<= high + 1), "\(value) outside \(low)…\(high)")
        }
        #expect(back > 20)
        // Twice does nothing.
        let once = plan.mesh
        TextureAtlas.fill(&plan, atlas: &atlas)
        #expect(plan.mesh == once)
    }
}
