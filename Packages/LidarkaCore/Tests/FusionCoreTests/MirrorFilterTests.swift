import Foundation
import MeshCore
import Testing
@testable import FusionCore

/// Rooms with a mirror (LiDAR sees the room again behind it) and with a doorway (a real room behind
/// the wall): the filter removes the first and leaves the second.
@Suite("Mirror filter: reflections behind walls", .tags(.heavy), .heavyRuns)
struct MirrorFilterTests {
    static let voxel: Float = 0.02
    static let thickness: Float = 0.1

    /// A room's floor, ceiling and walls as slabs around the free space `inner`; `door` cuts an
    /// opening (z from…to, up to a height) into the wall at +x.
    static func room(_ inner: (min: SIMD3<Float>, max: SIMD3<Float>), door: (z: ClosedRange<Float>, height: Float)? = nil) -> [SyntheticScene.Shape] {
        let (lo, hi) = inner
        let t = thickness
        var slabs: [SyntheticScene.Shape] = [
            .box(min: SIMD3(lo.x - t, lo.y - t, lo.z - t), max: SIMD3(hi.x + t, lo.y, hi.z + t)),  // floor
            .box(min: SIMD3(lo.x - t, hi.y, lo.z - t), max: SIMD3(hi.x + t, hi.y + t, hi.z + t)),  // ceiling
            .box(min: SIMD3(lo.x - t, lo.y, lo.z - t), max: SIMD3(lo.x, hi.y, hi.z + t)),  // −x
            .box(min: SIMD3(lo.x, lo.y, lo.z - t), max: SIMD3(hi.x, hi.y, lo.z)),  // −z
            .box(min: SIMD3(lo.x, lo.y, hi.z), max: SIMD3(hi.x, hi.y, hi.z + t)),  // +z
        ]
        if let door {
            slabs += [
                .box(min: SIMD3(hi.x, lo.y, lo.z - t), max: SIMD3(hi.x + t, hi.y, door.z.lowerBound)),
                .box(min: SIMD3(hi.x, lo.y, door.z.upperBound), max: SIMD3(hi.x + t, hi.y, hi.z + t)),
                .box(min: SIMD3(hi.x, lo.y + door.height, door.z.lowerBound), max: SIMD3(hi.x + t, hi.y, door.z.upperBound)),
            ]
        } else {
            slabs.append(.box(min: SIMD3(hi.x, lo.y, lo.z - t), max: SIMD3(hi.x + t, hi.y, hi.z + t)))  // +x
        }
        return slabs
    }

    /// The room every scene starts from: 2.9 × 2.4 × 2.4 m with a cabinet, a table, a wardrobe and
    /// a ball, none of it symmetric about the walls.
    static let roomA = (min: SIMD3<Float>(-1.4, 0, -1.1), max: SIMD3<Float>(1.5, 2.4, 1.3))
    static let furniture: [SyntheticScene.Shape] = [
        .box(min: SIMD3(-1.4, 0, -0.6), max: SIMD3(-0.95, 0.9, 0.25)),  // cabinet on the −x wall
        .box(min: SIMD3(0.1, 0, 0.55), max: SIMD3(0.75, 0.75, 1.1)),  // table
        .box(min: SIMD3(0.75, 0, 0.75), max: SIMD3(1.35, 1.6, 1.3)),  // wardrobe in the +x+z corner
        .sphere(center: SIMD3(-0.35, 1.1, -0.55), radius: 0.22),
    ]
    static let wallMirror = SyntheticScene.Mirror(center: SIMD3(1.495, 1.35, -0.1), normal: SIMD3(-1, 0, 0), width: 1.1, height: 0.9)

    /// A person turning on the spot in the middle of the room, at three tilts; `skipping` leaves
    /// out the yaws (degrees, 0 = looking along +x, −90 along −z) within 50° of it.
    static func roomScan(skipping skipped: Float? = nil) -> [RigidTransform] {
        var poses: [RigidTransform] = []
        for (ring, pitch) in [Float(-30), 0, 25].enumerated() {
            for step in 0..<15 {
                let yaw = Float(step) * 24 + Float(ring) * 8
                if let skipped, abs(remainder(yaw - skipped, 360)) < 50 { continue }
                let eye = SIMD3<Float>(0.05 + 0.25 * cos(Float(step)), 1.45, 0.1 + 0.25 * sin(Float(step)))
                let direction = SIMD3(cos(yaw * .pi / 180) * cos(pitch * .pi / 180), sin(pitch * .pi / 180), sin(yaw * .pi / 180) * cos(pitch * .pi / 180))
                poses.append(.lookAt(eye: eye, target: eye + direction))
            }
        }
        return poses
    }

