import Foundation
import FusionCore
import ScanCore

/// Quick LiDAR's flight recorder (docs/dev/diagnostics.md): what a capture went through, for a bug
/// report from a device the developer does not have. Events as they happen (recording, «Обмежити»,
/// pauses, the camera, heat, the finalize's stages) and, while recording, one `ql_tick` a second with
/// tracking, rates, the pool, the live mesh, heat and memory; when recording ends, one `ql_summary`.
/// Pose jumps come from the fusion queue (`QuickLidarPipeline`). The model calls in; nothing here
/// changes what the capture does.
@MainActor
final class QuickLidarFlightRecorder {
    private let log = Log.quickLidar
    private let clock = ContinuousClock()
    private var started: ContinuousClock.Instant?
    private var lastTick: ContinuousClock.Instant?
    private var scan: UUID?
    private var detail: QuickLidarDetail = .normal
    private var voxelSize: Float = 0
    private var totals = Totals()
    private var isOpen = false
    private var thermal: CaptureThermalState?
    private var storage: CaptureLimits.Storage?

    /// What `ql_summary` reports.
    private struct Totals {
        var ticks = 0
        var activeTicks = 0
        var fusionSum = 0.0
        var fusionMin = Double.infinity
        var previewSum = 0.0
        var previewMin = Double.infinity
        var blocksMax = 0
        var capacity = 0
        var dropped = 0
        var trianglesMax = 0
        var wantedMax = 0
        var strideMax = 0
        var triangleCapacity = 0
        var previewFullSeconds = 0
        var trackingLimitedSeconds = 0
        var thermalMax = CaptureThermalState.nominal
        var memoryMin: UInt64?
        var jumps = 0
        // Fusion held after pose jumps (`PoseJumpGate`): how often, seconds in all.
        var jumpHolds = 0
        var jumpHoldSeconds = 0.0
        // Recording stopped itself for memory: `warning` (the system's) or `threshold` (ours).
        var memoryStop: String?
        var pauses = 0
        var interruptions = 0
        var limitUsed = false
        var fused = 0
        var frames = 0
        var keyframes = 0
        var cameraSum = 0.0
        var cameraMin = Double.infinity
        var skipped = 0
        // ARKit's classified mesh (spike S-AI-3, internal builds).
        var sceneMesh = false
        var meshAnchorsMax = 0
        var meshFacesMax = 0
    }

    // MARK: Camera and setup

    func opened(detail: QuickLidarDetail) {
        log.info("ql_open", "", ["detail": .string(detail.rawValue)])
    }

    func handedOff(to mode: CaptureMode) {
        log.info("ql_hand_off", "", ["to": .string(mode.rawValue)])
    }

    func detailChanged(_ detail: QuickLidarDetail) {
        log.info("ql_detail", "", ["detail": .string(detail.rawValue)])
    }

    func limitChanged(_ bounds: FusionBounds?, isRecording: Bool) {
        if bounds != nil { totals.limitUsed = true }
        var fields: Log.Fields = ["on": .bool(bounds != nil), "recording": .bool(isRecording)]
        if let bounds { fields["size_m"] = .double(Double(bounds.max.x - bounds.min.x)) }
        log.info("ql_limit", "", fields)
    }

    func limitNeedsSurface() {
        log.info("ql_limit", "no surface in front of the camera", ["on": false, "aim_at_surface": true])
    }

    func noRoom(freeBytes: Int64) {
        log.warning("ql_no_room", "", ["free_mb": .megabytes(freeBytes)])
    }

    func cameraEvent(_ event: QuickLidarSessionEvent, isRecording: Bool) {
        switch event {
        case .interrupted:
            totals.interruptions += 1
            log.warning("ql_camera_interrupted", "", ["recording": .bool(isRecording)])
        case .interruptionEnded:
            log.info("ql_camera_interruption_ended", "", ["recording": .bool(isRecording)])
        case .failed(let message):
            log.error("ql_camera_failed", Log.redact(message), ["recording": .bool(isRecording)])
        }
    }

    func cameraInterrupted(byOtherApp: Bool, bySystemPressure: Bool) {
        totals.interruptions += 1
        log.warning("ql_camera_busy", "", ["other_app": .bool(byOtherApp), "system_pressure": .bool(bySystemPressure)])
    }

