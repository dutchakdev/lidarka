import Foundation

/// One voxel: the truncated signed distance (−1…1, in units of the truncation; positive in front of
/// the surface, toward the camera) and the accumulated weight (0 = never observed).
public struct Voxel: Equatable, Sendable {
    public var tsdf: Float
    public var weight: Float

    public init(tsdf: Float = 0, weight: Float = 0) {
        self.tsdf = tsdf
        self.weight = weight
    }
}

/// What integrating one frame did.
public struct IntegrationReport: Equatable, Sendable {
    public var touchedBlocks = 0
    public var createdBlocks = 0
    public var droppedBlocks = 0
    public var updatedVoxels = 0

    public init() {}
}

/// The CPU reference of Quick LiDAR's TSDF fusion with voxel hashing. Small and plain on purpose: it
/// is the oracle the Metal kernels are tested against (AppTests), and it rebuilds a scan from raw
/// data where Metal is missing (Linux tests).
///
/// Per frame: `VoxelBlockMap.allocate` finds the blocks the truncation band touches; then every voxel
/// of those blocks is projected into the depth map (nearest pixel, `floor(x + 0.5)`), and
///
///     sdf    = depth(pixel) − z(voxel)            projective, along the view direction
///     skip     when sdf ≤ −behind                (hidden behind the surface)
///     tsdf   = min(1, sdf / truncation)
///     w      = (1 for high confidence, else mediumConfidenceWeight) · backFade(sdf)
///     value' = (value · W + tsdf · w) / (W + w),  W' = min(W + w, maxWeight)
///
/// `backFade` is 1 down to one voxel behind the surface and falls linearly to 0 at `behind`.
public final class TSDFVolume: @unchecked Sendable {
    public let parameters: FusionParameters
    public private(set) var blocks: VoxelBlockMap
    /// `VoxelBlock.voxelCount` voxels per allocated block, in pool order.
    public private(set) var voxels: [Voxel] = []

    public init(parameters: FusionParameters) {
        self.parameters = parameters
        blocks = VoxelBlockMap(capacity: parameters.blockCapacity)
    }

    @discardableResult
    public func integrate(_ frame: DepthFrame) -> IntegrationReport {
        let allocation = blocks.allocate(for: frame, parameters: parameters)
        voxels.append(contentsOf: repeatElement(Voxel(), count: allocation.created.count * VoxelBlock.voxelCount))
        var report = IntegrationReport()
        report.touchedBlocks = allocation.touched.count
        report.createdBlocks = allocation.created.count
        report.droppedBlocks = allocation.dropped
        report.updatedVoxels = integrate(frame, blocks: allocation.touched)
        return report
    }

    /// Updates the voxels of the given blocks from one frame; returns how many changed.
    @discardableResult
    public func integrate(_ frame: DepthFrame, blocks list: [Int32]) -> Int {
        let worldToCamera = frame.cameraToWorld.inverse
        var updated = 0
        for block in list {
            let origin = blocks.coordinates[Int(block)] &* Int32(VoxelBlock.side)
            let base = Int(block) * VoxelBlock.voxelCount
            for index in 0..<VoxelBlock.voxelCount {
                let global = origin &+ VoxelBlock.local(index)
                if let value = Self.update(voxels[base + index], at: global, frame: frame, worldToCamera: worldToCamera, parameters: parameters) {
                    voxels[base + index] = value
                    updated += 1
                }
            }
        }
        return updated
    }

    /// The voxel update shared by the reference and (line by line) the Metal kernel. nil: unchanged.
    @inline(__always)
    public static func update(
        _ voxel: Voxel, at global: SIMD3<Int32>, frame: DepthFrame, worldToCamera: RigidTransform,
        parameters: FusionParameters
    ) -> Voxel? {
        let centre = (SIMD3<Float>(global) + 0.5) * parameters.voxelSize
        if let bounds = parameters.bounds, !bounds.contains(centre) { return nil }
        guard let projection = frame.intrinsics.project(worldToCamera.apply(centre)) else { return nil }
        let pixel = nearestPixel(projection.pixel)
        guard frame.intrinsics.contains(pixel),
              let sample = frame.measurement(at: pixel.y * frame.width + pixel.x, parameters: parameters)
        else { return nil }
        let sdf = sample.depth - projection.depth
        let behind = parameters.behind
        guard sdf > -behind else { return nil }
        let tsdf = min(1, sdf / parameters.truncation)
        let w = sample.weight * backFade(sdf, behind: behind, voxelSize: parameters.voxelSize)
        let weight = voxel.weight + w
        return Voxel(
            tsdf: (voxel.tsdf * voxel.weight + tsdf * w) / weight,
            weight: min(weight, parameters.maxWeight))
    }

    /// The weight factor behind the surface: 1 down to one voxel behind, then linear to 0 at `behind`.
    @inline(__always)
    public static func backFade(_ sdf: Float, behind: Float, voxelSize: Float) -> Float {
        guard sdf < -voxelSize, behind > voxelSize else { return 1 }
        return (behind + sdf) / (behind - voxelSize)
    }

    /// The voxel at a global voxel coordinate, or nil where no block is allocated.
    public func voxel(at global: SIMD3<Int32>) -> Voxel? {
        let side = Int32(VoxelBlock.side)
        let block = SIMD3<Int32>(floorDiv(global.x, side), floorDiv(global.y, side), floorDiv(global.z, side))
        guard let index = blocks.index(of: block) else { return nil }
        let local = global &- block &* side
        return voxels[index * VoxelBlock.voxelCount + Int(local.x + 8 * local.y + 64 * local.z)]
    }

    /// The source for marching cubes.
    public var field: VoxelField {
        VoxelField(blocks: blocks, voxelSize: parameters.voxelSize) { [voxels] index in voxels[index] }
    }
}

@inline(__always)
func floorDiv(_ value: Int32, _ divisor: Int32) -> Int32 {
    let quotient = value / divisor
    return (value % divisor != 0 && (value < 0) != (divisor < 0)) ? quotient - 1 : quotient
}

/// Read access to fused voxels for marching cubes: the block map and a voxel reader by flat index
/// (`block · 512 + local`). The CPU volume and the Metal pool (half precision, shared memory) both
/// provide one, so the final mesh comes from the same extraction code.
public struct VoxelField: @unchecked Sendable {
    public let blocks: VoxelBlockMap
    public let voxelSize: Float
    public let voxel: (Int) -> Voxel

    public init(blocks: VoxelBlockMap, voxelSize: Float, voxel: @escaping (Int) -> Voxel) {
        self.blocks = blocks
        self.voxelSize = voxelSize
        self.voxel = voxel
    }
}
