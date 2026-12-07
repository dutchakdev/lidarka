import Foundation
import MeshCore
import Testing
@testable import FusionCore

/// Spike S-AI-2 «Вирізати предмет» on synthetic scenes: a vase on a cabinet in a room, masks from the
/// scene itself (perfect, then with errors), kept and removed area against the ground truth.
@Suite("Object cleanup: masks to «cut out the object»", .tags(.heavy), .heavyRuns)
struct ObjectCleanupTests {
    /// The masks' grid: the colour camera at 256 × 192 (the LiDAR's grid).
    static let maskCamera = CameraIntrinsics.wideColor.scaled(toWidth: 256, height: 192)

    /// 36 keyframes in three rings around the vase, as a Quick LiDAR object scan walks around it.
    static func poses(_ scene: SyntheticTabletop, portrait: Bool = false) -> [RigidTransform] {
        SyntheticTabletop.orbit(around: scene.objectCenter, radius: 0.55, heights: [0.12, 0.3, 0.5], perRing: 12, portrait: portrait)
    }

    static func views(
        _ scene: SyntheticTabletop, poses: [RigidTransform], mask: (Int, RigidTransform) -> ObjectMask
    ) -> [ObjectCleanupView] {
        poses.enumerated().map { i, pose in
            ObjectCleanupView(cameraToWorld: pose, intrinsics: .wideColor, mask: mask(i, pose))
        }
    }

    /// The share of the area of `parts` that was kept.
    static func keptShare(_ parts: Set<SyntheticTabletop.Part>, of labels: [SyntheticTabletop.Part], keep: [Bool], mesh: TriangleMesh) -> Float {
        var total: Float = 0, kept: Float = 0
        for t in 0..<mesh.triangleCount where parts.contains(labels[t]) {
            let (a, b, c) = mesh.triangle(t)
            let area = length(cross(b - a, c - a)) / 2
            total += area
            if keep[t] { kept += area }
        }
        return total > 0 ? kept / total : 0
    }

    /// The default scene fused at 1 cm from its 36 LiDAR frames, as the phone would: marching cubes
    /// and the finalize's debris cleanup, not simplified yet.
    static let fused: TriangleMesh = {
        let scene = SyntheticTabletop()
        let volume = TSDFVolume(parameters: FusionParameters(voxelSize: 0.01))
        for pose in poses(scene) {
            volume.integrate(scene.depthFrame(cameraToWorld: pose))
        }
        return QuickLidarReconstruction.geometry(from: volume.field, options: .init(targetTriangles: .max)).mesh
    }()

    static func centres(_ mesh: TriangleMesh) -> [SIMD3<Float>] {
        (0..<mesh.triangleCount).map { t in
            let (a, b, c) = mesh.triangle(t)
            return (a + b + c) / 3
        }
    }

    static let everythingButTheVase: Set<SyntheticTabletop.Part> = [.book, .bottle, .hand, .sheet, .table, .room]

    static func percent(_ value: Float) -> String { String(format: "%.1f %%", value * 100) }

    // MARK: Building blocks

