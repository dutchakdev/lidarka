import Foundation
import MeshCore
import Testing
@testable import FusionCore

/// Spike S-AI-2b: «Вирізати предмет» for small subjects (3–10 cm, scanned from 20–40 cm), the vase
/// (medium) and large ones (a chair, a sofa against the wall; 0.8–2 m, from 1–2 m), on the scenes' own
/// meshes and fused as on the phone.
@Suite("Object cleanup: small, medium and large subjects", .tags(.heavy), .heavyRuns)
struct ObjectCleanupSizeTests {
    typealias Base = ObjectCleanupTests
    typealias Subject = SyntheticTabletop.Subject

    /// What a cleanup kept, against the ground truth.
    struct Measured {
        /// Shares of the subject's area and of everything else's that were kept…
        var object: Float
        /// …and of the subject's area more than `above` over its support (the fusion blends the
        /// lowest voxel into the table).
        var objectAbove: Float
        var rest: Float
        var parts: [SyntheticTabletop.Part: Float]
        var result: ObjectCleanup.Result
        var decision: AIProcessingKind.Decision

        var line: String {
            let others = parts.filter { $0.key != .object }.sorted { $0.key.rawValue < $1.key.rawValue }
                .map { "\($0.key) \(Base.percent($0.value))" }.joined(separator: ", ")
            let size = result.report.targetSize.map { String(format: ", %.2f m across", $0) } ?? ""
            let failed = decision.checks.filter { !$0.passed }.map(\.rule.rawValue).joined(separator: ", ")
            return "kept \(Base.percent(object)) of the subject (\(Base.percent(objectAbove)) above its lowest voxel; \(others))\(size); target \(result.report.targetSource.rawValue); route \(decision.kind.rawValue)\(failed.isEmpty ? "" : " (failed: \(failed))")"
        }
    }

    static let objectLabels: [SyntheticTabletop.Part: UInt8] = [.object: 1, .book: 2, .bottle: 3, .hand: 1, .sheet: 4]
    /// In a room Vision gives furniture its own instances too.
    static let roomLabels: [SyntheticTabletop.Part: UInt8] = [.object: 1, .book: 2, .table: 3]

    /// Cleans `mesh` (the scene's own when nil) with perfect masks from `poses`, grown `spill` pixels
    /// onto their surroundings, and routes it. Of the scene's own mesh only what the keyframes saw
    /// counts; a fused mesh's triangles get the nearest part.
    static func measure(
        _ scene: SyntheticTabletop, mesh: TriangleMesh? = nil, poses: [RigidTransform], spill: Int = 0, lidar: Bool = false,
        labels: [SyntheticTabletop.Part: UInt8] = objectLabels, above: Float = 0
    ) -> Measured {
        let own = mesh == nil
        let mesh = mesh ?? scene.mesh
        let views = poses.map { pose in
            ObjectCleanupView(
                cameraToWorld: pose, intrinsics: .wideColor,
                mask: scene.mask(intrinsics: Base.maskCamera, cameraToWorld: pose, labels: labels, spill: spill),
                depth: lidar ? scene.depthFrame(cameraToWorld: pose) : nil)
        }
        let result = ObjectCleanup.clean(mesh, views: views)
        let truth = own ? scene.parts : scene.nearestParts(to: Base.centres(mesh))
        let counted = own ? scene.seen(from: poses, intrinsics: Base.maskCamera) : [Bool](repeating: true, count: mesh.triangleCount)
        var total: [SyntheticTabletop.Part: Float] = [:], kept: [SyntheticTabletop.Part: Float] = [:]
        var aboveTotal: Float = 0, aboveKept: Float = 0
        for t in 0..<mesh.triangleCount where counted[t] {
            let (a, b, c) = mesh.triangle(t)
            let area = length(cross(b - a, c - a)) / 2
            total[truth[t], default: 0] += area
            if result.keep[t] { kept[truth[t], default: 0] += area }
            if truth[t] == .object, (a.y + b.y + c.y) / 3 - scene.supportHeight > above {
                aboveTotal += area
                if result.keep[t] { aboveKept += area }
            }
        }
        var parts: [SyntheticTabletop.Part: Float] = [:]
        for (part, area) in total where area > 0 { parts[part] = (kept[part] ?? 0) / area }
        let restTotal = total.filter { $0.key != .object }.values.reduce(0, +)
        let restKept = kept.filter { $0.key != .object }.values.reduce(0, +)
        return Measured(
            object: parts[.object] ?? 0, objectAbove: aboveTotal > 0 ? aboveKept / aboveTotal : 0,
            rest: restTotal > 0 ? restKept / restTotal : 0, parts: parts, result: result,
            decision: AIProcessingKind.decide(mesh: mesh, views: views, result: result))
    }