    struct Scan: Sendable {
        var scene: SyntheticScene
        var poses: [RigidTransform]
        var volume: TSDFVolume
        /// Marching cubes, cleaned: what the filter gets in the finalize.
        var mesh: TriangleMesh
    }

    static func scan(_ scene: SyntheticScene, poses: [RigidTransform]) -> Scan {
        let volume = TSDFVolume(parameters: FusionParameters(voxelSize: voxel))
        for (i, pose) in poses.enumerated() {
            volume.integrate(scene.depthFrame(intrinsics: .lidarDepth, cameraToWorld: pose, timestamp: Double(i) / 10))
        }
        let mesh = MeshCleanup.clean(MarchingCubes.extract(volume.field)).mesh
        return Scan(scene: scene, poses: poses, volume: volume, mesh: mesh)
    }

    // The scans, fused once and shared by the tests.

    /// (a) Room A with a mirror on its +x wall, scanned all round.
    static let mirrorRoom = scan(SyntheticScene(room(roomA) + furniture, mirrors: [wallMirror]), poses: roomScan())

    /// (b) A doorway in room A's +x wall into room B: shallower than A, shifted, its own furniture.
    static let doorway: Scan = {
        let roomB = (min: SIMD3<Float>(1.6, 0, -0.7), max: SIMD3<Float>(3.4, 2.4, 1.9))
        var shapes = room(roomA, door: (z: -0.25...0.65, height: 2.05)) + furniture
        shapes += room(roomB).filter { shape in
            // Room B's −x wall is room A's +x wall.
            if case .box(let lower, let upper) = shape { return !(upper.x <= 1.6 && lower.x >= 1.5 - 1e-3) }
            return true
        }
        shapes += [.box(min: SIMD3(2.9, 0, 0.9), max: SIMD3(3.4, 1.2, 1.6)), .sphere(center: SIMD3(2.5, 0.9, 0.2), radius: 0.25)]
        return scan(SyntheticScene(shapes), poses: roomScan())
    }()

    /// (c) A wide mirror on the −z wall. The room scan never faces it; then a few looks from the −x
    /// side, 40–50° off its normal, with its far end out of the frame. Seen this way it shows mostly
    /// the +x wall, square to it (no evidence), and a bookcase facing it.
    static let angledMirror = SyntheticScene.Mirror(center: SIMD3(-0.1, 1.3, -1.095), normal: SIMD3(0, 0, 1), width: 1.6, height: 1.1)
    static let angled: Scan = {
        let bookcase = SyntheticScene.Shape.box(min: SIMD3(0.6, 0, 0.2), max: SIMD3(1.4, 2.0, 0.5))
        var poses = roomScan(skipping: -90)
        for i in 0..<6 {
            let eye = SIMD3<Float>(-1.0 + 0.1 * Float(i), 1.5 + 0.04 * Float(i % 2), 0.15 - 0.05 * Float(i))
            poses.append(.lookAt(eye: eye, target: SIMD3(0.2 + 0.12 * Float(i), 1.2, -1.1)))
        }
        return scan(SyntheticScene(room(roomA) + furniture + [bookcase], mirrors: [angledMirror]), poses: poses)
    }()

    /// Area of the triangles whose centroid passes `where`.
    static func area(_ mesh: TriangleMesh, where test: (SIMD3<Float>) -> Bool) -> Float {
        var total: Float = 0
        for t in 0..<mesh.triangleCount {
            let (a, b, c) = mesh.triangle(t)
            if test((a + b + c) / 3) { total += length(cross(b - a, c - a)) / 2 }
        }
        return total
    }

    /// Area on room A's real surfaces (within two voxels of them, inside the room).
    static func realArea(_ mesh: TriangleMesh, _ scene: SyntheticScene) -> Float {
        let lower = roomA.min - 2 * voxel, upper = roomA.max + 2 * voxel
        return area(mesh) { all($0 .>= lower) && all($0 .<= upper) && abs(scene.signedDistance($0)) <= 2 * voxel }
    }

