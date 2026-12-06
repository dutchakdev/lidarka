import Dispatch
import Foundation
import FusionCore

/// FusionCore's CPU TSDF (`TSDFVolume`) with two additions for the evaluation: a frame can weigh
/// differently (refined keyframes next to raw LiDAR frames), and a frame's blocks update on all cores.
/// The voxel update is `TSDFVolume.update` itself, so with the default weight a frame gives exactly the
/// reference's voxels (LidarkaMLEvalTests).
public final class EvalVolume: @unchecked Sendable {
    public let parameters: FusionParameters
    public private(set) var blocks: VoxelBlockMap
    public private(set) var voxels: [Voxel] = []
    public private(set) var droppedBlocks = 0

    public init(parameters: FusionParameters) {
        self.parameters = parameters
        blocks = VoxelBlockMap(capacity: parameters.blockCapacity)
    }

    /// Integrates one frame. With `weight`, every pixel the frame measures counts `weight` (its
    /// confidence is ignored); without, high-confidence pixels count 1 and medium ones
    /// `parameters.mediumConfidenceWeight`, as in the app.
    public func integrate(_ frame: DepthFrame, weight: Float? = nil) {
        var frame = frame
        var parameters = self.parameters
        if let weight {
            // Every pixel is "medium" and medium weighs `weight`: the update's own weighting does the rest.
            frame.confidence = [UInt8](repeating: DepthFrame.Confidence.medium, count: frame.depth.count)
            parameters.mediumConfidenceWeight = weight
        }
        let allocation = blocks.allocate(for: frame, parameters: parameters)
        droppedBlocks += allocation.dropped
        voxels.append(contentsOf: repeatElement(Voxel(), count: allocation.created.count * VoxelBlock.voxelCount))
        let list = allocation.touched
        guard !list.isEmpty else { return }
        let worldToCamera = frame.cameraToWorld.inverse
        let coordinates = blocks.coordinates
        let chunk = 16
        let chunks = (list.count + chunk - 1) / chunk
        let (input, settings) = (frame, parameters)
        voxels.withUnsafeMutableBufferPointer { buffer in
            // Chunks own disjoint blocks, so their voxels never overlap.
            let pool = SharedBuffer(buffer)
            DispatchQueue.concurrentPerform(iterations: chunks) { c in
                for position in (c * chunk)..<min(list.count, (c + 1) * chunk) {
                    let block = Int(list[position])
                    let origin = coordinates[block] &* Int32(VoxelBlock.side)
                    let base = block * VoxelBlock.voxelCount
                    for index in 0..<VoxelBlock.voxelCount {
                        let global = origin &+ VoxelBlock.local(index)
                        if let value = TSDFVolume.update(pool[base + index], at: global, frame: input, worldToCamera: worldToCamera, parameters: settings) {
                            pool[base + index] = value
                        }
                    }
                }
            }
        }
    }

    public var field: VoxelField {
        VoxelField(blocks: blocks, voxelSize: parameters.voxelSize) { [voxels] index in voxels[index] }
    }
}

/// A buffer written from several threads at indices that never collide (the caller guarantees it).
struct SharedBuffer<Element>: @unchecked Sendable {
    let base: UnsafeMutablePointer<Element>

    init(_ buffer: UnsafeMutableBufferPointer<Element>) {
        base = buffer.baseAddress!
    }

    subscript(index: Int) -> Element {
        get { base[index] }
        nonmutating set { base[index] = newValue }
    }
}