    @Test func masksTurnUprightAndBack() throws {
        // 3 × 2: the labels are their own sensor positions.
        let mask = try #require(ObjectMask(width: 3, height: 2, instances: [1, 2, 3, 4, 5, 6], people: [10, 20, 30, 40, 50, 60]))
        for orientation in KeyframeOrientation.allCases {
            let upright = orientation.toUpright(mask.instances, width: 3, height: 2)
            let size = orientation.uprightSize(width: 3, height: 2)
            let back = ObjectMask(upright: try #require(ObjectMask(width: size.width, height: size.height, instances: upright, people: orientation.toUpright(mask.people!, width: 3, height: 2))), orientation: orientation)
            #expect(back == mask, "\(orientation)")
        }
        // `.right` (portrait): the keyframe's left column is the upright picture's top row, read
        // from the keyframe's bottom up.
        #expect(KeyframeOrientation.right.toUpright(mask.instances, width: 3, height: 2) == [4, 1, 5, 2, 6, 3])
        #expect(KeyframeOrientation.left.toUpright(mask.instances, width: 3, height: 2) == [3, 6, 2, 5, 1, 4])
    }

    @Test func theRasterizerKeepsTheNearestTriangle() throws {
        // Two squares facing the camera, 1 m and 2 m away; the near one covers the left half.
        let mesh = try TriangleMesh(
            positions: [SIMD3(-0.5, -0.5, -1), SIMD3(0, -0.5, -1), SIMD3(0, 0.5, -1), SIMD3(-0.5, 0.5, -1),
                        SIMD3(-1, -1, -2), SIMD3(1, -1, -2), SIMD3(1, 1, -2), SIMD3(-1, 1, -2)],
            indices: [0, 1, 2, 0, 2, 3, 4, 5, 6, 4, 6, 7])
        let camera = CameraIntrinsics(fx: 50, fy: 50, cx: 49.5, cy: 49.5, width: 100, height: 100)
        let raster = MeshRasterizer.render(mesh, cameraToWorld: .identity, intrinsics: camera)
        #expect(raster.depth(at: SIMD2(40, 50)).map { abs($0 - 1) < 1e-4 } == true)
        #expect([0, 1].contains(raster.triangle[50 * 100 + 40]))
        #expect(raster.depth(at: SIMD2(70, 50)).map { abs($0 - 2) < 1e-4 } == true)
        #expect([2, 3].contains(raster.triangle[50 * 100 + 70]))
        #expect(raster.depth(at: SIMD2(0, 0)) == nil || raster.depth(at: SIMD2(0, 0)).map { abs($0 - 2) < 1e-3 } == true)
    }

    @Test func theFocusIsWhereTheKeyframesLook() throws {
        let target = SIMD3<Float>(0.3, 0.9, -0.2)
        let poses = SyntheticTabletop.orbit(around: target, radius: 0.6, heights: [0.1, 0.4], perRing: 8, portrait: true)
        let focus = try #require(ObjectCleanup.focus(of: poses))
        #expect(length(focus - target) < 0.001, "\(focus)")
        // Cameras all looking the same way meet nowhere.
        #expect(ObjectCleanup.focus(of: [RigidTransform.identity, RigidTransform(columns: RigidTransform.identity.columns, translation: SIMD3(1, 0, 0))]) == nil)
    }

    @Test func aModelThatDoesNotFitTheCaptureIsSpotted() {
        // The scan's own model sits on its LiDAR frames; the same model scaled by 5 % (an edit) does not.
        let scene = SyntheticTabletop()
        let views = Self.poses(scene).prefix(8).map { pose in
            ObjectCleanupView(
                cameraToWorld: pose, intrinsics: .wideColor, mask: scene.mask(intrinsics: Self.maskCamera, cameraToWorld: pose),
                depth: scene.depthFrame(cameraToWorld: pose))
        }
        let own = ObjectCleanup.depthAgreement(scene.mesh, views: Array(views))
        let scaled = ObjectCleanup.depthAgreement(scene.mesh.scaled(by: 1.05, about: SIMD3(0, 0, 0)), views: Array(views))
        #expect(own.map { $0 < 0.001 } == true, "\(String(describing: own))")
        #expect(scaled.map { $0 > 0.02 } == true, "\(String(describing: scaled))")
        #expect(ObjectCleanup.depthAgreement(scene.mesh, views: views.map { ObjectCleanupView(cameraToWorld: $0.cameraToWorld, intrinsics: $0.intrinsics, mask: $0.mask) }) == nil)
    }

    @Test func seamCopiesAreOneSurface() throws {
        // Two triangles sharing an edge through copies of its vertices (a UV seam): one piece.
        let mesh = try TriangleMesh(
            positions: [SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 1, 0), SIMD3(1, 0, 0), SIMD3(1, 1, 0), SIMD3(0, 1, 0)],
            indices: [0, 1, 2, 3, 4, 5])
        let geometry = TriangleGeometry(mesh)
        #expect(geometry.components(where: [true, true]).count == 1)
        #expect(Array(geometry.neighbours(of: 0)) == [1])
        #expect(geometry.onBorder == [true, true])
    }

    // MARK: The scene

    @Test func perfectMasksKeepTheVaseOnly() {
        let scene = SyntheticTabletop()
        let poses = Self.poses(scene)
        let views = Self.views(scene, poses: poses) { _, pose in scene.mask(intrinsics: Self.maskCamera, cameraToWorld: pose) }
        let result = ObjectCleanup.clean(scene.mesh, views: views)
        let vase = Self.keptShare([.object], of: scene.parts, keep: result.keep, mesh: scene.mesh)
        let rest = Self.keptShare(Self.everythingButTheVase, of: scene.parts, keep: result.keep, mesh: scene.mesh)
        let book = Self.keptShare([.book], of: scene.parts, keep: result.keep, mesh: scene.mesh)
        print("S-AI-2 perfect masks: vase kept \(Self.percent(vase)), rest kept \(Self.percent(rest)), book kept \(Self.percent(book)); \(result.report)")
        #expect(vase > 0.98)
        #expect(rest < 0.002)
        #expect(book == 0)
        #expect(result.report.viewsUsed == poses.count)
        #expect(result.mesh.triangleCount == result.keep.filter { $0 }.count)
        #expect(result.mesh.uvs != nil && result.mesh.normals != nil)
    }

