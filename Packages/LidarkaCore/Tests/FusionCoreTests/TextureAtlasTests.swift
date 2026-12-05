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

    @Test func bakedTexelsShowWhatTheCamerasSaw() throws {
        let (mesh, keyframes, images) = Self.scan()
        let plan = TextureAtlas.plan(mesh, keyframes: keyframes, options: .init(atlasSize: 1024))
        var atlas = TextureAtlas.emptyAtlas(for: plan)
        for k in plan.usedKeyframes {
            TextureAtlas.bake(plan, keyframe: k, image: images[k], fullWidth: Self.color.width, into: &atlas)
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

    @Test func surfacesNoCameraSawGetTheNeutralColour() throws {
        // Depth from all around, colour only from the front half (+z): the back face has no keyframe.
        let (mesh, keyframes, images) = Self.scan(heights: [0.25, 0.6]) { index in
            let angle = (index < 6 ? 0 : 0.5) + 2 * Float.pi * Float(index % 6) / 6
            return sinf(angle) > 0.5
        }
        let plan = TextureAtlas.plan(mesh, keyframes: keyframes, options: .init(atlasSize: 1024))
        #expect(plan.unseenTriangles > 0)
        var atlas = TextureAtlas.emptyAtlas(for: plan)
        for k in plan.usedKeyframes {
            TextureAtlas.bake(plan, keyframe: k, image: images[k], fullWidth: Self.color.width, into: &atlas)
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
}
