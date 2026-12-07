import Foundation
import MeshCore
import Testing
@testable import FusionCore

/// Spike S-AI-3 «AI-обробка» for rooms on synthetic scenes: a room scanned like a phone would (wavy
/// LiDAR walls, a person, debris, three holes, a window and a doorway), its ARKit mesh as it would be,
/// the person's perfect masks; what went, how flat the structure got, which holes were filled.
@Suite("Space cleanup: labels, planes, people, holes, floaters", .tags(.heavy), .heavyRuns)
struct SpaceCleanupTests {
    /// The person masks' grid.
    static let maskCamera = CameraIntrinsics.wideColor.scaled(toWidth: 160, height: 120)

    static let room = SyntheticRoom()
    /// 48 keyframes on three rings in the middle of the room.
    static let poses = SyntheticRoom.walk(count: 16)
    /// Fused at 2 cm, simplified to 40 000 triangles, six pieces of debris added.
    static let scan = room.scan(poses: poses, voxelSize: 0.02, triangles: 40_000)
    static let sceneMesh = room.classifiedMesh()

    static func views(_ scan: SyntheticRoom.Scan, masks: Bool = true, extra: (Int, inout [UInt8], MeshRaster) -> Void = { _, _, _ in }) -> [ObjectCleanupView] {
        scan.poses.enumerated().map { index, pose in
            var mask: ObjectMask
            if masks {
                mask = room.personMask(intrinsics: maskCamera, cameraToWorld: pose, person: scan.personPresent[index])
                var people = mask.people!
                extra(index, &people, MeshRasterizer.render(room.mesh, cameraToWorld: pose, intrinsics: maskCamera))
                mask = ObjectMask(width: mask.width, height: mask.height, instances: mask.instances, people: people)!
            } else {
                mask = ObjectMask(width: maskCamera.width, height: maskCamera.height, instances: [UInt8](repeating: 0, count: maskCamera.width * maskCamera.height))!
            }
            return ObjectCleanupView(cameraToWorld: pose, intrinsics: .wideColor, mask: mask, depth: scan.depth[index])
        }
    }

    static let cleaned = SpaceCleanup.clean(scan.mesh, views: views(scan), sceneMesh: sceneMesh)
    static let truth = SpaceCleanupTruth.measure(room: room, scan: scan, result: cleaned)

    static func percent(_ value: Float) -> String { String(format: "%.1f %%", value * 100) }

    static func show(_ title: String, _ result: SpaceCleanup.Result, _ truth: SpaceCleanupTruth) {
        print("S-AI-3 \(title):\n  " + (result.report.summaryLines + truth.lines.map { "truth: " + $0 }).joined(separator: "\n  "))
    }

    /// What every good run of the room must do.
    static func expectAClean(_ result: SpaceCleanup.Result, _ truth: SpaceCleanupTruth, person: Float = 0.95) {
        #expect(result.report.outcome == .cleaned)
        #expect(truth.removedShare([.person]) >= person)
        #expect(truth.removedShare([.floater]) >= 0.95)
        #expect(truth.removedShare(SpaceCleanupTruth.furniture) <= 0.005)
        #expect(truth.removedShare(SpaceCleanupTruth.structure) <= 0.005)
        // Flatter: the waves are 9 mm, the fused walls' RMS about 5 mm.
        #expect(truth.rmsBefore > 0.004)
        #expect(truth.rmsAfter <= 0.4 * truth.rmsBefore)
        #expect(truth.fillRMS <= 0.004)
        // The three holes filled; the window (0.9 m²) and the doorway (on several planes) left open.
        #expect(truth.holesFilled == [true, true, true])
        #expect(!truth.windowFilled)
        #expect(!truth.doorwayFilled)
        // Relief kept: the skirting board 15 mm proud, the frame 25 mm.
        #expect(truth.skirtingAfter >= 0.012)
        #expect(truth.frameAfter >= 0.02)
    }

    // MARK: The whole room

