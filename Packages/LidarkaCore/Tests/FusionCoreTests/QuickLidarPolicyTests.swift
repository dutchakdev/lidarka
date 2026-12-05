import Foundation
import Testing
@testable import FusionCore

@Suite("Quick LiDAR policy: voxels, memory, distance hint")
struct QuickLidarPolicyTests {
    @Test func voxelsAreFinerNearAndInHighDetail() {
        #expect(QuickLidarPolicy.voxelSize(detail: .normal, distance: 0.6) == 0.01)
        #expect(QuickLidarPolicy.voxelSize(detail: .normal, distance: 1.5) == 0.015)
        #expect(QuickLidarPolicy.voxelSize(detail: .normal, distance: 3.5) == 0.02)
        #expect(QuickLidarPolicy.voxelSize(detail: .normal, distance: nil) == 0.015)
        #expect(QuickLidarPolicy.voxelSize(detail: .high, distance: 0.6) == 0.005)
        #expect(QuickLidarPolicy.voxelSize(detail: .high, distance: 1.5) == 0.0075)
        #expect(QuickLidarPolicy.voxelSize(detail: .high, distance: 9) == 0.01)
        for detail in QuickLidarDetail.allCases {
            #expect(QuickLidarPolicy.targetTriangles(detail) >= 150_000)
            #expect([2048, 4096].contains(QuickLidarPolicy.atlasSize(detail)))
        }
    }

    @Test func theBlockPoolFitsTheMemoryLeft() {
        // A 6 GB phone with ~1.4 GB left: a quarter of it.
        let capacity = QuickLidarPolicy.blockCapacity(availableMemory: 1_400_000_000)
        #expect(capacity * QuickLidarPolicy.bytesPerBlock <= 350_000_000)
        #expect(capacity * QuickLidarPolicy.bytesPerBlock >= 340_000_000)
        // Never more than 384 MB, never less than 8 192 blocks.
        #expect(QuickLidarPolicy.blockCapacity(availableMemory: 8_000_000_000) * QuickLidarPolicy.bytesPerBlock <= 384 * 1_048_576)
        #expect(QuickLidarPolicy.blockCapacity(availableMemory: 10_000_000) == 8_192)
        #expect(QuickLidarPolicy.blockCapacity(availableMemory: nil) > 8_192)
        #expect(QuickLidarPolicy.isNearCapacity(used: 95, capacity: 100))
        #expect(!QuickLidarPolicy.isNearCapacity(used: 94, capacity: 100))
        #expect(!QuickLidarPolicy.isNearCapacity(used: 0, capacity: 0))
    }

    @Test func parametersCarryTheBox() {
        let box = FusionBounds(center: SIMD3(0, 1, -1), size: QuickLidarPolicy.limitBoxSize)
        let parameters = QuickLidarPolicy.parameters(detail: .high, distance: 0.8, availableMemory: 2_000_000_000, bounds: box)
        #expect(parameters.voxelSize == 0.005)
        #expect(parameters.bounds == box)
        #expect(parameters.behind < parameters.truncation)
    }

    @Test func theDistanceHintFollowsTheLidarRange() {
        #expect(DistanceHint(distance: 0.2) == .tooClose(0.2))
        #expect(DistanceHint(distance: 1.8) == .good(1.8))
        #expect(DistanceHint(distance: 1.8).isGood)
        #expect(DistanceHint(distance: 4) == .tooFar(4))
        #expect(DistanceHint(distance: nil) == .unknown)
        #expect(DistanceHint(distance: .nan) == .unknown)
        #expect(DistanceHint(distance: 0) == .unknown)
        #expect(DistanceHint(distance: 3).distance == 3)
        #expect(DistanceHint.unknown.distance == nil)
    }

    @Test func centralDepthIsTheMedianOfValidPixels() {
        let wall = SyntheticScene([.box(min: SIMD3(-2, -2, -1.6), max: SIMD3(2, 2, -1.5))])
        let frame = wall.depthFrame(intrinsics: .lidarDepth, cameraToWorld: .identity)
        let median = frame.centralMedianDepth()
        #expect(median != nil && abs(median! - 1.5) < 0.01)
        let empty = SyntheticScene([]).depthFrame(intrinsics: .lidarDepth, cameraToWorld: .identity)
        #expect(empty.centralMedianDepth() == nil)
    }
}