    func call() {
        log.info("ql_call")
    }

    func thermalChanged(_ state: CaptureThermalState) {
        guard state != thermal else { return }
        thermal = state
        totals.thermalMax = max(totals.thermalMax, state)
        let fields: Log.Fields = ["thermal": .string(Self.name(state))]
        if state >= .serious { log.warning("ql_thermal", "", fields) } else { log.info("ql_thermal", "", fields) }
    }

    func storageChanged(_ level: CaptureLimits.Storage) {
        guard level != storage else { return }
        let previous = storage
        storage = level
        switch level {
        case .ok: if previous != nil { log.info("ql_storage", "", ["level": "ok"]) }
        case .low(let free): log.warning("ql_storage", "", ["level": "low", "free_mb": .megabytes(free)])
        case .critical(let free): log.error("ql_storage", "", ["level": "critical", "free_mb": .megabytes(free)])
        }
    }

    // MARK: Recording

    /// The volume exists: the session's parameters.
    func recordingStarted(
        scan: UUID, detail: QuickLidarDetail, parameters: FusionParameters, previewCapacity: Int?, limit: Bool,
        availableMemory: UInt64?, distance: Float?, sceneMesh: Bool = false
    ) {
        started = clock.now
        lastTick = nil
        self.scan = scan
        self.detail = detail
        voxelSize = parameters.voxelSize
        totals = Totals()
        totals.limitUsed = limit
        totals.capacity = parameters.blockCapacity
        totals.triangleCapacity = previewCapacity ?? 0
        totals.sceneMesh = sceneMesh
        isOpen = true
        var fields: Log.Fields = [
            "scan": .string(scan.uuidString), "detail": .string(detail.rawValue),
            "voxel_mm": .double(Double(parameters.voxelSize) * 1000), "block_cap": .int(parameters.blockCapacity),
            "pool_mb": .megabytes(parameters.blockCapacity * QuickLidarPolicy.bytesPerBlock), "limit": .bool(limit),
        ]
        if let previewCapacity { fields["tri_cap"] = .int(previewCapacity) }
        if let availableMemory { fields["mem_mb"] = .megabytes(availableMemory) }
        if let distance { fields["dist_m"] = .double(Double(distance)) }
        // ARKit's scene reconstruction runs too (internal switch, spike S-AI-3).
        if sceneMesh { fields["scene_mesh"] = true }
        log.notice("ql_record_start", "", fields)
    }

    func recordingFailed(_ message: String) {
        log.error("ql_record_failed", Log.redact(message))
        finish(outcome: "failed")
    }