    @Test func cleansTheRoomWithARKitLabels() {
        let result = Self.cleaned, truth = Self.truth
        Self.show("room, ARKit labels, perfect person masks", result, truth)
        #expect(result.report.labelSource == .arkit)
        #expect((result.report.labels?.coverage ?? 0) >= 0.95)
        let kinds = result.report.planes.map(\.kind)
        #expect(kinds.filter { $0 == .floor }.count == 1)
        #expect(kinds.filter { $0 == .ceiling }.count == 1)
        #expect(kinds.filter { $0 == .wall }.count == 4)
        Self.expectAClean(result, truth)
        // The original stays: the result is a new mesh.
        #expect(result.keep.count == Self.scan.mesh.triangleCount)
        #expect(result.mesh.triangleCount == result.report.keptTriangles + result.report.addedTriangles)
    }

    @Test func fallsBackToGeometryWithoutLabels() {
        let result = SpaceCleanup.clean(Self.scan.mesh, views: Self.views(Self.scan), sceneMesh: nil)
        let truth = SpaceCleanupTruth.measure(room: Self.room, scan: Self.scan, result: result)
        Self.show("room, no labels (geometry only)", result, truth)
        #expect(result.report.labelSource == .none)
        #expect(result.report.labels == nil)
        #expect(result.labels.isEmpty)
        let kinds = result.report.planes.map(\.kind)
        #expect(kinds.filter { $0 == .floor }.count == 1)
        #expect(kinds.filter { $0 == .ceiling }.count == 1)
        // The room's four and the corridor's back wall; not the sofa's back (40 cm tall).
        #expect(kinds.filter { $0 == .wall }.count == 5)
        #expect(!result.report.planes.contains { $0.kind == .wall && abs($0.offset + 1.3) < 0.05 })
        Self.expectAClean(result, truth)
    }

    @Test func labelsReachTheFusedMesh() {
        let (labels, report) = SceneLabelTransfer.transfer(Self.scan.mesh, from: Self.sceneMesh)
        let centres = (0..<Self.scan.floaterStart).map { t -> SIMD3<Float> in
            let (a, b, c) = Self.scan.mesh.triangle(t)
            return (a + b + c) / 3
        }
        let parts = Self.room.nearestParts(to: centres)
        var total: Float = 0, right: Float = 0, structure: Float = 0, structureRight: Float = 0
        for t in 0..<Self.scan.floaterStart where parts[t] != .person {
            let (a, b, c) = Self.scan.mesh.triangle(t)
            let area = length(cross(b - a, c - a)) / 2
            let correct = labels[t] == parts[t].surfaceClass
            total += area
            if correct { right += area }
            if parts[t].isStructure {
                structure += area
                if correct { structureRight += area }
            }
        }
        print("S-AI-3 labels: \(Self.percent(right / total)) of the area right, structure \(Self.percent(structureRight / structure)); matched \(report.matched), smoothed \(report.smoothed), filled \(report.filled), unlabelled \(report.unlabelled) of \(report.triangles)")
        #expect(right / total >= 0.9)
        #expect(structureRight / structure >= 0.97)
        #expect(report.coverage >= 0.95)
    }

    // MARK: People and moving clutter

    @Test func removesAPersonWhoWalkedAway() {
        // The person stands there for the first ring only: their ghost in the fusion is seen through.
        let scan = Self.room.scan(poses: Self.poses, voxelSize: 0.02, triangles: 40_000) { $0 < 16 }
        let empty = Self.room.classifiedMesh(person: false)
        let lidarOnly = SpaceCleanup.clean(scan.mesh, views: Self.views(scan, masks: false), sceneMesh: empty)
        let lidarTruth = SpaceCleanupTruth.measure(room: Self.room, scan: scan, result: lidarOnly)
        let withMasks = SpaceCleanup.clean(scan.mesh, views: Self.views(scan), sceneMesh: empty)
        let masksTruth = SpaceCleanupTruth.measure(room: Self.room, scan: scan, result: withMasks)
        Self.show("the person walked away, LiDAR only", lidarOnly, lidarTruth)
        Self.show("the person walked away, with the masks", withMasks, masksTruth)
        #expect(lidarOnly.report.transientTriangles > 0)
        #expect(lidarTruth.removedShare([.person]) >= 0.3)
        #expect(lidarTruth.removedShare(SpaceCleanupTruth.furniture) <= 0.005)
        #expect(lidarTruth.removedShare(SpaceCleanupTruth.structure) <= 0.005)
        Self.expectAClean(withMasks, masksTruth, person: 0.9)
    }

