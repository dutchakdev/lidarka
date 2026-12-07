import CoreImage
import CoreVideo
import Foundation
import FusionCore
import ImageIO
import ScanCore

/// What the S12 HUD shows, published from the fusion queue about ten times a second.
struct QuickLidarStats: Equatable, Sendable {
    /// The median depth at the centre of the frame («1,8 м · добре»).
    var distance: Float?
    /// The point the camera looks at (pose + distance), the centre of «Обмежити»'s box.
    var focus: SIMD3<Float>?
    var tracking: QuickLidarTracking = .normal
    /// Why tracking is limited (ARKit's reason, snake_case), for the flight recorder.
    var trackingReason: String?
    var isMovingTooFast = false
    /// Depth frames fused, frames recorded to `capture/lidar`, keyframes in `capture/images`.
    var fusedFrames = 0
    var recordedFrames = 0
    var keyframes = 0
    /// Blocks in the pool and its capacity (the scene limit).
    var blocks = 0
    var capacity = 0
    /// Blocks a frame wanted but the pool had no room for, since recording started.
    var droppedBlocks = 0
    /// The fused volume's size, metres (block resolution).
    var extent: SIMD3<Float>?
    /// Integration rate over the last second, for the diagnostics.
    var fusionRate: Double = 0
    /// Writing the raw data failed (disk full); fusion goes on, the reprocess will lack frames.
    var recordingFailed = false
    /// Pose jumps between consecutive frames since recording started (`PoseJumpDetector`).
    var poseJumps = 0
    /// Fusion holds after a jump until the poses settle (`PoseJumpGate`): now, how many times since
    /// recording started and for how long in all, seconds.
    var isHoldingAfterJump = false
    var jumpHolds = 0
    var jumpHoldSeconds: Double = 0
    /// Camera frames that reached the pipeline over the last second (ARKit's rate: 60 when it keeps
    /// up), and frames the mailbox dropped since recording started because the fusion queue was
    /// still busy: the flight recorder's measure of what a capture's extra work costs.
    var cameraRate: Double = 0
    var skippedFrames = 0

    var isNearCapacity: Bool {
        droppedBlocks > 0 || QuickLidarPolicy.isNearCapacity(used: blocks, capacity: capacity)
    }
}

/// The fusion side of a Quick LiDAR capture, on one serial queue: frames from the camera (only
/// the newest waits; a slow step drops the ones in between), the Metal volume, the raw data
/// (`capture/lidar`, keyframes in `capture/images`), motion and the HUD numbers. The main actor
/// starts, pauses and finishes it and reads the volume only after `finish()`.
final class QuickLidarPipeline: @unchecked Sendable {
    enum SetupError: Error, Equatable {
        /// No frame has arrived yet, so the depth and image sizes are unknown.
        case noFrames
    }

    let queue = DispatchQueue(label: "Quick LiDAR fusion", qos: .userInitiated)
    private let publish: @Sendable (QuickLidarStats) -> Void
    private let makeEngine: @Sendable (FusionParameters, (width: Int, height: Int)) throws -> MetalFusionEngine

    // The mailbox (any thread).
    private let lock = NSLock()
    private var pending: QuickLidarFrame?
    private var isScheduled = false
    private var arrived = 0
    private var replaced = 0

    // Fusion queue only.
    private enum Phase { case aiming, recording, paused, finished }
    private var phase = Phase.aiming
    private var engine: MetalFusionEngine?
    private var writer: LidarCaptureWriter?
    private var motion = MotionEstimate()
    private var selector = KeyframeSelector()
    private var throttle = DepthRecordingThrottle()
    private var integrationRate = QuickLidarPolicy.maxIntegrationRate
    private var lastIntegration: Double?
    private var lastPublish: Double?
    private var rateWindow: [Double] = []
    private var cameraMark: (time: Double, arrived: Int)?
    private var replacedAtStart = 0
    private var geometry: (depth: (width: Int, height: Int), image: (width: Int, height: Int))?
    private var lastDistance: Float?
    private var extentBlocks: (min: SIMD3<Int32>, max: SIMD3<Int32>)?
    private var extentScanned = 0
    private var stats = QuickLidarStats()
    // Pose jumps hold fusion until the poses settle (docs/dev/quick-lidar.md «Стрибки пози»); the
    // flight recorder logs them at most 3 a second (docs/dev/diagnostics.md).
    private var gate = PoseJumpGate()
    private var recordingStartTime: Double?
    private var jumpLogTimes: [Double] = []
    private var unloggedJumps = 0
    private lazy var imageContext = CIContext(options: [.cacheIntermediates: false])