    @Test func aPhoneHeldUprightGivesTheSameResult() {
        // The same scan with portrait keyframes: masks made upright and turned back.
        let scene = SyntheticTabletop()
        let poses = Self.poses(scene, portrait: true)
        let views = Self.views(scene, poses: poses) { _, pose in
            let orientation = KeyframeOrientation(cameraToWorld: pose) ?? .up
            #expect(orientation == .right)
            let sensor = scene.mask(intrinsics: Self.maskCamera, cameraToWorld: pose)
            let size = orientation.uprightSize(width: sensor.width, height: sensor.height)
            let upright = ObjectMask(
                width: size.width, height: size.height,
                instances: orientation.toUpright(sensor.instances, width: sensor.width, height: sensor.height))!
            return ObjectMask(upright: upright, orientation: orientation)
        }
        let result = ObjectCleanup.clean(scene.mesh, views: views)
        let vase = Self.keptShare([.object], of: scene.parts, keep: result.keep, mesh: scene.mesh)
        let rest = Self.keptShare(Self.everythingButTheVase, of: scene.parts, keep: result.keep, mesh: scene.mesh)
        #expect(vase > 0.98, "\(vase)")
        #expect(rest < 0.002, "\(rest)")
    }

    @Test func maskErrorsOnAFewKeyframesAreOutvoted() {
        // 6 of 36 keyframes are wrong: the cabinet and the book merged into the vase (2), nothing
        // found (2), the mask 12 px off (2).
        let scene = SyntheticTabletop()
        let poses = Self.poses(scene)
        let views = Self.views(scene, poses: poses) { i, pose in
            switch i {
            case 3, 20:
                return scene.mask(intrinsics: Self.maskCamera, cameraToWorld: pose, labels: [.object: 1, .table: 1, .book: 1], people: [])
            case 9, 27:
                return ObjectMask(width: 256, height: 192, instances: [UInt8](repeating: 0, count: 256 * 192))!
            case 14, 33:
                let mask = scene.mask(intrinsics: Self.maskCamera, cameraToWorld: pose)
                var shifted = [UInt8](repeating: 0, count: mask.instances.count)
                for y in 0..<192 {
                    for x in 12..<256 { shifted[y * 256 + x] = mask.instances[y * 256 + x - 12] }
                }
                return ObjectMask(width: 256, height: 192, instances: shifted)!
            default:
                return scene.mask(intrinsics: Self.maskCamera, cameraToWorld: pose)
            }
        }
        let result = ObjectCleanup.clean(scene.mesh, views: views)
        let vase = Self.keptShare([.object], of: scene.parts, keep: result.keep, mesh: scene.mesh)
        let rest = Self.keptShare(Self.everythingButTheVase, of: scene.parts, keep: result.keep, mesh: scene.mesh)
        print("S-AI-2 6/36 wrong masks: vase kept \(Self.percent(vase)), rest kept \(Self.percent(rest)); skipped \(result.report.viewsSkipped)")
        #expect(result.report.viewsSkipped == 2)
        #expect(vase > 0.97)
        #expect(rest < 0.005)
    }

    @Test func aBottleInFrontHidesWhatItCovers() {
        // The bottle stands between some keyframes and the vase: hidden parts get no votes from those
        // keyframes instead of «not the object».
        let scene = SyntheticTabletop(.init(bottle: true))
        let views = Self.views(scene, poses: Self.poses(scene)) { _, pose in scene.mask(intrinsics: Self.maskCamera, cameraToWorld: pose) }
        let result = ObjectCleanup.clean(scene.mesh, views: views)
        let vase = Self.keptShare([.object], of: scene.parts, keep: result.keep, mesh: scene.mesh)
        let bottle = Self.keptShare([.bottle], of: scene.parts, keep: result.keep, mesh: scene.mesh)
        print("S-AI-2 bottle in front: vase kept \(Self.percent(vase)), bottle kept \(Self.percent(bottle))")
        #expect(vase > 0.98)
        #expect(bottle < 0.01)
    }

