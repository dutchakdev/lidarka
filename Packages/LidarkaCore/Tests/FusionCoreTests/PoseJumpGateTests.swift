import Foundation
import MeshCore
import Testing
@testable import FusionCore

@Suite("Pose jumps: fusion holds until the poses settle")
struct PoseJumpGateTests {
    static func pose(x: Float = 0) -> RigidTransform { PoseJumpTests.pose(x: x) }

    /// Runs `poses` (x per frame) through a gate at `rate` Hz; the verdicts.
    static func verdicts(_ xs: [Float], rate: Double = 60, gate: inout PoseJumpGate, normal: (Int) -> Bool = { _ in true }) -> [Bool] {
        xs.enumerated().map { i, x in
            gate.update(pose: pose(x: x), timestamp: Double(i) / rate, trackingIsNormal: normal(i)).fuse
        }
    }

    @Test func aSteadyHandAlwaysFuses() {
        var gate = PoseJumpGate()
        let fused = Self.verdicts((0..<120).map { Float($0) / 60 * 0.5 }, gate: &gate)
        #expect(fused.allSatisfy { $0 })
        #expect(gate.jumps == 0 && gate.holds == 0 && !gate.isHolding && gate.heldSeconds == 0)
    }

    @Test func aJumpHoldsUntilHalfASecondOfSteadyPoses() {
        var gate = PoseJumpGate()
        // ARKit snaps 30 cm at 0.5 s (frame 30) and stays there.
        let fused = Self.verdicts((0..<90).map { $0 >= 30 ? 0.3 : 0 }, gate: &gate)
        #expect(fused[..<30].allSatisfy { $0 })
        #expect(fused[30..<60].allSatisfy { !$0 })
        #expect(fused[60...].allSatisfy { $0 })
        #expect(gate.jumps == 1 && gate.holds == 1 && !gate.isHolding)
        #expect(abs(gate.heldSeconds - 0.5) < 1e-9)
    }

    @Test func aGlitchOutAndBackIsOneHoldEndingHalfASecondAfterTheReturn() {
        var gate = PoseJumpGate()
        // 12 cm out at 1.0 s (frame 60), back at 1.3 s (frame 78).
        let fused = Self.verdicts((0..<150).map { (60..<78).contains($0) ? 0.12 : 0 }, gate: &gate)
        #expect(fused[..<60].allSatisfy { $0 })
        #expect(fused[60..<108].allSatisfy { !$0 })
        #expect(fused[108...].allSatisfy { $0 })
        #expect(gate.jumps == 2 && gate.holds == 1)
        #expect(abs(gate.heldSeconds - 0.8) < 1e-9)
    }

    @Test func limitedTrackingStartsTheRunOver() {
        var gate = PoseJumpGate()
        // A jump at frame 30; frames 40…44 limited: the run starts again at 45 and ends 0.5 s later.
        let fused = Self.verdicts((0..<100).map { $0 >= 30 ? 0.3 : 0 }, gate: &gate, normal: { !(40..<45).contains($0) })
        #expect(fused[30..<75].allSatisfy { !$0 })
        #expect(fused[75...].allSatisfy { $0 })
        #expect(gate.holds == 1)
    }

    @Test func sparseFramesNeedThreeSteps() {
        var gate = PoseJumpGate()
        // Recorded frames 0.25 s apart (a version 1 capture's replay): 1 m at frame 4. Two steps
        // span 0.5 s already; the third resumes.
        let fused = Self.verdicts([0, 0, 0, 0, 1, 1, 1, 1, 1], rate: 4, gate: &gate)
        #expect(fused == [true, true, true, true, false, false, false, true, true])
    }

    @Test func aPauseKeepsAHoldInProgress() {
        var gate = PoseJumpGate()
        _ = Self.verdicts((0..<40).map { $0 >= 30 ? 0.3 : 0 }, gate: &gate)
        #expect(gate.isHolding)
        gate.reset()
        // After the pause the camera is elsewhere: no jump, but the hold needs a whole clean run.
        var fused: [Bool] = []
        for i in 0..<40 {
            fused.append(gate.update(pose: Self.pose(x: 2), timestamp: 10 + Double(i) / 60).fuse)
        }
        #expect(fused[..<30].allSatisfy { !$0 })
        #expect(fused[30...].allSatisfy { $0 })
        #expect(gate.jumps == 1 && gate.holds == 1)
    }

    // MARK: A wall scanned through a pose glitch