    /// Ten times a second from the model's ticker; writes a `ql_tick` once a second.
    func sample(
        _ stats: QuickLidarStats, previewRate: Double, shownTriangles: Int?, triangleCapacity: Int?,
        wantedTriangles: Int? = nil, previewStride: Int? = nil, sceneMesh: QuickLidarSceneMeshCounts? = nil, isPaused: Bool
    ) {
        guard isOpen, let started else { return }
        let now = clock.now
        if let lastTick, lastTick.duration(to: now) < .milliseconds(990) { return }
        lastTick = now
        let memory = QuickLidarMemory.available()
        let thermal = CaptureThermalState(ProcessInfo.processInfo.thermalState)
        var fields: Log.Fields = [
            "t": .double((AppUptime.seconds(started.duration(to: now)) * 10).rounded() / 10),
            "tracking": .string(Self.name(stats.tracking)),
            "fuse_hz": .double(stats.fusionRate), "preview_hz": .double((previewRate * 10).rounded() / 10),
            "blocks": .int(stats.blocks), "block_cap": .int(stats.capacity), "dropped": .int(stats.droppedBlocks),
            "fused": .int(stats.fusedFrames), "frames": .int(stats.recordedFrames), "keyframes": .int(stats.keyframes),
            "jumps": .int(stats.poseJumps), "thermal": .string(Self.name(thermal)),
            "ar_hz": .double(stats.cameraRate), "skipped": .int(stats.skippedFrames),
        ]
        if let reason = stats.trackingReason { fields["reason"] = .string(reason) }
        // Fusion holds after pose jumps: so far, seconds in all, and whether it holds now.
        if stats.jumpHolds > 0 {
            fields["holds"] = .int(stats.jumpHolds)
            fields["hold_s"] = .double((stats.jumpHoldSeconds * 10).rounded() / 10)
        }
        if stats.isHoldingAfterJump { fields["holding"] = true }
        if let sceneMesh {
            fields["mesh_anchors"] = .int(sceneMesh.anchors)
            fields["mesh_retired"] = .int(sceneMesh.retired)
            fields["mesh_faces"] = .int(sceneMesh.faces)
        }
        if let shownTriangles { fields["tri"] = .int(shownTriangles) }
        // Every triangle the volume has: more than shown means the live mesh's buffer is full.
        if let wantedTriangles { fields["tri_wanted"] = .int(wantedTriangles) }
        // The live mesh's cells, voxels a side: coarser once the scene outgrows the buffer.
        if let previewStride { fields["tri_stride"] = .int(previewStride) }
        if let triangleCapacity { fields["tri_cap"] = .int(triangleCapacity) }
        if let memory { fields["mem_mb"] = .megabytes(memory) }
        if let distance = stats.distance { fields["dist_m"] = .double((Double(distance) * 100).rounded() / 100) }
        if isPaused { fields["paused"] = true }
        if stats.recordingFailed { fields["raw_write_failed"] = true }
        log.info(QuickLidarDiagnosticsEvent.tick, "", fields)

        totals.ticks += 1
        if !isPaused {
            totals.activeTicks += 1
            totals.fusionSum += stats.fusionRate
            totals.previewSum += previewRate
            totals.cameraSum += stats.cameraRate
            if totals.activeTicks > 1 {
                // The first second warms up.
                totals.fusionMin = min(totals.fusionMin, stats.fusionRate)
                totals.previewMin = min(totals.previewMin, previewRate)
                totals.cameraMin = min(totals.cameraMin, stats.cameraRate)
            }
            if stats.tracking != .normal { totals.trackingLimitedSeconds += 1 }
        }
        totals.blocksMax = max(totals.blocksMax, stats.blocks)
        totals.capacity = max(totals.capacity, stats.capacity)
        totals.dropped = stats.droppedBlocks
        totals.jumps = stats.poseJumps
        totals.jumpHolds = stats.jumpHolds
        totals.jumpHoldSeconds = stats.jumpHoldSeconds
        totals.fused = stats.fusedFrames
        totals.frames = stats.recordedFrames
        totals.keyframes = stats.keyframes
        totals.skipped = stats.skippedFrames
        if let sceneMesh {
            totals.meshAnchorsMax = max(totals.meshAnchorsMax, sceneMesh.anchors + sceneMesh.retired)
            totals.meshFacesMax = max(totals.meshFacesMax, sceneMesh.faces)
        }
        if let shownTriangles {
            totals.trianglesMax = max(totals.trianglesMax, shownTriangles)
            let leftOut = (wantedTriangles ?? 0) > shownTriangles
            if leftOut || triangleCapacity.map({ $0 > 0 && Double(shownTriangles) >= Double($0) * 0.98 }) == true {
                totals.previewFullSeconds += 1
            }
        }
        if let triangleCapacity { totals.triangleCapacity = triangleCapacity }
        if let wantedTriangles { totals.wantedMax = max(totals.wantedMax, wantedTriangles) }
        if let previewStride { totals.strideMax = max(totals.strideMax, previewStride) }
        totals.thermalMax = max(totals.thermalMax, thermal)
        if let memory { totals.memoryMin = min(totals.memoryMin ?? memory, memory) }
    }

    func sceneLimit(_ stats: QuickLidarStats) {
        log.warning("ql_scene_limit", "", [
            "blocks": .int(stats.blocks), "block_cap": .int(stats.capacity), "dropped": .int(stats.droppedBlocks),
        ])
    }

    func paused(_ reason: CapturePauseReason?) {
        guard isOpen else { return }
        totals.pauses += 1
        log.info("ql_pause", "", ["reason": .string(reason.map { String(describing: $0) } ?? "unknown")])
    }

