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

    /// Fuses every recorded depth frame in order. `progress` gets 0…1; `isCancelled` is polled per
    /// frame and throws `CancellationError`.
    public static func fuse(
        _ reader: LidarCaptureReader, parameters: FusionParameters,
        progress: (Double) -> Void = { _ in }, isCancelled: () -> Bool = { false }
    ) throws -> TSDFVolume {
        let volume = TSDFVolume(parameters: parameters)
        let total = max(1, reader.records.count)
        var done = 0
        try reader.forEachDepthFrame { _, frame in
            if isCancelled() { throw CancellationError() }
            volume.integrate(frame)
            done += 1
            progress(Double(done) / Double(total))
        }
        return volume
    }
}