    static func behindWallMirror(_ p: SIMD3<Float>) -> Bool { p.x > 1.5 + thickness }

    // MARK: - The three scenes

    @Test(.timeLimit(.minutes(2)))
    func aWallMirrorsRoomIsRemovedAndTheRealRoomStays() throws {
        let scan = Self.mirrorRoom
        // The reflected room is there: surface far behind the mirror's wall, where nothing is.
        let phantom = Self.area(scan.mesh, where: Self.behindWallMirror)
        #expect(phantom > 5, "\(phantom) m² behind the mirror")

        let (filtered, report) = MirrorFilter.filter(scan.mesh, cameras: scan.poses, voxelSize: Self.voxel)
        let mirror = try #require(report.mirrors.first)
        #expect(report.mirrors.count == 1)
        // Found on the right wall, its plane where the glass is.
        #expect(dot(mirror.normal, SIMD3(-1, 0, 0)) > 0.99, "\(mirror.normal)")
        let glass = dot(mirror.mirrorNormal, Self.wallMirror.center) - mirror.mirrorOffset
        #expect(abs(glass) < Self.voxel / 2, "the glass is \(glass) m off the plane found")
        #expect(mirror.matchedArea > 0.8 * mirror.evidenceArea, "\(mirror.matchedArea) of \(mirror.evidenceArea)")

        let left = Self.area(filtered, where: Self.behindWallMirror)
        #expect(left < 0.01, "\(left) m² still behind the mirror")
        // Every real surface stays.
        let real = Self.realArea(scan.mesh, scan.scene), kept = Self.realArea(filtered, scan.scene)
        #expect(kept > 0.995 * real, "\(kept) of \(real) m² of real surface")
        #expect(report.removedTriangles == scan.mesh.triangleCount - filtered.triangleCount)
        #expect(mirror.removedTriangles == report.removedTriangles && mirror.removedArea > phantom * 0.95)
    }

    @Test(.timeLimit(.minutes(2)))
    func aDoorwayIntoAnotherRoomIsLeftAlone() {
        let scan = Self.doorway
        let beyond = Self.area(scan.mesh) { $0.x > 1.6 + Self.voxel }
        #expect(beyond > 3, "\(beyond) m² of room B seen through the door")

        let (filtered, report) = MirrorFilter.filter(scan.mesh, cameras: scan.poses, voxelSize: Self.voxel)
        #expect(report.mirrors.isEmpty, "\(report.mirrors)")
        #expect(report.removedTriangles == 0)
        #expect(filtered == scan.mesh)
        // The doorway's wall was checked: room B does not look like room A reflected.
        let doorWall = report.walls.first { dot($0.normal, SIMD3(-1, 0, 0)) > 0.99 && abs($0.wallOffset + 1.5) < Self.voxel }
        #expect(doorWall != nil, "\(report.walls)")
        if let doorWall {
            #expect(doorWall.evidenceArea > 1)
            #expect(doorWall.matchedArea < 0.2 * doorWall.evidenceArea, "\(doorWall.matchedArea) of \(doorWall.evidenceArea)")
        }
    }

    @Test(.timeLimit(.minutes(2)))
    func aMirrorSeenAtAnAngleAndInPartIsRemoved() throws {
        let scan = Self.angled
        let behind: (SIMD3<Float>) -> Bool = { $0.z < -1.1 - Self.thickness }
        let phantom = Self.area(scan.mesh, where: behind)
        #expect(phantom > 1, "\(phantom) m² behind the mirror")

        let (filtered, report) = MirrorFilter.filter(scan.mesh, cameras: scan.poses, voxelSize: Self.voxel)
        let found = try #require(report.mirrors.first)
        #expect(dot(found.normal, SIMD3(0, 0, 1)) > 0.99)
        let glass = dot(found.mirrorNormal, Self.angledMirror.center) - found.mirrorOffset
        #expect(abs(glass) < Self.voxel, "the glass is \(glass) m off the plane found")
        let left = Self.area(filtered, where: behind)
        #expect(left < 0.05 * phantom, "\(left) of \(phantom) m² still behind the mirror")
        let real = Self.realArea(scan.mesh, scan.scene), kept = Self.realArea(filtered, scan.scene)
        #expect(kept > 0.995 * real, "\(kept) of \(real) m² of real surface")
    }