    /// The live fusion (30 Hz, like the GPU), and the replay of what it recorded (≤ 10 Hz).
    @Test(.tags(.heavy), .heavyRuns) func aGlitchLeavesNoSecondWallWithTheHold() throws {
        let truth = WallGlitch.measure(WallGlitch.live(glitch: false, gated: true).volume.field)
        let held = WallGlitch.live(glitch: true, gated: true)
        let unheld = WallGlitch.live(glitch: true, gated: false)
        let gated = WallGlitch.measure(held.volume.field)
        let ungated = WallGlitch.measure(unheld.volume.field)
        print("pose glitch, live 30 Hz: no glitch \(truth) · held \(gated) (\(held.heldFrames) frames held) · not held \(ungated)")

        #expect(truth.strayArea < 0.002)
        #expect(truth.thickness < 0.02)
        // Held: no surface away from the wall beyond what the clean scan has, no thicker wall.
        #expect(gated.strayArea <= truth.strayArea + 0.002)
        #expect(gated.thickness <= truth.thickness + 0.005)
        #expect(gated.wallArea > truth.wallArea * 0.9)
        // Not held: the glitch's frames put a second wall 12 cm behind the first.
        #expect(ungated.strayArea > 0.1)
        #expect(ungated.thickness > 0.1)
        #expect(held.heldFrames > 0)
    }

    @Test(.tags(.heavy), .heavyRuns) func theReplayLeavesOutTheFramesTheLiveFusionHeld() throws {
        let directory = try temporaryCaptureDirectory()
        let live = WallGlitch.live(glitch: true, gated: true, recordTo: directory)
        let reader = try LidarCaptureReader(captureDirectory: directory)
        #expect(reader.info.formatVersion == 2 && reader.marksHeldFrames)
        let held = QuickLidarReplay.heldRecords(reader)
        let marked = reader.records.filter { $0.skipFusion == LidarFrameRecord.heldAfterPoseJump }
        #expect(held == Set(marked.map(\.index)))
        #expect(held.count == live.heldRecorded && !held.isEmpty)
        // Every recorded frame inside the glitch is held; the held ones span the glitch and the settling.
        for record in reader.records where WallGlitch.glitch.contains(record.time) {
            #expect(held.contains(record.index))
        }
        #expect(marked.allSatisfy { $0.time >= WallGlitch.glitch.lowerBound && $0.time < WallGlitch.glitch.upperBound + 0.5 + 1e-9 })
        // The mirror filter's viewpoints leave the held poses out.
        #expect(reader.cameraPoses.count == reader.records.count - held.count)

        let parameters = QuickLidarReplay.parameters(for: reader.info, availableMemory: 1_000_000_000)
        let replayed = WallGlitch.measure(try QuickLidarReplay.fuse(reader, parameters: parameters).field)
        let everything = WallGlitch.measure(try QuickLidarReplay.fuse(reader, parameters: parameters, holdAfterJumps: false).field)
        print("pose glitch, replay of \(reader.records.count) recorded frames: held \(replayed) (\(held.count) frames left out) · not held \(everything)")
        #expect(replayed.strayArea < 0.002)
        #expect(replayed.thickness < 0.02)
        #expect(everything.strayArea > 0.1)
        #expect(everything.thickness > 0.1)

        // The developer replay reports the same.
        let report = try QuickLidarReplayReport.run(capture: directory, mirrors: nil)
        #expect(report.heldFrames == held.count && report.heldFromMarks)
    }

    @Test(.tags(.heavy), .heavyRuns) func aVersionOneCaptureRunsTheGateOverItsRecordedPoses() throws {
        let directory = try temporaryCaptureDirectory()
        let scene = SyntheticScene([.sphere(center: SIMD3(0, 1, 0), radius: 0.2), .floor(height: 0.78)])
        var poses = SyntheticScene.orbit(target: SIMD3(0, 1, 0), radius: 0.8, height: 0.3, count: 16)
        // ARKit snaps 1 m sideways at the 9th recorded frame and carries on from there.
        for i in 8..<poses.count { poses[i].translation += SIMD3(1, 0, 0) }
        var info = LidarSessionInfo(depthWidth: 256, depthHeight: 192, imageWidth: 1920, imageHeight: 1440, voxelSize: 0.01, detail: .normal)
        info.formatVersion = 1
        let writer = try LidarCaptureWriter(captureDirectory: directory, info: info)
        for (i, pose) in poses.enumerated() {
            try writer.append(scene.depthFrame(intrinsics: .lidarDepth, cameraToWorld: pose, timestamp: Double(i) * 0.25), colorIntrinsics: .wideColor)
        }
        writer.close()
        let reader = try LidarCaptureReader(captureDirectory: directory)
        #expect(reader.info.formatVersion == 1 && !reader.marksHeldFrames)
        // Records count from 1: the jump is the 9th, the run's third step (0.75 s later) fuses.
        #expect(QuickLidarReplay.heldRecords(reader) == [9, 10, 11])

        // A version 1 capture of the 12 cm glitch: at 10 Hz the step is within a fast hand's reach,
        // so only the live fusion (60 Hz) can tell; the marks are what carries its verdict.
        let glitch = try temporaryCaptureDirectory()
        _ = WallGlitch.live(glitch: true, gated: true, recordTo: glitch)
        let lidar = glitch.appendingPathComponent(LidarCaptureFormat.folder)
        var old = try LidarCaptureReader(captureDirectory: glitch).info
        old.formatVersion = 1
        try JSONEncoder().encode(old).write(to: lidar.appendingPathComponent(LidarCaptureFormat.sessionFile))
        #expect(QuickLidarReplay.heldRecords(try LidarCaptureReader(captureDirectory: glitch)).isEmpty)
    }
}