    /// The scene fused from `poses` inside `bounds` at `voxel`, as Quick LiDAR's finalize does
    /// (marching cubes and its debris cleanup; not simplified).
    static func fused(_ scene: SyntheticTabletop, poses: [RigidTransform], voxel: Float, bounds: FusionBounds) -> TriangleMesh {
        let volume = TSDFVolume(parameters: FusionParameters(voxelSize: voxel, blockCapacity: 400_000, bounds: bounds))
        for pose in poses {
            volume.integrate(scene.depthFrame(cameraToWorld: pose))
        }
        return QuickLidarReconstruction.geometry(from: volume.field, options: .init(targetTriangles: .max)).mesh
    }

    // MARK: Every size on its own mesh

    @Test(arguments: Subject.allCases)
    func everySubjectOnItsOwnMeshIsKeptAndRoutedToObject(_ subject: Subject) {
        let scene = SyntheticTabletop(.init(subject: subject))
        let poses = scene.objectScan(perRing: 12)
        let m = Self.measure(scene, poses: poses)
        print("S-AI-2b \(subject.rawValue) (\(subject.size.rawValue)), own mesh, \(poses.count) keyframes: \(m.line)")
        #expect(m.object > 0.98, "\(m.line)")
        #expect(m.rest < 0.002, "\(m.line)")
        #expect(m.result.report.outcome == .kept)
        #expect(m.decision.kind == .object, "\(m.decision.lines)")
        #expect(m.decision.evidence.sizeClass?.rawValue == subject.size.rawValue, "\(String(describing: m.decision.evidence.subjectSize))")
        if subject == .sofa {
            // Its arms and feet are boxes of their own, smaller than a tenth of its base: kept as near.
            #expect((m.result.report.piecesKeptNear ?? 0) >= 2)
        }
    }

    // MARK: Small

    @Test(arguments: Subject.of(.small), [QuickLidarDetail.normal, .high])
    func smallSubjectsFusedAsOnThePhone(_ subject: Subject, detail: QuickLidarDetail) {
        // From 25 cm Quick LiDAR fuses at 1 cm («Нормальна») or 5 mm («Висока»): a ring box is 4–8
        // voxels across. The lowest voxel blends into the table either way; Vision's soft edge (2 px
        // here) gives it back to the object, and the support plane takes the table ring.
        let scene = SyntheticTabletop(.init(subject: subject))
        let poses = scene.objectScan(perRing: 12)
        let voxel = QuickLidarPolicy.voxelSize(detail: detail, distance: 0.3)
        let mesh = Self.fused(scene, poses: poses, voxel: voxel, bounds: scene.scanBounds)
        let sharp = Self.measure(scene, mesh: mesh, poses: poses, lidar: true, above: voxel)
        let soft = Self.measure(scene, mesh: mesh, poses: poses, spill: 2, lidar: true, above: voxel)
        print("S-AI-2b \(subject.rawValue) fused at \(Int(voxel * 1000)) mm (\(mesh.triangleCount) triangles): sharp masks \(sharp.line); soft edges \(soft.line)")
        #expect(sharp.object > 0.78, "\(sharp.line)")
        #expect(soft.object > 0.88, "\(soft.line)")
        for m in [sharp, soft] {
            #expect(m.objectAbove > 0.97, "\(m.line)")
            #expect(m.rest < 0.005, "\(m.line)")
            #expect(m.decision.kind == .object, "\(m.decision.lines)")
        }
    }

