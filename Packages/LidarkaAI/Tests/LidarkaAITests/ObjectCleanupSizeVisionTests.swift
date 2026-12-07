import CoreGraphics
import Foundation
import FusionCore
import MeshCore
import Testing
@testable import LidarkaAI

/// Spike S-AI-2b with the real model: every size of subject rendered as an upright phone's keyframes,
/// Vision on them, «Вирізати предмет» on the scan fused at Quick LiDAR's voxel for the distance, and
/// the «AI-обробка» route; and, for the route, a close pass along the sofa, a pan from a few steps
/// back and a walk through the room. Prints the numbers for the spike's document (`swift test` on the
/// build Mac); in the Simulator Vision's models do not run and it stops at Vision's error. A run takes
/// four of the ten scans unless asked for all (`Scan.selected`).
///
/// One scan at a time, as the older Vision test runs: side by side, the ten scans (each blocking a
/// thread of the test runner's pool in Vision) did not finish in 45 minutes on the build Mac. Each
/// scan's lines go out as soon as it is done.
@Suite("Vision → «Вирізати предмет» and the route, small to large", .serialized)
struct ObjectCleanupSizeVisionTests {
    typealias Base = ObjectCleanupVisionTests

    enum Scan: String, CaseIterable, Sendable {
        case ringBox = "ring box"
        case wallet, cup, figurine, vase, chair, sofa
        case sofaClose = "close along the sofa"
        case sofaPan = "pan in front of the sofa"
        case roomWalk = "walk past the sofa"

        var subject: SyntheticTabletop.Subject {
            switch self {
            case .ringBox: .ringBox
            case .wallet: .wallet
            case .cup: .cup
            case .figurine: .figurine
            case .vase: .vase
            case .chair: .chair
            case .sofa, .sofaClose, .sofaPan, .roomWalk: .sofa
            }
        }

        var route: AIProcessingKind {
            switch self {
            case .sofaPan, .roomWalk: .space
            default: .object
            }
        }

        /// The keyframes, the phone held upright.
        func poses(_ scene: SyntheticTabletop) -> [RigidTransform] {
            switch self {
            case .sofaClose: scene.closeSweep(count: 12).map(SyntheticTabletop.upright)
            case .sofaPan: scene.wallPan(count: 18).map(SyntheticTabletop.upright)
            case .roomWalk:
                SyntheticTabletop.roomWalk(
                    from: SIMD3(1.6, 1.4, 1.6), to: SIMD3(-1.3, 1.4, 1.2), fromYaw: 0.2, toYaw: -.pi - 0.4, count: 24
                ).map(SyntheticTabletop.upright)
            default: scene.objectScan(perRing: 6, portrait: true)
            }
        }

        /// The scans a run takes: by default one of each size and the pan that routes to a space
        /// (about 2 of the 4½ minutes the ten take on the build Mac); all ten with `LIDARKA_TEST_FULL=1`
        /// (`remote-xcode.sh run test --full`, docs/dev/remote-builds.md).
        static var selected: [Scan] {
            ProcessInfo.processInfo.environment["LIDARKA_TEST_FULL"] == "1" ? allCases : [.cup, .vase, .sofa, .sofaPan]
        }

        /// Fused inside the scan's box for the object scans, the whole room for the room's.
        func bounds(_ scene: SyntheticTabletop) -> FusionBounds {
            switch self {
            case .sofaPan, .roomWalk: FusionBounds(min: SIMD3(-1.9, -0.1, -1.7), max: SIMD3(2, 2.2, 2))
            default: scene.scanBounds
            }
        }
    }

    /// Kept share of `parts`' area.
    static func kept(_ parts: Set<SyntheticTabletop.Part>, _ keep: [Bool], mesh: TriangleMesh, truth: [SyntheticTabletop.Part]) -> Float {
        var total: Float = 0, kept: Float = 0
        for t in 0..<mesh.triangleCount where parts.contains(truth[t]) {
            let (a, b, c) = mesh.triangle(t)
            let u = b - a, v = c - a
            let crossed = SIMD3(u.y * v.z - u.z * v.y, u.z * v.x - u.x * v.z, u.x * v.y - u.y * v.x)
            let area = (crossed * crossed).sum().squareRoot() / 2
            total += area
            if keep[t] { kept += area }
        }
        return total > 0 ? kept / total : 0
    }