    @Test func somethingTheMeshDoesNotHaveIsHiddenByTheLidar() throws {
        // A sheet of card passed in front of the vase but is not in the mesh (it moved): the picture
        // shows it, so the vase behind it would vote «not the object»; the LiDAR frame saw it, so
        // those parts do not vote at all.
        let scene = SyntheticTabletop()
        let withSheet = SyntheticTabletop(.init(sheet: true))
        let pose = RigidTransform.lookAt(eye: scene.objectCenter + SIMD3(0, 0.25, 0.55), target: scene.objectCenter)
        let mask = withSheet.mask(intrinsics: Self.maskCamera, cameraToWorld: pose, labels: [.object: 1, .sheet: 2])
        let geometry = TriangleGeometry(scene.mesh)
        let target = ObjectCleanup.Target.automatic(focus: scene.objectCenter + SIMD3(0, 0.1, 0))
        func vaseVotes(_ depth: DepthFrame?) -> (count: Int, object: Float) {
            let view = ObjectCleanupView(cameraToWorld: pose, intrinsics: .wideColor, mask: mask, depth: depth)
            let votes = ObjectCleanup.votes(of: view, mesh: scene.mesh, geometry: geometry, target: target, seed: [], options: .init())
            var count = 0, object: Float = 0
            for (t, value) in zip(votes.triangles, votes.values) where scene.parts[Int(t)] == .object {
                count += 1
                object += value
            }
            return (count, object)
        }
        let without = vaseVotes(nil)
        let with = vaseVotes(withSheet.depthFrame(cameraToWorld: pose))
        print("S-AI-2 occluder not in the mesh: \(without.count) vase triangles vote (\(Int(without.object)) «object») without LiDAR, \(with.count) (\(Int(with.object))) with")
        #expect(Float(with.count) < Float(without.count) * 0.8)
        #expect(with.object > Float(with.count) * 0.95)
        #expect(without.object < Float(without.count) * 0.8)
    }

    @Test func aHandOnTheObjectGoesWithThePersonMask() {
        // Vision gives the hand the vase's instance (they touch); person segmentation marks it.
        let scene = SyntheticTabletop(.init(hand: true))
        let views = Self.views(scene, poses: Self.poses(scene)) { _, pose in scene.mask(intrinsics: Self.maskCamera, cameraToWorld: pose) }
        let result = ObjectCleanup.clean(scene.mesh, views: views)
        let vase = Self.keptShare([.object], of: scene.parts, keep: result.keep, mesh: scene.mesh)
        let hand = Self.keptShare([.hand], of: scene.parts, keep: result.keep, mesh: scene.mesh)
        let keepingPeople = ObjectCleanup.clean(scene.mesh, views: views, options: .init(removePeople: false))
        let handKept = Self.keptShare([.hand], of: scene.parts, keep: keepingPeople.keep, mesh: scene.mesh)
        print("S-AI-2 hand on the vase: vase kept \(Self.percent(vase)), hand kept \(Self.percent(hand)) (\(Self.percent(handKept)) without people)")
        #expect(vase > 0.97)
        #expect(hand < 0.1)
        #expect(handKept > 0.8)
        #expect(result.report.personViews == 0)
    }

    @Test func aPersonAsTheObjectIsKept() {
        // When the target itself is a person (a bust), people are not subtracted.
        let scene = SyntheticTabletop()
        let views = Self.views(scene, poses: Self.poses(scene)) { _, pose in
            scene.mask(intrinsics: Self.maskCamera, cameraToWorld: pose, labels: [.object: 1, .book: 2], people: [.object])
        }
        let result = ObjectCleanup.clean(scene.mesh, views: views)
        #expect(Self.keptShare([.object], of: scene.parts, keep: result.keep, mesh: scene.mesh) > 0.98)
        #expect(result.report.personViews == result.report.viewsUsed)
    }