    @Test func aFewFalsePersonMasksDoNotTakeFurniture() {
        // Every fifth keyframe calls the sofa and the table a person.
        let views = Self.views(Self.scan) { index, people, raster in
            guard index % 5 == 0 else { return }
            for (pixel, triangle) in raster.triangle.enumerated() where triangle >= 0 {
                if [.sofa, .table].contains(Self.room.parts[Int(triangle)]) { people[pixel] = 255 }
            }
        }
        for labelled in [true, false] {
            let result = SpaceCleanup.clean(Self.scan.mesh, views: views, sceneMesh: labelled ? Self.sceneMesh : nil)
            let truth = SpaceCleanupTruth.measure(room: Self.room, scan: Self.scan, result: result)
            print("S-AI-3 false person masks on the sofa and the table in every fifth keyframe, \(labelled ? "ARKit labels" : "no labels"): sofa −\(Self.percent(truth.removedShare([.sofa]))), table −\(Self.percent(truth.removedShare([.table]))), person −\(Self.percent(truth.removedShare([.person]))); small spots kept: \(result.report.personSpeckleTriangles) triangles")
            // ARKit's table and seat ask for 80 % of the votes. Without labels only the small spots
            // stay: a mask wrong the same way in a fifth of the keyframes costs the table's edges and
            // what is unseen behind them (a known limit, docs/spikes/s-ai-3-space-cleanup.md).
            #expect(truth.removedShare([.sofa, .table]) <= (labelled ? 0.005 : 0.15))
            #expect(truth.removedShare([.person]) >= 0.95)
        }
    }

    @Test func aStillPersonNeedsThePersonMasks() {
        // Without Vision a person who stood still the whole scan is just more geometry.
        let result = SpaceCleanup.clean(Self.scan.mesh, views: Self.views(Self.scan, masks: false), sceneMesh: Self.sceneMesh)
        let truth = SpaceCleanupTruth.measure(room: Self.room, scan: Self.scan, result: result)
        print("S-AI-3 a still person without masks: person −\(Self.percent(truth.removedShare([.person]))), debris −\(Self.percent(truth.removedShare([.floater])))")
        #expect(result.report.viewsWithPeopleChannel == 0)
        #expect(truth.removedShare([.person]) <= 0.1)
        #expect(truth.removedShare([.floater]) >= 0.95)
    }

    // MARK: Building blocks on a small room