    @Test(arguments: Scan.selected)
    func visionOnEverySize(_ scan: Scan) throws {
        let scene = SyntheticTabletop(.init(subject: scan.subject))
        let poses = scan.poses(scene)
        let segmenter = ObjectSegmenter(options: .init())
        var masks: [ObjectMask] = []
        var ious: [Float] = [], spills: [Float] = [], found = 0, inView = 0, instances = 0
        var timing = ObjectSegmenter.Timing()
        for pose in poses {
            let image = try #require(KeyframePictures.cgImage(scene.colorImage(intrinsics: Base.picture, cameraToWorld: pose)))
            let orientation = try #require(KeyframeOrientation(cameraToWorld: pose))
            let segmentation: ObjectSegmenter.Segmentation
            do {
                segmentation = try segmenter.segment(image, orientation: orientation, maskWidth: 256, maskHeight: 192)
            } catch {
                #if targetEnvironment(simulator)
                return  // Vision's models do not run in the Simulator (`ObjectCleanupVisionTests`).
                #else
                Issue.record("Vision failed: \(error)")
                return
                #endif
            }
            masks.append(segmentation.mask)
            timing = timing + segmentation.timing
            instances += segmentation.instances
            // Against the perfect mask: the instance that matches the subject best, and how much of
            // it lies outside the subject (spill onto the table, the floor, the wall).
            let truth = scene.mask(intrinsics: Base.maskCamera, cameraToWorld: pose, labels: [.object: 1], people: []).instances.map { $0 == 1 }
            let truthPixels = truth.filter { $0 }.count
            guard truthPixels > 0 else { continue }
            inView += 1
            let best = Base.bestInstance(segmentation.mask, truth: truth)
            ious.append(best.iou)
            if best.iou >= 0.5 { found += 1 }
            if best.label != 0 {
                let outside = zip(segmentation.mask.instances, truth).filter { $0.0 == best.label && !$0.1 }.count
                spills.append(Float(outside) / Float(truthPixels))
            }
        }

        // The scan fused as on the phone: Quick LiDAR's voxel for the median distance to the subject.
        let distances = poses.map { (($0.translation - scene.objectCenter) * ($0.translation - scene.objectCenter)).sum().squareRoot() }.sorted()
        let distance = distances[distances.count / 2]
        let voxel = QuickLidarPolicy.voxelSize(detail: .normal, distance: distance)
        let volume = TSDFVolume(parameters: FusionParameters(voxelSize: voxel, blockCapacity: 400_000, bounds: scan.bounds(scene)))
        for pose in poses {
            volume.integrate(scene.depthFrame(cameraToWorld: pose))
        }
        let mesh = QuickLidarReconstruction.geometry(from: volume.field, options: .init(targetTriangles: 60_000)).mesh
        let truth = scene.nearestParts(to: (0..<mesh.triangleCount).map { t in
            let (a, b, c) = mesh.triangle(t)
            return (a + b + c) / 3
        })
        func views(_ masks: [ObjectMask]) -> [ObjectCleanupView] {
            zip(poses, masks).map { pose, mask in
                ObjectCleanupView(cameraToWorld: pose, intrinsics: .wideColor, mask: mask, depth: scene.depthFrame(cameraToWorld: pose))
            }
        }
        let visionViews = views(masks)
        let vision = ObjectCleanup.clean(mesh, views: visionViews)
        let route = AIProcessingKind.decide(mesh: mesh, views: visionViews, result: vision)
        let perfectMasks = poses.map { scene.mask(intrinsics: Base.maskCamera, cameraToWorld: $0, labels: [.object: 1, .book: 2], people: []) }
        let perfect = ObjectCleanup.clean(mesh, views: views(perfectMasks))

        let rest: Set<SyntheticTabletop.Part> = [.book, .table, .room, .bottle, .sheet]
        let n = Float(max(inView, 1))
        let subject = Self.kept([.object], vision.keep, mesh: mesh, truth: truth)
        let others = Self.kept(rest, vision.keep, mesh: mesh, truth: truth)
        var lines = [
            "S-AI-2b Vision (\(Base.isSimulator ? "Simulator" : "Mac")), \(scan.rawValue) (\(scene.subject.rawValue), \(scene.subject.size.rawValue)): \(poses.count) keyframes from \(String(format: "%.2f", distance)) m, subject in view in \(inView); Vision found it in \(found) (IoU ≥ 50 %), IoU mean \(Base.percent(ious.reduce(0, +) / n)), min \(Base.percent(ious.min() ?? 0)), spill \(Base.percent(spills.reduce(0, +) / Float(max(spills.count, 1)))) of its area, \(String(format: "%.1f", Float(instances) / Float(max(poses.count, 1)))) instances a frame, foreground \(Base.milliseconds(timing.foreground / Double(max(poses.count, 1)))) a frame",
            "  fused at \(Int(voxel * 1000)) mm, \(mesh.triangleCount) triangles: with Vision kept \(Base.percent(subject)) of the subject, \(Base.percent(Self.kept([.table], vision.keep, mesh: mesh, truth: truth))) of the table/cabinet, \(Base.percent(Self.kept([.room], vision.keep, mesh: mesh, truth: truth))) of the room, \(Base.percent(Self.kept([.book], vision.keep, mesh: mesh, truth: truth))) of the book; outcome \(vision.report.outcome.rawValue), target \(vision.report.targetSource.rawValue); with perfect masks \(Base.percent(Self.kept([.object], perfect.keep, mesh: mesh, truth: truth))) / \(Base.percent(Self.kept(rest, perfect.keep, mesh: mesh, truth: truth)))",
        ]
        lines += vision.report.summaryLines.map { "  " + $0 }
        lines += route.lines.map { "  " + $0 }
        // Unbuffered: a run stopped halfway still shows the scans done.
        FileHandle.standardOutput.write(Data((lines.joined(separator: "\n") + "\n").utf8))

        #expect(route.kind == scan.route, "\(route.lines)")
        if scan.route == .object {
            #expect(subject > 0.7, "\(lines)")
            #expect(others < 0.05, "\(lines)")
        }
    }
}
