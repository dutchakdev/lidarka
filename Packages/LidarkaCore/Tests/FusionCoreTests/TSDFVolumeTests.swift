import Foundation
import Testing
@testable import FusionCore

@Suite("Voxel blocks: keys, allocation, neighbours, capacity")
struct VoxelBlockMapTests {
    @Test func keysRoundTripOverTheWholeRange() {
        for block in [SIMD3<Int32>(0, 0, 0), SIMD3(-1024, -512, -1024), SIMD3(1022, 510, 1022), SIMD3(-1, 7, -300)] {
            #expect(VoxelBlock.isRepresentable(block))
            #expect(VoxelBlock.coordinate(ofKey: VoxelBlock.key(block)) == block)
            #expect(VoxelBlock.key(block) != UInt32.max)
        }
        #expect(!VoxelBlock.isRepresentable(SIMD3(1023, 0, 0)))
        #expect(!VoxelBlock.isRepresentable(SIMD3(0, -513, 0)))
    }

    @Test func coordinateFloorsNegativePoints() {
        #expect(VoxelBlock.coordinate(of: SIMD3(-0.001, 0.079, 0.08), blockSize: 0.08) == SIMD3(-1, 0, 1))
        #expect(VoxelBlock.local(0) == SIMD3(0, 0, 0))
        #expect(VoxelBlock.local(511) == SIMD3(7, 7, 7))
        #expect(VoxelBlock.local(1 + 8 * 2 + 64 * 3) == SIMD3(1, 2, 3))
    }

    static let wallScene = SyntheticScene([.box(min: SIMD3(-2, -2, -1.05), max: SIMD3(2, 2, -1))])

    @Test func allocationCoversTheTruncationBandOnly() {
        let parameters = FusionParameters(voxelSize: 0.01)
        let frame = Self.wallScene.depthFrame(intrinsics: .lidarDepth, cameraToWorld: .identity)
        var map = VoxelBlockMap(capacity: 100_000)
        let allocation = map.allocate(for: frame, parameters: parameters)
        #expect(!allocation.touched.isEmpty)
        #expect(allocation.created == allocation.touched)
        #expect(allocation.dropped == 0)
        // The wall is at z = −1: every block lies within band + block of it.
        let reach = parameters.truncation * 1.25 + parameters.blockSize
        for coordinate in map.coordinates {
            let low = Float(coordinate.z) * parameters.blockSize
            let high = low + parameters.blockSize
            #expect(high >= -1 - reach && low <= -1 + reach)
        }
        // A second identical frame creates nothing new and touches the same blocks.
        let again = map.allocate(for: frame, parameters: parameters)
        #expect(again.created.isEmpty)
        #expect(Set(again.touched) == Set(allocation.touched))
    }

    @Test func neighboursPointBothWays() throws {
        var map = VoxelBlockMap(capacity: 100)
        let parameters = FusionParameters(voxelSize: 0.01)
        _ = map.allocate(for: Self.wallScene.depthFrame(intrinsics: .lidarDepth, cameraToWorld: .identity), parameters: parameters)
        for (index, coordinate) in map.coordinates.enumerated() {
            for bits in 1..<8 {
                let offset = SIMD3<Int32>(Int32(bits & 1), Int32(bits >> 1 & 1), Int32(bits >> 2 & 1))
                #expect(map.neighbour(of: index, offsetBits: bits) == map.index(of: coordinate &+ offset))
            }
        }
    }

    @Test func aFullPoolDropsNewBlocks() {
        var map = VoxelBlockMap(capacity: 10)
        let allocation = map.allocate(for: Self.wallScene.depthFrame(intrinsics: .lidarDepth, cameraToWorld: .identity), parameters: FusionParameters(voxelSize: 0.01))
        #expect(map.count == 10)
        #expect(map.isFull)
        #expect(allocation.created.count == 10)
        #expect(allocation.dropped > 0)
    }

    @Test func boundsKeepAllocationInsideTheBox() {
        let parameters = FusionParameters(voxelSize: 0.01, bounds: FusionBounds(center: SIMD3(0, 0, -1), size: 0.2))
        var map = VoxelBlockMap(capacity: 100_000)
        _ = map.allocate(for: Self.wallScene.depthFrame(intrinsics: .lidarDepth, cameraToWorld: .identity), parameters: parameters)
        let box = map.bounds(blockSize: parameters.blockSize)!
        #expect(box.min.x >= -0.1 - 0.2 && box.max.x <= 0.1 + 0.2)
        #expect(box.min.y >= -0.1 - 0.2 && box.max.y <= 0.1 + 0.2)
    }
}

@Suite("TSDF fusion: the CPU reference")
struct TSDFVolumeTests {
    @Test func aWallBecomesAZeroCrossingAtItsDepth() throws {
        let parameters = FusionParameters(voxelSize: 0.01)
        let volume = TSDFVolume(parameters: parameters)
        let frame = VoxelBlockMapTests.wallScene.depthFrame(intrinsics: .lidarDepth, cameraToWorld: .identity)
        let report = volume.integrate(frame)
        #expect(report.updatedVoxels > 0)
        // Along the optical axis, voxel centres at z = (k + 0.5) cm. The wall is at z = −1 m.
        let front = try #require(volume.voxel(at: SIMD3(0, 0, -99)))  // centre z = −0.985: 1.5 cm in front
        let back = try #require(volume.voxel(at: SIMD3(0, 0, -101)))  // −1.005: 0.5 cm behind
        #expect(front.weight == 1 && back.weight == 1)
        #expect(abs(front.tsdf - 0.015 / parameters.truncation) < 1e-3)
        #expect(abs(back.tsdf + 0.005 / parameters.truncation) < 1e-3)
        // Far in front: clamped to 1. Far behind: never touched.
        let farFront = try #require(volume.voxel(at: SIMD3(0, 0, -90)))
        #expect(farFront.weight == 0 || farFront.tsdf == 1)
        if let farBack = volume.voxel(at: SIMD3(0, 0, -110)) {
            #expect(farBack.weight == 0)
        }
    }