    // MARK: - Rules

    @Test(.timeLimit(.minutes(2)))
    func aVisitedRoomBehindTheWallIsReal() throws {
        // The mirror's room again, but the camera also stood behind the mirror's wall (as if it had
        // walked into a room there): what lies there may be real, so the wall is not checked.
        let scan = Self.mirrorRoom
        let visitor = (0..<10).map { i -> RigidTransform in
            let eye = SIMD3<Float>(1.9 + 0.05 * Float(i), 1.2, -0.2)
            return .lookAt(eye: eye, target: eye + SIMD3(1, 0, 0.3 * Float(i % 3)))
        }
        let (filtered, report) = MirrorFilter.filter(scan.mesh, cameras: scan.poses + visitor, voxelSize: Self.voxel)
        #expect(report.mirrors.isEmpty)
        #expect(filtered == scan.mesh)
        let wall = try #require(report.walls.first { dot($0.normal, SIMD3(-1, 0, 0)) > 0.99 && abs($0.wallOffset + 1.5) < Self.voxel })
        #expect(wall.visited)
        // Beside the wall's extent, the camera behind its plane changes nothing.
        let elsewhere = visitor.map { RigidTransform(columns: $0.columns, translation: $0.translation + SIMD3(0, 0, -3.3)) }
        let (_, apart) = MirrorFilter.filter(scan.mesh, cameras: scan.poses + elsewhere, voxelSize: Self.voxel)
        #expect(apart.mirrors.count == 1)
    }

    @Test(.timeLimit(.minutes(2)))
    func withoutCamerasOrPolicyNothingIsRemoved() throws {
        let scan = Self.mirrorRoom
        let (filtered, report) = MirrorFilter.filter(scan.mesh, cameras: [], voxelSize: Self.voxel)
        #expect(filtered == scan.mesh)
        #expect(report.walls.isEmpty && report.wallsChecked == 0)
        // The finalize's geometry: without cameras, or with the filter off, the reflection stays.
        var options = QuickLidarReconstruction.GeometryOptions(targetTriangles: 1_000_000)
        let noCameras = QuickLidarReconstruction.geometry(from: scan.volume.field, options: options)
        #expect(noCameras.report.mirrors.mirrors.isEmpty)
        #expect(Self.area(noCameras.mesh, where: Self.behindWallMirror) > 5)
        options.mirrors = nil
        let off = QuickLidarReconstruction.geometry(from: scan.volume.field, options: options, cameras: scan.poses)
        #expect(off.report.mirrors == MirrorFilter.Report())
        #expect(off.report.mirrorSeconds == 0)
    }

    @Test(.timeLimit(.minutes(2)))
    func theFinalGeometryHasNoReflection() throws {
        // The finalize's own path: extraction, cleanup, the filter, simplification to the budget.
        let scan = Self.mirrorRoom
        let target = QuickLidarPolicy.targetTriangles(.normal)
        let (mesh, report) = QuickLidarReconstruction.geometry(from: scan.volume.field, options: .for(.normal), cameras: scan.poses)
        #expect(report.mirrors.mirrors.count == 1)
        #expect(report.mirrors.removedTriangles > 10_000)
        #expect(report.mirrorSeconds > 0)
        #expect(report.finalTriangles <= target + target / 20)
        #expect(Self.area(mesh, where: Self.behindWallMirror) < 0.01)
        let bounds = try #require(mesh.bounds)
        #expect(bounds.max.x < 1.5 + 2 * Self.voxel, "\(bounds)")
        #expect(mesh.normals != nil)
    }