    func resumed() {
        guard isOpen else { return }
        log.info("ql_resume")
    }

    /// The system warned about memory (`reason` "warning") or the process may allocate less than
    /// `QuickLidarPolicy.memoryStopBytes` ("threshold"): recording stops with what it has, as on
    /// «Стоп» (`stopping`), or, before recording, it is only noted.
    func memoryPressure(reason: String, availableMemory: UInt64?, stats: QuickLidarStats, stopping: Bool) {
        var fields: Log.Fields = [
            "reason": .string(reason), "recording": .bool(stopping),
            "blocks": .int(stats.blocks), "frames": .int(stats.recordedFrames),
        ]
        if let availableMemory { fields["mem_mb"] = .megabytes(availableMemory) }
        guard stopping, isOpen else {
            log.warning("ql_memory_warning", "", fields)
            return
        }
        totals.memoryStop = reason
        log.error("ql_memory_stop", "", fields)
    }

    /// «Стоп» (or a stop forced by the disk, memory or the camera).
    func stopped(_ stats: QuickLidarStats, recordedSeconds: Int) {
        guard isOpen else { return }
        // The last second's jumps and holds, which no tick has written yet.
        totals.jumps = stats.poseJumps
        totals.jumpHolds = stats.jumpHolds
        totals.jumpHoldSeconds = stats.jumpHoldSeconds
        log.notice("ql_stop", "", [
            "seconds": .int(recordedSeconds), "fused": .int(stats.fusedFrames), "frames": .int(stats.recordedFrames),
            "keyframes": .int(stats.keyframes), "blocks": .int(stats.blocks),
        ])
    }

    /// ARKit's classified mesh written at «Стоп» (`capture/lidar/scene-mesh.*`, spike S-AI-3).
    func sceneMeshWritten(_ mesh: ClassifiedSceneMesh, bytes: Int, convertSeconds: Double, writeSeconds: Double) {
        var fields: Log.Fields = [
            "anchors": .int(mesh.anchors.count), "retired": .int(mesh.anchors.filter(\.retired).count),
            "faces": .int(mesh.faceCount), "vertices": .int(mesh.vertexCount),
            "classified": .int(mesh.anchors.filter { !$0.classes.isEmpty }.count),
            "size_mb": .megabytes(bytes), "convert_s": .seconds(convertSeconds), "write_s": .seconds(writeSeconds),
        ]
        if let scan { fields["scan"] = .string(scan.uuidString) }
        log.notice("ql_scene_mesh", "", fields)
    }

    func sceneMeshFailed(_ message: String) {
        var fields: Log.Fields = [:]
        if let scan { fields["scan"] = .string(scan.uuidString) }
        log.error("ql_scene_mesh_failed", Log.redact(message), fields)
    }

    func finalized(_ report: QuickLidarModelWriter.Report, totalSeconds: Double) {
        var fields: Log.Fields = [
            "total_s": .seconds(totalSeconds), "writer_s": .seconds(report.seconds),
            "extracted_tri": .int(report.geometry.extractedTriangles), "removed_components": .int(report.geometry.removedComponents),
            "final_tri": .int(report.geometry.finalTriangles), "simplify_error": .double(Double(report.geometry.simplificationError)),
            "model_tri": .int(report.metrics.triangles ?? 0), "keyframes": .int(report.keyframes),
            "unseen_tri": .int(report.unseenTriangles), "atlas": .int(report.metrics.largestTextureSide ?? 0),
        ]
        if let scan { fields["scan"] = .string(scan.uuidString) }
        for (stage, seconds) in report.stageSeconds { fields["\(stage)_s"] = .seconds(seconds) }
        fields.merge(report.mirrorFields) { current, _ in current }
        fields.merge(report.geometry.extractionFields) { current, _ in current }
        log.notice(QuickLidarDiagnosticsEvent.finalize, "", fields)
        finish(outcome: "saved")
    }

    func finalizeFailed(_ message: String, keptRawData: Bool) {
        log.error("ql_finalize_failed", Log.redact(message), ["kept_raw_data": .bool(keptRawData)])
        finish(outcome: "failed")
    }