    @Test func updatesAverageByWeightAndStopAtTheMaximum() {
        var parameters = FusionParameters(voxelSize: 0.01)
        parameters.maxWeight = 3
        let volume = TSDFVolume(parameters: parameters)
        let near = SyntheticScene([.box(min: SIMD3(-2, -2, -1.05), max: SIMD3(2, 2, -0.99))])
        let far = VoxelBlockMapTests.wallScene
        volume.integrate(near.depthFrame(intrinsics: .lidarDepth, cameraToWorld: .identity))
        volume.integrate(far.depthFrame(intrinsics: .lidarDepth, cameraToWorld: .identity))
        let voxel = volume.voxel(at: SIMD3(0, 0, -98))!  // centre −0.975
        let expected: Float = (min(1, 0.015 / 0.04) + min(1, 0.025 / 0.04)) / 2
        #expect(abs(voxel.tsdf - expected) < 1e-4)
        #expect(voxel.weight == 2)
        for _ in 0..<5 { volume.integrate(far.depthFrame(intrinsics: .lidarDepth, cameraToWorld: .identity)) }
        #expect(volume.voxel(at: SIMD3(0, 0, -98))!.weight == 3)
    }

    @Test func observationsFadeBehindTheSurface() {
        let parameters = FusionParameters(voxelSize: 0.01, truncationVoxels: 4, behindVoxels: 3)
        #expect(parameters.behind == 0.03)
        #expect(TSDFVolume.backFade(0.02, behind: 0.03, voxelSize: 0.01) == 1)
        #expect(TSDFVolume.backFade(-0.01, behind: 0.03, voxelSize: 0.01) == 1)
        #expect(abs(TSDFVolume.backFade(-0.02, behind: 0.03, voxelSize: 0.01) - 0.5) < 1e-6)
        // The wall at −1 m: 1.5 cm behind fades to 3/4; 3.5 cm behind is past the band.
        let volume = TSDFVolume(parameters: parameters)
        volume.integrate(VoxelBlockMapTests.wallScene.depthFrame(intrinsics: .lidarDepth, cameraToWorld: .identity))
        #expect(abs(volume.voxel(at: SIMD3(0, 0, -102))!.weight - 0.75) < 1e-4)  // centre −1.015
        #expect(abs(volume.voxel(at: SIMD3(0, 0, -102))!.tsdf + 0.015 / 0.04) < 1e-4)
        #expect(volume.voxel(at: SIMD3(0, 0, -104))!.weight == 0)  // −1.035
        // The band never reaches past the truncation.
        #expect(FusionParameters(voxelSize: 0.01, truncationVoxels: 2, behindVoxels: 5).behind == 0.02)
    }

    @Test func lowConfidenceIsIgnoredAndMediumWeighsHalf() {
        let parameters = FusionParameters(voxelSize: 0.01)
        var frame = VoxelBlockMapTests.wallScene.depthFrame(intrinsics: .lidarDepth, cameraToWorld: .identity)
        frame.confidence = [UInt8](repeating: DepthFrame.Confidence.low, count: frame.depth.count)
        let ignored = TSDFVolume(parameters: parameters)
        #expect(ignored.integrate(frame).updatedVoxels == 0)

        frame.confidence = [UInt8](repeating: DepthFrame.Confidence.medium, count: frame.depth.count)
        let medium = TSDFVolume(parameters: parameters)
        medium.integrate(frame)
        #expect(medium.voxel(at: SIMD3(0, 0, -100))!.weight == 0.5)
    }

    @Test func depthOutsideTheRangeIsIgnored() {
        let parameters = FusionParameters(voxelSize: 0.02, maxDepth: 0.9)
        let volume = TSDFVolume(parameters: parameters)
        #expect(volume.integrate(VoxelBlockMapTests.wallScene.depthFrame(intrinsics: .lidarDepth, cameraToWorld: .identity)).touchedBlocks == 0)
    }

    @Test func voxelsOutsideTheBoundsStayEmpty() {
        let parameters = FusionParameters(voxelSize: 0.01, bounds: FusionBounds(min: SIMD3(-0.1, -0.1, -1.2), max: SIMD3(0.1, 0.1, -0.8)))
        let volume = TSDFVolume(parameters: parameters)
        volume.integrate(VoxelBlockMapTests.wallScene.depthFrame(intrinsics: .lidarDepth, cameraToWorld: .identity))
        #expect(volume.voxel(at: SIMD3(0, 0, -99))!.weight == 1)
        for (block, coordinate) in volume.blocks.coordinates.enumerated() {
            for index in 0..<VoxelBlock.voxelCount {
                let global = coordinate &* 8 &+ VoxelBlock.local(index)
                let centre = (SIMD3<Float>(global) + 0.5) * 0.01
                if !parameters.bounds!.contains(centre) {
                    #expect(volume.voxels[block * 512 + index].weight == 0)
                }
            }
        }
    }
}