    /// A 3 × 2.5 m room, 2.4 m high, of 5 cm cells, its walls waving by `waves` (not at the edges), a
    /// 30 cm hole in the floor, a 5 cm box in the air; every triangle with its own vertices and UVs (a
    /// textured mesh's seams everywhere).
    static func boxRoom(waves: Float = 0.006) -> (mesh: TriangleMesh, holeCentre: SIMD3<Float>) {
        let size = SIMD3<Float>(3, 2.4, 2.5), cell: Float = 0.05
        let lo = -size / 2 * SIMD3(1, 0, 1), hi = lo + size
        var b = RoomBuilder()
        b.box(min: lo, max: hi, cell: cell, part: .wall)
        // Inward: the builder's box faces out.
        var positions = b.positions
        let hole = SIMD3<Float>(0.6, 0, 0.3)
        for (i, p) in positions.enumerated() {
            let edge = min(p.x - lo.x, hi.x - p.x, p.y - lo.y, hi.y - p.y, p.z - lo.z, hi.z - p.z)
            let distances = [p.x - lo.x, hi.x - p.x, p.y - lo.y, hi.y - p.y, p.z - lo.z, hi.z - p.z].sorted()
            guard edge < 1e-4 else { continue }
            let fade = min(1, distances[1] / 0.1)
            let normal = b.normals[i]
            positions[i] -= normal * waves * fade * sinf(7.6 * p.x + 3.1 * p.y) * sinf(5.6 * p.z + 2.3 * p.y + 1)
        }
        var outPositions: [SIMD3<Float>] = [], outNormals: [SIMD3<Float>] = [], uvs: [SIMD2<Float>] = [], indices: [UInt32] = []
        for t in 0..<(b.indices.count / 3) {
            let corners = (0..<3).map { Int(b.indices[t * 3 + $0]) }
            let centre = corners.map { b.positions[$0] }.reduce(.zero, +) / 3
            if abs(centre.y) < 1e-3, length(SIMD3(centre.x - hole.x, 0, centre.z - hole.z)) < 0.15 { continue }
            // Flip to face into the room.
            for corner in corners.reversed() {
                indices.append(UInt32(outPositions.count))
                outPositions.append(positions[corner])
                outNormals.append(-b.normals[corner])
                uvs.append(SIMD2(positions[corner].x + positions[corner].z, positions[corner].y) * 0.2 + SIMD2(Float(t % 7) * 0.01, 0))
            }
        }
        // Debris: a closed 5 cm box in the air.
        var debris = RoomBuilder()
        debris.box(min: SIMD3(0, 1.2, 0), max: SIMD3(0.05, 1.25, 0.05), cell: 0.025, part: .floater)
        let base = UInt32(outPositions.count)
        outPositions += debris.positions
        outNormals += debris.normals
        uvs += [SIMD2<Float>](repeating: SIMD2(0.5, 0.5), count: debris.positions.count)
        indices += debris.indices.map { $0 + base }
        return (try! TriangleMesh(positions: outPositions, indices: indices, normals: outNormals, uvs: uvs), hole)
    }

