import CoreGraphics
import Foundation
import FusionCore
import MeshCore
import Testing
@testable import LidarkaAI

/// Spike S-AI-3 with the real model: the synthetic room rendered as keyframe pictures, Vision's person
/// segmentation on them, then the space cleanup on the fused scan with Vision's masks. Prints the
/// numbers for the spike's document (`swift test` on the build Mac). In the Simulator Vision's models
/// do not run: there it stops at Vision's error.
@Suite("Vision → the space cleanup on the synthetic room")
struct SpaceCleanupVisionTests {
    static let picture = CameraIntrinsics.wideColor.scaled(toWidth: 640, height: 480)
    static let maskCamera = CameraIntrinsics.wideColor.scaled(toWidth: 256, height: 192)

    static var isSimulator: Bool {
        #if targetEnvironment(simulator)
        true
        #else
        false
        #endif
    }

    static func percent(_ value: Float) -> String { String(format: "%.1f %%", value * 100) }
    static func milliseconds(_ value: Double) -> String { String(format: "%.0f ms", value * 1000) }

    @Test func visionFindsThePersonAndTheCleanupTakesOnlyThem() throws {
        let room = SyntheticRoom()
        let poses = SyntheticRoom.walk(count: 16)
        let segmenter = PersonSegmenter()
        var masks: [ObjectMask] = []
        var ious: [Float] = [], falsePixels = 0, emptyFrames = 0, found = 0
        var turn = 0.0, people = 0.0
        for pose in poses {
            let image = try #require(KeyframePictures.cgImage(room.colorImage(intrinsics: Self.picture, cameraToWorld: pose)))
            let orientation = KeyframeOrientation(cameraToWorld: pose) ?? .up
            let segmentation: PersonSegmenter.Segmentation
            do {
                segmentation = try segmenter.segment(image, orientation: orientation, maskWidth: 256, maskHeight: 192)
            } catch {
                #if targetEnvironment(simulator)
                // Vision's person segmentation does not run in the Simulator («E5RT is not supported»,
                // S-AI-2); `swift test` on the Mac and the devices run it.
                return
                #else
                Issue.record("Vision failed: \(error)")
                return
                #endif
            }
            turn += segmentation.turnSeconds
            people += segmentation.peopleSeconds
            masks.append(segmentation.mask)
            let truth = room.personMask(intrinsics: Self.maskCamera, cameraToWorld: pose).people!.map { $0 >= 128 }
            let seen = segmentation.mask.people!.map { $0 >= 128 }
            if truth.contains(true) {
                var both = 0, either = 0
                for (a, b) in zip(truth, seen) {
                    if a && b { both += 1 }
                    if a || b { either += 1 }
                }
                ious.append(Float(both) / Float(max(1, either)))
                if seen.contains(true) { found += 1 }
            } else {
                emptyFrames += 1
                falsePixels += seen.filter { $0 }.count
            }
        }
        let meanIoU = ious.isEmpty ? 0 : ious.reduce(0, +) / Float(ious.count)
        var lines = [
            "S-AI-3 Vision (\(Self.isSimulator ? "Simulator" : "Mac")), \(poses.count) keyframes 640×480 of the room, \(segmenter.options.name):",
            "  person in \(ious.count) keyframes: found in \(found), IoU mean \(Self.percent(meanIoU)), min \(Self.percent(ious.min() ?? 0)); \(emptyFrames) without: \(falsePixels) false pixels of 256×192; turn \(Self.milliseconds(turn / Double(poses.count))), people \(Self.milliseconds(people / Double(poses.count))) per frame",
        ]

        // The cleanup with Vision's masks on the room fused at 2 cm, as the Linux tests do.
        let scan = room.scan(poses: poses, voxelSize: 0.02, triangles: 40_000)
        let views = poses.enumerated().map { index, pose in
            ObjectCleanupView(cameraToWorld: pose, intrinsics: .wideColor, mask: masks[index], depth: scan.depth[index])
        }
        for labelled in [true, false] {
            let result = SpaceCleanup.clean(scan.mesh, views: views, sceneMesh: labelled ? room.classifiedMesh() : nil)
            let truth = SpaceCleanupTruth.measure(room: room, scan: scan, result: result)
            lines.append("  cleanup, \(labelled ? "ARKit labels" : "no labels") (\(String(format: "%.2f s", result.report.totalSeconds))): person −\(Self.percent(truth.removedShare([.person]))), furniture −\(Self.percent(truth.removedShare(SpaceCleanupTruth.furniture))), structure −\(Self.percent(truth.removedShare(SpaceCleanupTruth.structure))), debris −\(Self.percent(truth.removedShare([.floater]))); RMS \(String(format: "%.1f → %.1f mm", truth.rmsBefore * 1000, truth.rmsAfter * 1000)); holes \(truth.holesFilled.filter { $0 }.count)/\(truth.holesFilled.count)")
            #expect(truth.removedShare(SpaceCleanupTruth.furniture) <= 0.01)
            #expect(truth.removedShare(SpaceCleanupTruth.structure) <= 0.005)
        }
        print(lines.joined(separator: "\n"))
    }
}