    /// X: the capture goes (or the screen closes before recording).
    func discarded(isRecording: Bool) {
        log.notice("ql_discard", "", ["recording": .bool(isRecording)])
        if isRecording { finish(outcome: "discarded") }
    }

    /// Recording ended without a model (the camera failed, nothing was fused).
    func abandoned() {
        finish(outcome: "abandoned")
    }

    /// One `ql_summary` per recording.
    private func finish(outcome: String) {
        guard isOpen else { return }
        isOpen = false
        let t = totals
        var fields: Log.Fields = [
            "outcome": .string(outcome), "detail": .string(detail.rawValue), "voxel_mm": .double(Double(voxelSize) * 1000),
            "seconds": .double(started.map { (AppUptime.seconds($0.duration(to: clock.now)) * 10).rounded() / 10 } ?? 0),
            "fused": .int(t.fused), "frames": .int(t.frames), "keyframes": .int(t.keyframes),
            "blocks_max": .int(t.blocksMax), "block_cap": .int(t.capacity), "dropped": .int(t.dropped),
            "tri_max": .int(t.trianglesMax), "tri_cap": .int(t.triangleCapacity), "preview_full_s": .int(t.previewFullSeconds),
            "tracking_limited_s": .int(t.trackingLimitedSeconds), "jumps": .int(t.jumps), "pauses": .int(t.pauses),
            "interruptions": .int(t.interruptions), "limit": .bool(t.limitUsed), "thermal_max": .string(Self.name(t.thermalMax)),
        ]
        if let scan { fields["scan"] = .string(scan.uuidString) }
        if t.activeTicks > 0 {
            fields["fuse_hz_avg"] = .double((t.fusionSum / Double(t.activeTicks) * 10).rounded() / 10)
            fields["preview_hz_avg"] = .double((t.previewSum / Double(t.activeTicks) * 10).rounded() / 10)
        }
        if t.fusionMin.isFinite { fields["fuse_hz_min"] = .double(t.fusionMin) }
        if t.activeTicks > 0 { fields["ar_hz_avg"] = .double((t.cameraSum / Double(t.activeTicks) * 10).rounded() / 10) }
        if t.cameraMin.isFinite { fields["ar_hz_min"] = .double(t.cameraMin) }
        fields["skipped"] = .int(t.skipped)
        if t.sceneMesh {
            fields["scene_mesh"] = true
            fields["mesh_anchors_max"] = .int(t.meshAnchorsMax)
            fields["mesh_faces_max"] = .int(t.meshFacesMax)
        }
        if t.previewMin.isFinite { fields["preview_hz_min"] = .double((t.previewMin * 10).rounded() / 10) }
        if let memory = t.memoryMin { fields["mem_min_mb"] = .megabytes(memory) }
        if t.wantedMax > 0 { fields["tri_wanted_max"] = .int(t.wantedMax) }
        if t.strideMax > 0 { fields["tri_stride_max"] = .int(t.strideMax) }
        fields["jump_holds"] = .int(t.jumpHolds)
        fields["jump_hold_s"] = .double((t.jumpHoldSeconds * 10).rounded() / 10)
        if let memoryStop = t.memoryStop { fields["memory_stop"] = .string(memoryStop) }
        let problem = outcome == "failed" || t.jumps > 0 || t.previewFullSeconds > 0 || t.dropped > 0 || t.thermalMax >= .serious
            || t.memoryStop != nil
        if problem { log.warning(QuickLidarDiagnosticsEvent.summary, "", fields) } else { log.notice(QuickLidarDiagnosticsEvent.summary, "", fields) }
        DiagnosticsSink.shared.flush()
    }

    // MARK: Names

    static func name(_ tracking: QuickLidarTracking) -> String {
        switch tracking {
        case .normal: "normal"
        case .limited: "limited"
        case .notAvailable: "not_available"
        }
    }

    static func name(_ state: CaptureThermalState) -> String {
        switch state {
        case .nominal: "nominal"
        case .fair: "fair"
        case .serious: "serious"
        case .critical: "critical"
        }
    }
}

extension AppUptime {
    static func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) * 1e-18
    }
}