    @Test func theSupportPlaneLeavesTheFlatTopOfASmallThing() {
        // At 1 cm the figurine's base (8 mm tall) is the lowest flat patch left once the table is
        // dropped; it meets only the base's own dropped side, not the table: it stays. (Before
        // S-AI-2b it went as «the support»: 76 % of the figurine kept.)
        let scene = SyntheticTabletop(.init(subject: .figurine))
        let poses = scene.objectScan(perRing: 12)
        let mesh = Self.fused(scene, poses: poses, voxel: 0.01, bounds: scene.scanBounds)
        let m = Self.measure(scene, mesh: mesh, poses: poses, lidar: true)
        print("S-AI-2b figurine at 1 cm, sharp masks: \(m.line); support \(m.result.report.supportHeight.map { String(format: "%.4f", $0) } ?? "none")")
        #expect(m.object > 0.85, "\(m.line)")
        #expect(m.result.report.supportHeight.map { abs($0 - scene.tableHeight) < 0.003 } ?? true)
    }

    @Test(arguments: [Subject.figurine, .cup])
    func aThingBesideASmallSubjectInItsInstanceGoes(_ subject: Subject) {
        // On the Mac Vision put the book (a 22 cm slab 11 cm beside the figurine) into the figurine's
        // instance in most keyframes, and the votes kept 79 % of it (the cup's: 13 %). Here the masks
        // merge them in every keyframe. Once the table between them is voted out the book is a piece
        // of its own, farther from the subject than half the subject's size: it goes.
        let scene = SyntheticTabletop(.init(subject: subject))
        let poses = scene.objectScan(perRing: 12)
        let mesh = Self.fused(scene, poses: poses, voxel: 0.01, bounds: scene.scanBounds)
        let m = Self.measure(scene, mesh: mesh, poses: poses, lidar: true, labels: [.object: 1, .book: 1])
        print("S-AI-2b \(subject.rawValue) and the book in one instance: \(m.line); pieces far \(m.result.report.piecesFar ?? 0)")
        #expect((m.parts[.book] ?? 1) < 0.01, "\(m.line)")
        #expect(m.object > 0.78, "\(m.line)")
        #expect((m.result.report.piecesFar ?? 0) >= 1)
        #expect(m.decision.kind == .object, "\(m.decision.lines)")
    }

    // MARK: Large

    @Test(arguments: [Subject.chair, .sofa])
    func largeSubjectsFusedAsOnThePhone(_ subject: Subject) {
        // From 1.3–1.8 m Quick LiDAR fuses at 1.5 cm. Soft mask edges (3 px ≈ 2 cm there) put a strip
        // of the floor round the feet and of the wall behind the sofa into the masks; the support
        // plane takes the floor's, the votes and the pieces the wall's.
        let scene = SyntheticTabletop(.init(subject: subject))
        let poses = scene.objectScan(perRing: 12)
        let mesh = Self.fused(scene, poses: poses, voxel: QuickLidarPolicy.voxelSize(detail: .normal, distance: 1.5), bounds: scene.scanBounds)
        let m = Self.measure(scene, mesh: mesh, poses: poses, spill: 3, lidar: true)
        print("S-AI-2b \(subject.rawValue) fused at 15 mm (\(mesh.triangleCount) triangles), soft edges: \(m.line); support \(m.result.report.supportHeight.map { String(format: "%.3f", $0) } ?? "none")")
        #expect(m.object > 0.97, "\(m.line)")
        #expect((m.parts[.room] ?? 0) < 0.005, "\(m.line)")
        #expect((m.parts[.table] ?? 0) < 0.01, "\(m.line)")
        #expect(m.decision.kind == .object, "\(m.decision.lines)")
    }

    @Test func aLargeSubjectOnlyPartlyInViewIsStillOneSubject() {
        // Along the sofa 0.6 m from its front: each keyframe sees a part of it, its axes are parallel.
        let scene = SyntheticTabletop(.init(subject: .sofa))
        let poses = scene.closeSweep(count: 24)
        let m = Self.measure(scene, poses: poses)
        print("S-AI-2b sofa, close along its front: \(m.line)\n  " + (m.result.report.summaryLines + m.decision.lines).joined(separator: "\n  "))
        #expect(m.object > 0.9, "\(m.line)")
        #expect(m.rest < 0.005, "\(m.line)")
        #expect(m.decision.kind == .object, "\(m.decision.lines)")
    }
}
