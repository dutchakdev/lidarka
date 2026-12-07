import Foundation

/// Rebuilding a Quick LiDAR scan from its raw data (`capture/lidar`) on the CPU: the reprocess path
/// («Обробити знову») and the Linux tests. The live scan fuses on the GPU with the same numbers.
public enum QuickLidarReplay {
    /// The parameters the live session used: its voxel size and box, the pool for this device.
    public static func parameters(for info: LidarSessionInfo, availableMemory: UInt64?) -> FusionParameters {
        var parameters = FusionParameters(
            voxelSize: info.voxelSize, blockCapacity: QuickLidarPolicy.blockCapacity(availableMemory: availableMemory),
            bounds: info.bounds)
        if !(parameters.voxelSize.isFinite && parameters.voxelSize >= 0.002 && parameters.voxelSize <= 0.1) {
            parameters.voxelSize = QuickLidarPolicy.voxelSize(detail: info.detail, distance: nil)
        }
        return parameters
    }

    /// The recorded frames (`LidarFrameRecord.index`) the replay leaves out: those the live fusion
    /// held while the poses settled after a jump. A version 2 capture marks them itself; a version 1
    /// capture predates the marks, so the same gate (`PoseJumpGate`) runs over its recorded poses.
    public static func heldRecords(_ reader: LidarCaptureReader, policy: PoseJumpGate.Policy = .init()) -> Set<Int> {
        if reader.marksHeldFrames {
            return Set(reader.records.filter { $0.skipFusion != nil }.map(\.index))
        }
        var gate = PoseJumpGate(policy: policy)
        var held = Set<Int>()
        for record in reader.records {
            guard let pose = record.cameraToWorld else { continue }
            if !gate.update(pose: pose, timestamp: record.time).fuse { held.insert(record.index) }
        }
        return held
    }

    /// Fuses the recorded depth frames in order, leaving out the held ones (`heldRecords`) unless
    /// `holdAfterJumps` is false. `progress` gets 0…1; `isCancelled` is polled per frame and throws
    /// `CancellationError`.
    public static func fuse(
        _ reader: LidarCaptureReader, parameters: FusionParameters, holdAfterJumps: Bool = true,
        progress: (Double) -> Void = { _ in }, isCancelled: () -> Bool = { false }
    ) throws -> TSDFVolume {
        let volume = TSDFVolume(parameters: parameters)
        let held = holdAfterJumps ? heldRecords(reader) : []
        let total = max(1, reader.records.count)
        var done = 0
        try reader.forEachDepthFrame { record, frame in
            if isCancelled() { throw CancellationError() }
            if !held.contains(record.index) { volume.integrate(frame) }
            done += 1
            progress(Double(done) / Double(total))
        }
        return volume
    }
}