    @Test func theTableAroundTheFootGoesWithTheSupportPlane() {
        // The masks spill 4 px onto the cabinet around the vase (soft edges, the contact shadow):
        // on the fused scan, where the vase's foot runs into the table, a ring of table survives the
        // votes; the support plane takes it.
        let scene = SyntheticTabletop()
        let mesh = Self.fused.cropped(to: BoundingBox(min: SIMD3(-0.6, 0.5, -0.45), max: SIMD3(0.6, 1.2, 0.45)))
        let truth = scene.nearestParts(to: Self.centres(mesh))
        let views = Self.views(scene, poses: Self.poses(scene)) { _, pose in
            let raster = MeshRasterizer.render(scene.mesh, cameraToWorld: pose, intrinsics: Self.maskCamera)
            let object = scene.mask(intrinsics: Self.maskCamera, cameraToWorld: pose)
            var grown = object.instances
            for y in 0..<192 {
                for x in 0..<256 where object.instances[y * 256 + x] == 0 {
                    let t = raster.triangle[y * 256 + x]
                    guard t >= 0, scene.parts[Int(t)] == .table else { continue }
                    search: for dy in -4...4 {
                        for dx in -4...4 where object.label(at: SIMD2(x + dx, y + dy)) == 1 {
                            grown[y * 256 + x] = 1
                            break search
                        }
                    }
                }
            }
            return ObjectMask(width: 256, height: 192, instances: grown)!
        }
        let table = SyntheticTabletop.Part.table
        let plain = ObjectCleanup.clean(mesh, views: views, options: .init(removeSupportPlane: false))
        let result = ObjectCleanup.clean(mesh, views: views)
        let ringBefore = Self.keptShare([table], of: truth, keep: plain.keep, mesh: mesh)
        let ringAfter = Self.keptShare([table], of: truth, keep: result.keep, mesh: mesh)
        let vaseBefore = Self.keptShare([.object], of: truth, keep: plain.keep, mesh: mesh)
        let vase = Self.keptShare([.object], of: truth, keep: result.keep, mesh: mesh)
        print("S-AI-2 spilled masks (fused, \(mesh.triangleCount) triangles): table kept \(Self.percent(ringBefore)) → \(Self.percent(ringAfter)) with the support plane at \(result.report.supportHeight ?? .nan) (\(result.report.supportRemoved) triangles), vase \(Self.percent(vaseBefore)) → \(Self.percent(vase))")
        #expect(ringBefore > ringAfter * 4)
        #expect(ringAfter < 0.002)
        #expect(vase > 0.95)
        #expect(result.report.supportHeight.map { abs($0 - scene.tableHeight) < 0.004 } == true)
    }

    @Test func aTapChoosesTheBook() {
        let scene = SyntheticTabletop()
        let views = Self.views(scene, poses: Self.poses(scene)) { _, pose in scene.mask(intrinsics: Self.maskCamera, cameraToWorld: pose) }
        let tap = SIMD3<Float>(0.25, scene.tableHeight + 0.035, 0.06)
        let result = ObjectCleanup.clean(scene.mesh, views: views, target: .point(tap))
        let book = Self.keptShare([.book], of: scene.parts, keep: result.keep, mesh: scene.mesh)
        let vase = Self.keptShare([.object], of: scene.parts, keep: result.keep, mesh: scene.mesh)
        print("S-AI-2 tap on the book: book kept \(Self.percent(book)), vase kept \(Self.percent(vase))")
        #expect(book > 0.9)
        #expect(vase < 0.002)
    }

    @Test func aFusedScanKeepsTheVase() throws {
        // End to end as on the phone: LiDAR depth fused at 1 cm, the finalize's cleanup and
        // simplification, then the cleanup with perfect masks; ground truth from the nearest scene part.
        let scene = SyntheticTabletop()
        let poses = Self.poses(scene)
        let fused = MeshCleanup.withVertexNormals(
            MeshSimplifier.simplify(Self.fused, targetTriangles: 60_000, options: .init(lockBorder: false)).mesh)
        let truth = scene.nearestParts(to: Self.centres(fused))
        let views = Self.views(scene, poses: poses) { _, pose in scene.mask(intrinsics: Self.maskCamera, cameraToWorld: pose) }
        let result = ObjectCleanup.clean(fused, views: views)
        let vase = Self.keptShare([.object], of: truth, keep: result.keep, mesh: fused)
        let rest = Self.keptShare(Self.everythingButTheVase, of: truth, keep: result.keep, mesh: fused)
        print("S-AI-2 fused scan (\(Self.fused.triangleCount) → \(fused.triangleCount) triangles): vase kept \(Self.percent(vase)), rest kept \(Self.percent(rest)); \(result.report)")
        #expect(vase > 0.95)
        #expect(rest < 0.01)
        let bounds = try #require(result.mesh.bounds)
        // The vase is 144 mm wide and 246 mm tall.
        #expect(abs(bounds.size.y - 0.246) < 0.02 && bounds.size.x < 0.17, "\(bounds.size)")
    }
}