/// A pan along a wall 1 m away: 2.5 s at 60 Hz, 0.2 m/s sideways. From 1.0 s to 1.3 s ARKit's pose
/// is 12 cm nearer the wall than the camera is (a glitch), then snaps back. The depth is what the
/// sensor saw from where it really was, so those frames put the wall 12 cm behind itself: in blocks
/// no later frame reaches (they stop at the wall), the copy stays. (A copy in front of the wall
/// within the true wall's blocks would be carved away by the frames after it.)
enum WallGlitch {
    static let wall: Float = -1.0
    static let scene = SyntheticScene([.box(min: SIMD3(-2, 0, -1.1), max: SIMD3(2, 2.4, wall))])
    static let rate = 60.0
    static let count = 150
    static let glitch = 1.0..<1.3
    static let offset = SIMD3<Float>(0, 0, -0.12)

    /// The frames as the sensor saw them, computed once for every test.
    static let frames: [DepthFrame] = (0..<count).map { i in
        let t = Double(i) / rate
        let x = Float(-0.25 + 0.2 * t)
        let pose = RigidTransform.lookAt(eye: SIMD3(x, 1.2, 0), target: SIMD3(x, 1.2, wall))
        return scene.depthFrame(intrinsics: .lidarDepth, cameraToWorld: pose, timestamp: t)
    }

    static func frame(_ i: Int, glitch: Bool) -> DepthFrame {
        var frame = frames[i]
        if glitch, self.glitch.contains(frame.timestamp) { frame.cameraToWorld.translation += offset }
        return frame
    }

    struct Live {
        var volume: TSDFVolume
        /// Camera frames the gate held, and the recorded ones among them.
        var heldFrames = 0
        var heldRecorded = 0
    }

    /// The live pipeline on the CPU: every frame judged by the gate, fused at 30 Hz unless held
    /// (`gated`), recorded at ≤ 10 Hz with the gate's marks (`QuickLidarPipeline.process`).
    static func live(glitch: Bool, gated: Bool, recordTo directory: URL? = nil) -> Live {
        var live = Live(volume: TSDFVolume(parameters: FusionParameters(voxelSize: 0.01)))
        var gate = PoseJumpGate()
        var throttle = DepthRecordingThrottle()
        var lastIntegration: Double?
        let writer = directory.flatMap {
            try? LidarCaptureWriter(captureDirectory: $0, info: LidarSessionInfo(
                depthWidth: 256, depthHeight: 192, imageWidth: 1920, imageHeight: 1440, voxelSize: 0.01, detail: .normal))
        }
        for i in 0..<count {
            let frame = frame(i, glitch: glitch)
            let t = frame.timestamp
            let held = !gate.update(pose: frame.cameraToWorld, timestamp: t).fuse
            if held { live.heldFrames += 1 }
            if !(held && gated), lastIntegration.map({ t - $0 >= 0.9 / QuickLidarPolicy.maxIntegrationRate }) ?? true {
                lastIntegration = t
                live.volume.integrate(frame)
            }
            if let writer, throttle.shouldRecord(pose: frame.cameraToWorld, timestamp: t) {
                _ = try? writer.append(frame, colorIntrinsics: .wideColor, skipFusion: held ? LidarFrameRecord.heldAfterPoseJump : nil)
                if held { live.heldRecorded += 1 }
            }
        }
        writer?.close()
        return live
    }

    /// The raw surface (marching cubes, as the live mesh) against the wall.
    struct Surface: CustomStringConvertible {
        /// m² of triangles within 2 cm of the wall…
        var wallArea: Float = 0
        /// …and farther than 3 cm from it: a second copy of the wall.
        var strayArea: Float = 0
        /// Metres between the vertices nearest to and farthest from the camera, along the wall's normal.
        var thickness: Float = 0

        var description: String {
            "wall \(rounded(wallArea)) m², stray \(rounded(strayArea)) m², thickness \(rounded(thickness * 100)) cm"
        }

        private func rounded(_ value: Float) -> Float { (value * 1000).rounded() / 1000 }
    }

    static func measure(_ field: VoxelField) -> Surface {
        let mesh = MarchingCubes.extract(field)
        var surface = Surface()
        let p = mesh.positions
        for t in 0..<mesh.triangleCount {
            let a = p[Int(mesh.indices[t * 3])], b = p[Int(mesh.indices[t * 3 + 1])], c = p[Int(mesh.indices[t * 3 + 2])]
            let area = length(cross(b - a, c - a)) / 2
            let off = abs((a.z + b.z + c.z) / 3 - wall)
            if off <= 0.02 { surface.wallArea += area } else if off > 0.03 { surface.strayArea += area }
        }
        if let lo = p.map(\.z).min(), let hi = p.map(\.z).max() { surface.thickness = hi - lo }
        return surface
    }
}
