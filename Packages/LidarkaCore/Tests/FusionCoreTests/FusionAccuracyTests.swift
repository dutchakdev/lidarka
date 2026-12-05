import Foundation
import MeshCore
import Testing
@testable import FusionCore

/// Spike S2's accuracy criterion on synthetic data: a fused object's surface within 1 cm.
@Suite("Fusion accuracy: synthetic scans end to end")
struct FusionAccuracyTests {
    /// Views around a target from three heights.
    static func views(around target: SIMD3<Float>, radius: Float, perRing: Int) -> [RigidTransform] {
        [-0.35, 0.1, 0.6].enumerated().flatMap { ring, height in
            SyntheticScene.orbit(target: target, radius: radius, height: Float(height) * radius, count: perRing, startAngle: Float(ring) * 0.4)
        }
    }

    static func fuse(_ scene: SyntheticScene, poses: [RigidTransform], voxelSize: Float, noise: Float) -> TSDFVolume {
        let volume = TSDFVolume(parameters: FusionParameters(voxelSize: voxelSize))
        for (i, pose) in poses.enumerated() {
            volume.integrate(scene.depthFrame(intrinsics: .lidarDepth, cameraToWorld: pose, noise: noise, seed: UInt64(i + 1)))
        }
        return volume
    }

    @Test func aSphereIsWithinTwoMillimetresWithoutNoise() {
        let radius: Float = 0.2
        let centre = SIMD3<Float>(0.03, 1.1, -0.02)
        let scene = SyntheticScene([.sphere(center: centre, radius: radius)])
        let volume = Self.fuse(scene, poses: Self.views(around: centre, radius: 0.7, perRing: 8), voxelSize: 0.01, noise: 0)
        let mesh = MarchingCubes.extract(volume.field)
        #expect(mesh.triangleCount > 1000)
        let errors = mesh.positions.map { abs(length($0 - centre) - radius) }
        let mean = errors.reduce(0, +) / Float(errors.count)
        #expect(mean < 0.002, "mean \(mean)")
        #expect(errors.max()! < 0.01)
    }

    @Test func noisyDepthStaysWithinOneCentimetre() {
        // LiDAR-like noise (σ = 4 mm) on a 30 cm box: the fused faces average it out, and the short
        // fading back band keeps edges and corners from bulging (with the full 4-voxel band the
        // box came out 2.7 cm too wide per side).
        let box = SyntheticScene([.box(min: SIMD3(-0.15, 0.85, -0.15), max: SIMD3(0.15, 1.15, 0.15))])
        let volume = Self.fuse(box, poses: Self.views(around: SIMD3(0, 1, 0), radius: 0.8, perRing: 8), voxelSize: 0.01, noise: 0.004)
        let result = QuickLidarReconstruction.geometry(from: volume.field, options: .init(targetTriangles: 1_000_000))
        let mesh = result.mesh
        #expect(mesh.triangleCount > 1000)
        let errors = mesh.positions.map { abs(box.signedDistance($0)) }.sorted()
        let p95 = errors[errors.count * 95 / 100]
        #expect(p95 < 0.005, "p95 \(p95)")
        #expect(errors.last! < 0.01, "max \(errors.last!)")
        let size = mesh.bounds!.size
        #expect(abs(size.x - 0.3) < 0.01 && abs(size.y - 0.3) < 0.01 && abs(size.z - 0.3) < 0.01, "size \(size)")
        #expect(mesh.normals != nil)
    }

    @Test func geometrySimplifiesToTheBudgetAndDropsDebris() {
        let centre = SIMD3<Float>(0, 1, 0)
        // The sphere plus a tiny sliver far away (a floater).
        let scene = SyntheticScene([.sphere(center: centre, radius: 0.2), .sphere(center: SIMD3(0.38, 1.05, 0.02), radius: 0.008)])
        let volume = Self.fuse(scene, poses: Self.views(around: centre, radius: 0.7, perRing: 6), voxelSize: 0.01, noise: 0)
        let (mesh, report) = QuickLidarReconstruction.geometry(from: volume.field, options: .init(targetTriangles: 2000))
        #expect(report.extractedTriangles > 2000)
        #expect(mesh.triangleCount <= 2100)
        #expect(report.removedComponents >= 1)
        for p in mesh.positions {
            #expect(length(p - centre) < 0.25)
        }
    }

    @Test func anObjectOnAWideFloorSurvivesTheBudget() {
        // A 30 cm box on a floor seen out to the LiDAR's range: far away the floor breaks into many
        // small pieces with open borders. With the borders locked, the box was the only thing left
        // to collapse and vanished from the model (the reprocess test caught it).
        let scene = SyntheticScene([
            .box(min: SIMD3(-0.15, 0.85, -0.15), max: SIMD3(0.15, 1.15, 0.15)),
            .floor(height: 0.85),
        ])
        let poses = SyntheticScene.orbit(target: SIMD3(0, 1, 0), radius: 0.7, height: 0.35, count: 12)
        let volume = Self.fuse(scene, poses: poses, voxelSize: 0.01, noise: 0)
        let target = QuickLidarPolicy.targetTriangles(.normal)
        let (mesh, report) = QuickLidarReconstruction.geometry(from: volume.field, options: .for(.normal))
        #expect(report.extractedTriangles > target * 2)
        #expect(report.finalTriangles <= target + target / 20)
        let size = mesh.bounds!.size
        #expect(size.y > 0.27, "size \(size)")
        // The box's top face is still there, flat.
        let top = mesh.positions.filter { abs($0.y - 1.15) < 0.02 && abs($0.x) < 0.17 && abs($0.z) < 0.17 }
        #expect(top.count >= 4, "\(top.count) vertices on the top")
    }
}
