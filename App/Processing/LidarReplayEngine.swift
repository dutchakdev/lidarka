import Foundation
import FusionCore
import ScanCore

/// «Обробити знову» for a Quick LiDAR scan: the raw depth and poses in `capture/lidar` are fused
/// again on the CPU (FusionCore's reference, no GPU needed, so it also runs in the background and
/// in the Simulator) and written like the live finalize does (`QuickLidarModelWriter`).
struct LidarReplayEngine: ReconstructionEngine {
    /// Memory the process may still use, for the block pool.
    var availableMemory: @Sendable () -> UInt64? = { QuickLidarMemory.available() }

    @MainActor var isSupported: Bool { true }

    func reconstruct(
        _ request: ReconstructionRequest, events: @escaping @Sendable (ReconstructionUpdate) async -> Void
    ) async -> ReconstructionResult {
        guard let capture = request.capture else {
            return .failed(.invalidImages, message: "no capture folder in the request")
        }
        let memory = availableMemory()
        let name = request.name ?? ""
        let work = Task.detached(priority: .userInitiated) { () -> ReconstructionResult in
            let reader: LidarCaptureReader
            do {
                reader = try LidarCaptureReader(captureDirectory: capture)
            } catch {
                return .failed(.invalidImages, message: "capture/lidar: \(error)")
            }
            guard !reader.records.isEmpty else { return .failed(.invalidImages, message: "capture/lidar has no frames") }
            await events(.inputComplete)
            let parameters = QuickLidarReplay.parameters(for: reader.info, availableMemory: memory)
            let fraction = ProgressRelay(events: events)
            do {
                let volume = try QuickLidarReplay.fuse(
                    reader, parameters: parameters, progress: { fraction.report($0 * 0.5) },
                    isCancelled: { Task.isCancelled })
                let report = try QuickLidarModelWriter.write(
                    field: volume.field, capture: capture, detail: reader.info.detail, name: name, to: request.output,
                    progress: { fraction.report(0.5 + $0 * 0.5) }, isCancelled: { Task.isCancelled })
                var fields: Log.Fields = [
                    "frames": .int(reader.records.count), "blocks": .int(volume.blocks.count),
                    "voxel_mm": .double(Double(parameters.voxelSize) * 1000),
                    "extracted_tri": .int(report.geometry.extractedTriangles), "final_tri": .int(report.geometry.finalTriangles),
                    "writer_s": .seconds(report.seconds),
                ]
                for (stage, seconds) in report.stageSeconds { fields["\(stage)_s"] = .seconds(seconds) }
                fields.merge(report.mirrorFields) { current, _ in current }
                fields.merge(report.geometry.extractionFields) { current, _ in current }
                fields.merge(report.textureFields) { current, _ in current }
                // Frames left out as the live fusion left them: held after a pose jump.
                fields["held_frames"] = .int(QuickLidarReplay.heldRecords(reader).count)
                Log.processing.notice("lidar_replay_finalize", "", fields)
                if let accuracy = report.metrics.accuracyMillimetres { await events(.measured(accuracyMillimetres: accuracy)) }
                await fraction.flush()
                return .completed
            } catch is CancellationError {
                return .cancelled
            } catch QuickLidarModelWriter.Failure.nothingFused {
                return .failed(.invalidImages, message: "nothing fused from \(reader.records.count) frames")
            } catch {
                return .failed(.other, message: String(describing: error))
            }
        }
        return await withTaskCancellationHandler {
            await work.value
        } onCancel: {
            work.cancel()
        }
    }
}

/// Progress from synchronous code to the async event stream, a few times a second at most.
private final class ProgressRelay: @unchecked Sendable {
    private let events: @Sendable (ReconstructionUpdate) async -> Void
    private let lock = NSLock()
    private var last: Double = -1

    init(events: @escaping @Sendable (ReconstructionUpdate) async -> Void) {
        self.events = events
    }

    func report(_ fraction: Double) {
        lock.lock()
        defer { lock.unlock() }
        guard fraction - last >= 0.02 || fraction >= 1 else { return }
        last = fraction
        let events = events
        Task { await events(.progress(fraction)) }
    }

    func flush() async {
        await events(.progress(1))
    }
}
