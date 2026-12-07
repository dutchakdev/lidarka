import Foundation
import MeshCore
import Testing
@testable import FusionCore

@Suite("Pose jumps and the replay of a capture")
struct PoseJumpTests {
    static func pose(x: Float = 0, yawDegrees: Float = 0) -> RigidTransform {
        let angle = yawDegrees * .pi / 180
        let c = cos(angle), s = sin(angle)
        return RigidTransform(columns: (SIMD3(c, 0, -s), SIMD3(0, 1, 0), SIMD3(s, 0, c)), translation: SIMD3(x, 1.4, 0))
    }

    @Test func aSteadyHandIsNoJump() {
        var detector = PoseJumpDetector()
        // 0.5 m/s and 60°/s at 60 Hz.
        for i in 0..<120 {
            let t = Double(i) / 60
            #expect(detector.update(pose: Self.pose(x: Float(t) * 0.5, yawDegrees: Float(t) * 60), timestamp: t) == nil)
        }
        #expect(detector.count == 0)
    }

    @Test func aSnapInPositionOrAngleIsAJump() throws {
        let jump = try #require(PoseJumpDetector.jump(from: Self.pose(), to: Self.pose(x: 0.3), interval: 1.0 / 60))
        #expect(abs(jump.translation - 0.3) < 1e-5)
        #expect(jump.rotation < 1e-3)
        let turn = try #require(PoseJumpDetector.jump(from: Self.pose(), to: Self.pose(yawDegrees: 25), interval: 1.0 / 30))
        #expect(abs(turn.rotation * 180 / .pi - 25) < 0.01)
        #expect(PoseJumpDetector.jump(from: Self.pose(), to: Self.pose(x: 0.04), interval: 1.0 / 60) == nil)
        #expect(PoseJumpDetector.jump(from: Self.pose(), to: Self.pose(yawDegrees: 8), interval: 1.0 / 60) == nil)
    }

    @Test func theAllowanceGrowsWithTheGap() {
        // 0.12 m in 1/60 s is a jump; in 0.1 s (dropped frames) it is 1.2 m/s, a fast hand.
        #expect(PoseJumpDetector.jump(from: Self.pose(), to: Self.pose(x: 0.12), interval: 1.0 / 60) != nil)
        #expect(PoseJumpDetector.jump(from: Self.pose(), to: Self.pose(x: 0.12), interval: 0.1) == nil)
        // A pause is not judged, nor a repeated or backwards timestamp.
        #expect(PoseJumpDetector.jump(from: Self.pose(), to: Self.pose(x: 3), interval: 2) == nil)
        #expect(PoseJumpDetector.jump(from: Self.pose(), to: Self.pose(x: 3), interval: 0) == nil)
        #expect(PoseJumpDetector.jump(from: Self.pose(), to: Self.pose(x: 3), interval: -0.1) == nil)
    }

    @Test func theDetectorCountsAndResets() {
        var detector = PoseJumpDetector()
        #expect(detector.update(pose: Self.pose(), timestamp: 0) == nil)
        #expect(detector.update(pose: Self.pose(x: 0.5), timestamp: 1.0 / 60) != nil)
        #expect(detector.update(pose: Self.pose(x: 0.5), timestamp: 2.0 / 60) == nil)
        #expect(detector.count == 1)
        detector.reset()
        #expect(detector.update(pose: Self.pose(x: 5), timestamp: 3.0 / 60) == nil)
    }

    @Test func meshStatsFindLongEdgesAndDegenerates() throws {
        let mesh = try TriangleMesh(
            positions: [SIMD3(0, 0, 0), SIMD3(0.01, 0, 0), SIMD3(0, 0.01, 0), SIMD3(1, 0, 0), SIMD3(2, 0, 0)],
            indices: [0, 1, 2, 0, 1, 3, 0, 0, 1, 0, 3, 4])
        let stats = MeshStats(mesh, longEdge: 0.04)
        #expect(stats.triangles == 4)
        #expect(stats.vertices == 5)
        #expect(abs(stats.longestEdge - 2) < 1e-5)
        #expect(stats.longEdgeTriangles == 2)
        #expect(stats.degenerateTriangles == 3)  // a repeated index, and two triangles flat on a line
        #expect(stats.nonFiniteVertices == 0)
        #expect(stats.bounds?.max.x == 2)
    }

    @Test(.tags(.heavy), .heavyRuns) func aRecordedCaptureReplaysWithItsJump() throws {
        let directory = try temporaryCaptureDirectory()
        let scene = SyntheticScene([.sphere(center: SIMD3(0, 1, 0), radius: 0.2), .floor(height: 0.78)])
        var poses = SyntheticScene.orbit(target: SIMD3(0, 1, 0), radius: 0.8, height: 0.3, count: 16)
        // ARKit snaps 1 m sideways at frame 9, then carries on from there.
        for i in 8..<poses.count {
            poses[i].translation += SIMD3(1, 0, 0)
        }
        let info = LidarSessionInfo(depthWidth: 256, depthHeight: 192, imageWidth: 1920, imageHeight: 1440, voxelSize: 0.01, detail: .normal)
        let writer = try LidarCaptureWriter(captureDirectory: directory, info: info)
        for (i, pose) in poses.enumerated() {
            // Orbit steps are 22.5° and 0.31 m: one frame each 0.25 s keeps it at 90°/s and 1.25 m/s.
            let frame = scene.depthFrame(intrinsics: .lidarDepth, cameraToWorld: pose, timestamp: Double(i) * 0.25)
            try writer.append(frame, colorIntrinsics: .wideColor, keyframeImage: i % 6 == 0 ? writer.nextKeyframeName : nil)
        }
        writer.close()

        let result = try QuickLidarReplayReport.run(capture: directory)
        #expect(result.frames == 16)
        #expect(result.keyframes == 3)
        #expect(abs(result.duration - 15 * 0.25) < 1e-9)
        #expect(result.jumps.map(\.index) == [9])
        #expect(result.parameters.voxelSize == 0.01)
        #expect(result.blocks > 0)
        #expect(result.droppedBlocks == 0)
        #expect(result.nonFiniteVoxels == 0)
        #expect(result.raw.triangles > 0)
        #expect(result.final.triangles > 0)
        #expect(result.final.triangles <= result.raw.triangles)
        #expect(result.final.nonFiniteVertices == 0)
        let bounds = try #require(result.final.bounds)
        #expect(bounds.min.y > 0.7)
        let ply = PLYWriter.binary(try #require(result.finalMesh))
        #expect(ply.count > 100)
        // A coarser voxel on request.
        let coarse = try QuickLidarReplayReport.run(capture: directory, voxelSize: 0.04)
        #expect(coarse.parameters.voxelSize == 0.04)
        #expect(coarse.raw.triangles < result.raw.triangles)
    }
}