    @Test func flattensFillsAndDropsOnATexturedMesh() throws {
        let (mesh, hole) = Self.boxRoom()
        let result = SpaceCleanup.clean(mesh)
        let report = result.report
        print("S-AI-3 box room:\n  " + report.summaryLines.joined(separator: "\n  "))
        #expect(report.outcome == .cleaned)
        #expect(report.labelSource == .none)
        #expect(report.planes.count == 6)
        #expect(report.floaters == 1)
        #expect(report.holesFilled == 1)
        #expect(abs(report.holeArea - .pi * 0.15 * 0.15) < 0.03)
        // The fill covers the hole, flat on the floor, facing up.
        let fills = (result.mesh.triangleCount - result.addedTriangles)..<result.mesh.triangleCount
        #expect(fills.contains { t in
            let (a, b, c) = result.mesh.triangle(t)
            return SpaceCleanupTruth.covers(a, b, c, hole, normal: SIMD3(0, 1, 0))
        })
        for t in fills {
            let (a, b, c) = result.mesh.triangle(t)
            #expect(max(abs(a.y), abs(b.y), abs(c.y)) < 0.002)
            #expect(cross(b - a, c - a).y >= 0)
        }
        // Every attribute for every vertex, fills included.
        #expect(result.mesh.uvs?.count == result.mesh.vertexCount)
        #expect(result.mesh.normals?.count == result.mesh.vertexCount)
        // Copies of a vertex (one per triangle here) moved together: the kept triangles' corners, by
        // their original position, all landed in one place.
        var landed: [SIMD3<UInt32>: SIMD3<Float>] = [:]
        var kept = 0
        var split = 0
        for t in 0..<mesh.triangleCount where result.keep[t] {
            for corner in 0..<3 {
                let before = mesh.positions[Int(mesh.indices[t * 3 + corner])]
                let after = result.mesh.positions[Int(result.mesh.indices[kept * 3 + corner])]
                let key = SIMD3(before.x.bitPattern, before.y.bitPattern, before.z.bitPattern)
                if let other = landed[key], other != after { split += 1 }
                landed[key] = after
            }
            kept += 1
        }
        #expect(split == 0)
        // The waves (6 mm) are within the tolerance: the walls are flat now.
        let floor = try #require(report.planes.first { $0.kind == .floor })
        #expect(floor.rmsBefore > 0.002)
        #expect(floor.rmsAfter < 0.0002)
    }

    @Test func nothingFlatIsNotASpace() throws {
        var b = RoomBuilder()
        b.sphere(center: SIMD3(0, 0.5, 0), radius: 0.3, part: .box)
        let result = SpaceCleanup.clean(b.mesh)
        #expect(result.report.outcome == .noStructure)
        #expect(result.report.planes.isEmpty)
        #expect(result.report.addedTriangles == 0)
        #expect(result.mesh.triangleCount == b.mesh.triangleCount)
    }

    @Test func earClippingCoversAConcavePolygon() throws {
        // An L, anticlockwise, with a collinear vertex on its long side.
        let polygon: [SIMD2<Float>] = [SIMD2(0, 0), SIMD2(1, 0), SIMD2(2, 0), SIMD2(2, 1), SIMD2(1, 1), SIMD2(1, 2), SIMD2(0, 2)]
        let triangles = try #require(SpaceHoles.earClip(polygon))
        #expect(triangles.count == polygon.count - 2)
        var area: Float = 0
        for (a, b, c) in triangles {
            let p = polygon[a], q = polygon[b], r = polygon[c]
            let doubled = (q.x - p.x) * (r.y - p.y) - (q.y - p.y) * (r.x - p.x)
            #expect(doubled >= -1e-6)
            area += doubled / 2
        }
        #expect(abs(area - 3) < 1e-5)
    }

    // MARK: Files

    @Test func theSceneMeshRoundTrips() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("s-ai-3-scene-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        #expect(!SceneMeshFormat.exists(captureDirectory: directory))
        #expect(try SceneMeshFormat.read(captureDirectory: directory) == nil)
        let turn = RigidTransform(columns: (SIMD3(0, 0, -1), SIMD3(0, 1, 0), SIMD3(1, 0, 0)), translation: SIMD3(1, 2, 3))
        let mesh = ClassifiedSceneMesh(anchors: [
            .init(identifier: "A", transform: turn, vertices: [SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 1, 0), SIMD3(1, 1, 0)],
                  faces: [0, 1, 2, 1, 3, 2], classes: [SurfaceClass.wall.rawValue, SurfaceClass.door.rawValue]),
            .init(identifier: "B", transform: RigidTransform(columns: (SIMD3(1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, 0, 1)), translation: .zero),
                  vertices: [SIMD3(0, 0, 0), SIMD3(0, 0, 1), SIMD3(1, 0, 0)], faces: [0, 1, 2], classes: [], retired: true),
        ], time: 42.5)
        let bytes = try SceneMeshFormat.write(mesh, captureDirectory: directory)
        #expect(bytes > 0)
        #expect(SceneMeshFormat.exists(captureDirectory: directory))
        let read = try #require(try SceneMeshFormat.read(captureDirectory: directory))
        #expect(read == mesh)
        #expect(read.faceCount == 3)
        let world = read.worldFaces()
        #expect(world.map(\.surface) == [.wall, .door, .none])
        #expect(length(world[0].a - SIMD3(1, 2, 3)) < 1e-6)
        let areas = read.areaByClass()
        #expect(abs((areas[.wall] ?? 0) - 0.5) < 1e-5)

        // A cut binary file is corrupt; a newer format is not read.
        let data = try Data(contentsOf: SceneMeshFormat.dataURL(directory))
        try data.prefix(10).write(to: SceneMeshFormat.dataURL(directory))
        #expect(throws: SceneMeshFormat.ReadError.corrupt) { try SceneMeshFormat.read(captureDirectory: directory) }
        try data.write(to: SceneMeshFormat.dataURL(directory))
        var index = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: SceneMeshFormat.indexURL(directory))) as? [String: Any])
        index["format_version"] = 9
        try JSONSerialization.data(withJSONObject: index).write(to: SceneMeshFormat.indexURL(directory))
        #expect(throws: SceneMeshFormat.ReadError.unsupportedVersion(9)) { try SceneMeshFormat.read(captureDirectory: directory) }
    }

    @Test func optionsReadLeniently() throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        #expect(try decoder.decode(SpaceCleanup.Options.self, from: Data("{}".utf8)) == SpaceCleanup.Options())
        let some = try decoder.decode(SpaceCleanup.Options.self, from: Data(#"{"snap_tolerance": 0.012, "labels": {"tolerance": 0.05}, "remove_people": false}"#.utf8))
        #expect(some.snapTolerance == 0.012)
        #expect(some.labels.tolerance == 0.05)
        #expect(some.labels.smoothingRounds == SceneLabelTransfer.Options().smoothingRounds)
        #expect(!some.removePeople)
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        #expect(try decoder.decode(SpaceCleanup.Options.self, from: encoder.encode(some)) == some)
    }

    @Test func theLabRunRoundTripsAndReplays() throws {
        let capture = FileManager.default.temporaryDirectory.appendingPathComponent("s-ai-3-capture-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: capture) }
        try Self.room.writeCapture(Self.scan, sceneMesh: Self.sceneMesh, to: capture)
        let reader = try LidarCaptureReader(captureDirectory: capture)
        let keyframes = try reader.textureKeyframes()
        #expect(keyframes.count == Self.poses.count)
        let views = Self.views(Self.scan)
        let stored = zip(keyframes, views).map { entry, view in
            ObjectCleanupView(cameraToWorld: entry.keyframe.cameraToWorld, intrinsics: entry.keyframe.intrinsics, mask: view.mask, depth: entry.keyframe.depth)
        }
        let sceneMesh = try SceneMeshFormat.read(captureDirectory: capture)
        let result = SpaceCleanup.clean(Self.scan.mesh, views: stored, sceneMesh: sceneMesh)
        let runViews = stored.enumerated().map { index, view in
            SpaceCleanupLabRun.View(
                index: index, keyframe: "images/" + keyframes[index].image.lastPathComponent, orientation: 1,
                people: view.mask.people != nil, personPixels: view.mask.people?.filter { $0 >= 128 }.count ?? 0)
        }
        let run = SpaceCleanupLabRun(
            created: Date(timeIntervalSince1970: 1_800_000_000), build: .init(version: "1", build: "2", commit: "abc", device: "test", system: "26"),
            model: .init(path: "models/x.usdz", pipeline: "lidar-tsdf-1", triangles: Self.scan.mesh.triangleCount, vertices: Self.scan.mesh.vertexCount, readSeconds: 0),
            cleanup: SpaceCleanup.Options(), labels: .init(source: result.report.labelSource, sceneMesh: sceneMesh, readSeconds: 0),
            vision: .init(request: "perfect masks", keyframesWithPeople: runViews.filter { $0.personPixels > 0 }.count, failedKeyframes: 0, decodeSeconds: 0, peopleSeconds: 0),
            maskWidth: Self.maskCamera.width, maskHeight: Self.maskCamera.height, keyframes: keyframes.count, depthAgreement: 0.004,
            cleanupSeconds: result.report.totalSeconds, totalSeconds: result.report.totalSeconds, report: result.report, views: runViews,
            lines: result.report.summaryLines, saved: nil)
        let folder = try SpaceCleanupLabRun.write(run, masks: stored.map(\.mask), mesh: Self.scan.mesh, captureDirectory: capture, date: Date(timeIntervalSince1970: 1_800_000_000))
        #expect(folder.lastPathComponent == "20270115T080000Z-space")
        #expect(folder.deletingLastPathComponent().lastPathComponent == ObjectCleanupLabRun.folder)
        #expect(SpaceCleanupLabRun.isSpaceRun(folder))

        let loaded = try SpaceCleanupLabRun.read(folder)
        #expect(loaded.run.tool == "space")
        #expect(loaded.run.labels.source == "arkit")
        #expect(loaded.run.labels.anchors == Self.sceneMesh.anchors.count)
        #expect(loaded.masks.map(\.people) == stored.map(\.mask.people))
        #expect(loaded.mesh.triangleCount == Self.scan.mesh.triangleCount)
        let again = try SpaceCleanupLabRun.views(of: loaded, capture: reader)
        let replay = SpaceCleanup.clean(loaded.mesh, views: again, sceneMesh: sceneMesh, options: loaded.run.cleanup)
        #expect(replay.report.keptTriangles == loaded.run.report.value?.keptTriangles)
        #expect(replay.report.addedTriangles == loaded.run.report.value?.addedTriangles)
        #expect(replay.report.outcome == .cleaned)
    }
}