    @Test(.timeLimit(.minutes(2)))
    func theReprocessFindsTheMirrorInRawData() throws {
        // A recorded capture (coarse and short to stay quick) replayed as «Обробити знову» does:
        // the camera positions come from frames.jsonl.
        let directory = try temporaryCaptureDirectory()
        defer { try? FileManager.default.removeItem(at: directory.deletingLastPathComponent()) }
        let info = LidarSessionInfo(depthWidth: 256, depthHeight: 192, imageWidth: 1920, imageHeight: 1440, voxelSize: 0.03, detail: .normal)
        let writer = try LidarCaptureWriter(captureDirectory: directory, info: info)
        let poses = Self.roomScan().enumerated().filter { $0.offset % 2 == 0 }.map(\.element)
        for (i, pose) in poses.enumerated() {
            try writer.append(Self.mirrorRoom.scene.depthFrame(intrinsics: .lidarDepth, cameraToWorld: pose, timestamp: Double(i) / 10), colorIntrinsics: .wideColor)
        }
        writer.close()

        let result = try QuickLidarReplayReport.run(capture: directory)
        #expect(result.cameras.count == poses.count)
        #expect(result.geometry.mirrors.mirrors.count == 1)
        #expect(try #require(result.final.bounds).max.x < 1.5 + 0.06)
        let kept = try QuickLidarReplayReport.run(capture: directory, mirrors: nil)
        #expect(kept.geometry.mirrors.mirrors.isEmpty)
        #expect(try #require(kept.final.bounds).max.x > 2.5)
    }

    // MARK: - Pieces

    @Test func theSceneTracesMirrorsLikeLiDAR() throws {
        // Straight at the mirror from 1 m: the far wall 2.9 m behind the camera, 1 + 1 + 2.9 away.
        let scene = SyntheticScene(Self.room(Self.roomA), mirrors: [Self.wallMirror])
        let eye = SIMD3<Float>(0.5, 1.35, -0.1)
        let hit = try #require(scene.trace(origin: eye, direction: SIMD3(1, 0, 0)))
        #expect(abs(hit.length - (0.995 + 2.895)) < 1e-3, "\(hit.length)")
        #expect(abs(hit.point.x + 1.4) < 1e-3)
        // Depth is that path along the view direction.
        let frame = scene.depthFrame(intrinsics: .lidarDepth, cameraToWorld: .lookAt(eye: eye, target: eye + SIMD3(1, 0, 0)))
        #expect(abs(frame.depth[96 * 256 + 128] - hit.length) < 0.01)
        // Beside the mirror the wall is a plain wall.
        #expect(abs((scene.hit(origin: SIMD3(0.5, 0.3, -0.1), direction: SIMD3(1, 0, 0)) ?? 0) - 1) < 1e-3)
        // From behind, a mirror is nothing.
        #expect(SyntheticScene.Mirror(center: .zero, normal: SIMD3(0, 0, 1), width: 1, height: 1).hit(origin: SIMD3(0, 0, -1), direction: SIMD3(0, 0, 1)) == nil)
    }

    @Test(.timeLimit(.minutes(2)))
    func wallsAreTheLargeFlatSurfaces() {
        let scan = Self.scan(SyntheticScene(Self.room(Self.roomA)), poses: Self.roomScan().enumerated().filter { $0.offset % 2 == 0 }.map(\.element))
        let walls = WallFinder.walls(Faces(scan.mesh), voxelSize: Self.voxel, policy: MirrorPolicy())
        // Floor, ceiling and four walls, each facing into the room, at their places.
        #expect(walls.count == 6, "\(walls.map(\.normal))")
        let expected: [(SIMD3<Float>, Float)] = [
            (SIMD3(0, 1, 0), 0), (SIMD3(0, -1, 0), -2.4), (SIMD3(1, 0, 0), -1.4), (SIMD3(-1, 0, 0), -1.5),
            (SIMD3(0, 0, 1), -1.1), (SIMD3(0, 0, -1), -1.3),
        ]
        for (normal, offset) in expected {
            let wall = walls.first { dot($0.normal, normal) > 0.995 }
            #expect(wall != nil, "no wall facing \(normal)")
            if let wall { #expect(abs(wall.offset - offset) < Self.voxel, "\(normal): \(wall.offset)") }
        }
    }

    @Test func thePolicyScalesWithTheVoxel() {
        let policy = MirrorPolicy()
        #expect(policy.matchTolerance(voxelSize: 0.01) == policy.minMatchTolerance)
        #expect(abs(policy.matchTolerance(voxelSize: 0.03) - 0.09) < 1e-6)
        #expect(QuickLidarPolicy.mirrors == policy)
        #expect(QuickLidarReconstruction.GeometryOptions().mirrors == QuickLidarPolicy.mirrors)
    }
}