    init(
        publish: @escaping @Sendable (QuickLidarStats) -> Void,
        makeEngine: @escaping @Sendable (FusionParameters, (width: Int, height: Int)) throws -> MetalFusionEngine = {
            try MetalFusionEngine(parameters: $0, depthSize: $1)
        }
    ) {
        self.publish = publish
        self.makeEngine = makeEngine
    }

    // MARK: Frames (the camera's queue)

    func submit(_ frame: QuickLidarFrame) {
        lock.lock()
        if pending != nil { replaced += 1 }
        arrived += 1
        pending = frame
        let schedule = !isScheduled
        isScheduled = true
        lock.unlock()
        if schedule {
            queue.async { self.drain() }
        }
    }

    private func drain() {
        lock.lock()
        let frame = pending
        pending = nil
        isScheduled = false
        lock.unlock()
        if let frame { process(frame) }
    }

    // MARK: Control (the main actor)

    /// Creates the volume and the raw writer: the voxel size from the detail and the distance the
    /// camera looks at now, the pool from the memory left. Returns the engine for the live mesh.
    func startRecording(
        detail: QuickLidarDetail, availableMemory: UInt64?, bounds: FusionBounds?, captureDirectory: URL
    ) async throws -> MetalFusionEngine {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do {
                    continuation.resume(returning: try self.begin(
                        detail: detail, availableMemory: availableMemory, bounds: bounds, captureDirectory: captureDirectory))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func begin(detail: QuickLidarDetail, availableMemory: UInt64?, bounds: FusionBounds?, captureDirectory: URL) throws -> MetalFusionEngine {
        // One recording per pipeline; a cancel (or a bundle deleted meanwhile) wins over a late start.
        guard phase == .aiming, FileManager.default.fileExists(atPath: captureDirectory.path) else {
            throw CancellationError()
        }
        guard let geometry else { throw SetupError.noFrames }
        let parameters = QuickLidarPolicy.parameters(
            detail: detail, distance: lastDistance, availableMemory: availableMemory, bounds: bounds)
        let engine = try makeEngine(parameters, geometry.depth)
        let info = LidarSessionInfo(
            depthWidth: geometry.depth.width, depthHeight: geometry.depth.height,
            imageWidth: geometry.image.width, imageHeight: geometry.image.height,
            voxelSize: parameters.voxelSize, detail: detail, bounds: bounds)
        writer = try LidarCaptureWriter(captureDirectory: captureDirectory, info: info)
        self.engine = engine
        selector = KeyframeSelector()
        throttle = DepthRecordingThrottle()
        lastIntegration = nil
        extentBlocks = nil
        extentScanned = 0
        stats.fusedFrames = 0
        stats.recordedFrames = 0
        stats.keyframes = 0
        stats.droppedBlocks = 0
        stats.recordingFailed = false
        stats.poseJumps = 0
        stats.isHoldingAfterJump = false
        stats.jumpHolds = 0
        stats.jumpHoldSeconds = 0
        stats.skippedFrames = 0
        replacedAtStart = lock.withLock { replaced }
        gate = PoseJumpGate()
        recordingStartTime = nil
        jumpLogTimes = []
        unloggedJumps = 0
        stats.capacity = parameters.blockCapacity
        phase = .recording
        return engine
    }

    func pause() {
        queue.async {
            guard self.phase == .recording else { return }
            self.phase = .paused
            self.motion.reset()
            self.gate.reset()
        }
    }

    func resume() {
        queue.async {
            guard self.phase == .paused else { return }
            self.phase = .recording
            self.lastIntegration = nil
        }
    }

    /// `.serious` heat: fuse half as often.
    func setHot(_ isHot: Bool) {
        queue.async {
            self.integrationRate = isHot ? QuickLidarPolicy.hotIntegrationRate : QuickLidarPolicy.maxIntegrationRate
        }
    }

    /// «Обмежити»: new frames fuse inside the box only; `session.json` keeps it for the reprocess.
    func setBounds(_ bounds: FusionBounds?) {
        queue.async {
            self.engine?.bounds = bounds
            if let writer = self.writer {
                var info = writer.info
                info.bounds = bounds
                try? writer.update(info)
            }
        }
    }

    /// Stops fusing and recording, waits for the GPU and hands the volume over (nil when recording
    /// never started). The raw files are closed.
    func finish() async -> (engine: MetalFusionEngine, stats: QuickLidarStats)? {
        await withCheckedContinuation { continuation in
            queue.async {
                self.phase = .finished
                self.writer?.close()
                self.writer = nil
                guard let engine = self.engine else {
                    continuation.resume(returning: nil)
                    return
                }
                engine.waitUntilIdle()
                self.stats.blocks = engine.allocatedBlocks
                continuation.resume(returning: (engine, self.stats))
            }
        }
    }

    /// Cancels: closes the files and lets the volume go.
    func cancel() {
        queue.async {
            self.phase = .finished
            self.writer?.close()
            self.writer = nil
            self.engine = nil
        }
    }

    // MARK: Fusion queue

    private func process(_ frame: QuickLidarFrame) {
        let depth = frame.depth
        let time = depth.timestamp
        geometry = (
            depth: (width: depth.width, height: depth.height),
            image: (width: frame.colorIntrinsics.width, height: frame.colorIntrinsics.height))
        let pose = depth.cameraToWorld
        motion.update(pose: pose, timestamp: time)
        let distance = depth.centralMedianDepth()
        lastDistance = distance ?? lastDistance
        stats.distance = distance
        stats.focus = distance.map { pose.position + pose.forward * $0 }
        stats.tracking = frame.tracking
        stats.trackingReason = frame.trackingReason
        stats.isMovingTooFast = QuickLidarFeedback.isMovingTooFast(motion)
        // Every frame is judged, fused or not, so a hold ends on the poses alone.
        var held = false
        if phase == .recording {
            if recordingStartTime == nil { recordingStartTime = time }
            let step = gate.update(pose: pose, timestamp: time, trackingIsNormal: frame.tracking == .normal)
            held = !step.fuse
            stats.poseJumps = gate.jumps
            stats.isHoldingAfterJump = gate.isHolding
            stats.jumpHolds = gate.holds
            stats.jumpHoldSeconds = gate.heldSeconds
            if let jump = step.jump { noteJump(jump, at: time, tracking: frame) }
        }

        if phase == .recording, frame.tracking == .normal, let engine {
            // Frames come at 60 Hz; a small tolerance keeps every second one at 30 Hz.
            if !held, lastIntegration.map({ time - $0 >= 0.9 / integrationRate }) ?? true {
                lastIntegration = time
                let report = engine.integrate(depth)
                stats.fusedFrames += 1
                stats.droppedBlocks += report.droppedBlocks
                rateWindow.append(time)
            }
            record(frame, held: held)
        }
        publishIfDue(time)
    }

    /// Raw data for the reprocess and the export: depth when the camera moved enough, and the
    /// colour image when the frame is a keyframe. A frame fusion held after a pose jump is recorded
    /// marked (the replay leaves it out too) and is never a keyframe: its pose may be off.
    private func record(_ frame: QuickLidarFrame, held: Bool) {
        guard let writer, !stats.recordingFailed else { return }
        let pose = frame.depth.cameraToWorld
        let time = frame.depth.timestamp
        var keyframe: String?
        if let image = frame.image,
           let choice = selector.consider(pose: pose, timestamp: time, motion: motion, trackingIsNormal: frame.tracking == .normal && !held) {
            let name = writer.nextKeyframeName
            if writeKeyframe(image.buffer, to: writer.imagesDirectory.appendingPathComponent(name)) {
                keyframe = name
                // The budget is full: the keyframe this one replaces goes (its picture and a line in frames.jsonl).
                if let dropped = selector.accept(choice, name: name) { try? writer.dropKeyframe(dropped) }
            }
        }
        guard keyframe != nil || throttle.shouldRecord(pose: pose, timestamp: time) else { return }
        do {
            try writer.append(
                frame.depth, colorIntrinsics: frame.colorIntrinsics, keyframeImage: keyframe,
                skipFusion: held ? LidarFrameRecord.heldAfterPoseJump : nil)
            stats.recordedFrames = writer.recorded
            stats.keyframes = writer.keyframes
        } catch {
            stats.recordingFailed = true
            Log.quickLidar.error("ql_raw_write_failed", error: error, ["frames": .int(writer.recorded)])
        }
    }

    /// The camera image as JPEG in the sensor's orientation (the one the intrinsics describe).
    private func writeKeyframe(_ buffer: CVPixelBuffer, to url: URL) -> Bool {
        let image = CIImage(cvPixelBuffer: buffer)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let data = imageContext.jpegRepresentation(
                of: image, colorSpace: space,
                options: [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.85])
        else { return false }
        return (try? data.write(to: url)) != nil
    }

    /// A pose jump: counted always, logged with its numbers at most three times a second.
    private func noteJump(_ jump: PoseJump, at time: Double, tracking frame: QuickLidarFrame) {
        jumpLogTimes.removeAll { time - $0 > 1 }
        guard jumpLogTimes.count < 3 else {
            unloggedJumps += 1
            return
        }
        jumpLogTimes.append(time)
        var fields: Log.Fields = [
            "t": .double(((time - (recordingStartTime ?? time)) * 100).rounded() / 100),
            "translation_m": .double(Double(jump.translation)),
            "rotation_deg": .double(Double(jump.rotation) * 180 / .pi),
            "dt_ms": .double(jump.interval * 1000),
            "tracking": .string(QuickLidarPipeline.trackingName(frame.tracking)),
            "n": .int(stats.poseJumps),
            "holds": .int(stats.jumpHolds),
        ]
        if let reason = frame.trackingReason { fields["reason"] = .string(reason) }
        if unloggedJumps > 0 {
            fields["unlogged"] = .int(unloggedJumps)
            unloggedJumps = 0
        }
        Log.quickLidar.warning(QuickLidarDiagnosticsEvent.poseJump, "", fields)
    }

    nonisolated static func trackingName(_ tracking: QuickLidarTracking) -> String {
        switch tracking {
        case .normal: "normal"
        case .limited: "limited"
        case .notAvailable: "not_available"
        }
    }

    private func publishIfDue(_ time: Double) {
        if let lastPublish, time - lastPublish < QuickLidarPolicy.previewInterval { return }
        lastPublish = time
        rateWindow.removeAll { time - $0 > 1 }
        stats.fusionRate = Double(rateWindow.count)
        let counts = lock.withLock { (arrived: arrived, replaced: replaced) }
        if let mark = cameraMark {
            if time - mark.time >= 1 {
                stats.cameraRate = (Double(counts.arrived - mark.arrived) / (time - mark.time) * 10).rounded() / 10
                cameraMark = (time, counts.arrived)
            }
        } else {
            cameraMark = (time, counts.arrived)
        }
        if phase == .recording || phase == .paused { stats.skippedFrames = counts.replaced - replacedAtStart }
        if let engine {
            stats.blocks = engine.allocatedBlocks
            stats.extent = extent(of: engine)
        }
        publish(stats)
    }

    /// The fused blocks' bounding box, grown with the blocks added since the last call.
    private func extent(of engine: MetalFusionEngine) -> SIMD3<Float>? {
        let coordinates = engine.blocks.coordinates
        if extentScanned < coordinates.count {
            var box = extentBlocks ?? (coordinates[extentScanned], coordinates[extentScanned])
            for c in coordinates[extentScanned...] {
                box.min = pointwiseMin(box.min, c)
                box.max = pointwiseMax(box.max, c)
            }
            extentBlocks = box
            extentScanned = coordinates.count
        }
        guard let box = extentBlocks else { return nil }
        var size = SIMD3<Float>(box.max &- box.min &+ 1) * Float(VoxelBlock.side) * engine.parameters.voxelSize
        if let bounds = engine.bounds {
            size = pointwiseMin(size, bounds.max - bounds.min)
        }
        return size
    }
}
