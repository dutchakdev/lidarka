import Foundation
import FusionCore
import Observation
import ScanCore
import SwiftUI

/// S12 · Quick LiDAR: the state machine behind the screen. The camera (`QuickLidarSessionDriving`)
/// feeds the fusion queue (`QuickLidarPipeline`); this model creates the bundle on «Запис», runs
/// the live mesh and the timer, handles heat, calls, the disk and the camera going away (S29), and
/// on «Стоп» writes the textured model into the bundle and closes with the scan's id (→ viewer).
///
/// `starting → ready → recording ⇄ (paused) → finalizing → closed`, or `failed` on the way.
@MainActor
@Observable
final class QuickLidarModel {
    enum Step: Equatable {
        /// The camera warms up; no depth frame yet.
        case starting
        /// Aiming: the distance chip, the detail switch, the shutter starts recording.
        case ready
        case recording
        /// «Стоп»: the final mesh, the texture, the file (`finalizeProgress`).
        case finalizing
        case failed(QuickLidarFailure)
        case closed
    }

    enum QuickLidarFailure: Equatable {
        /// Less free space than `CaptureLimits.storageStopBytes`: recording does not start.
        case noRoom(freeBytes: Int64)
        /// The camera or the GPU could not run, before anything was recorded.
        case camera(String)
        /// The model could not be made; the raw data is saved and «Обробити знову» rebuilds it.
        case finalize(String)
    }

    /// The one chip under the HUD rows, most important first.
    enum Issue: Equatable, CaseIterable {
        /// Tracking is limited (fast motion, relocalizing after an interruption): nothing fuses.
        case trackingLost
        /// ARKit's pose jumped: fusion holds until the poses settle («Стрибки пози»).
        case holdStill
        /// The block pool is (nearly) full: new surface no longer fuses.
        case sceneLimit
        case movingTooFast
        /// «Обмежити» with no surface in front of the camera.
        case aimAtSurface
    }

    let libraryRoot: URL
    let modes: [CaptureMode]
    let device: CaptureDevice

    private(set) var step: Step = .starting
    private(set) var detail: QuickLidarDetail
    /// «Обмежити»'s box (2 m around the point the camera looked at), or nil.
    private(set) var limit: FusionBounds?
    private(set) var stats = QuickLidarStats()
    /// Recording time without pauses («● 0:32»).
    private(set) var elapsedSeconds = 0
    private(set) var finalizeProgress: Double = 0
    private(set) var pauses = CapturePauses()
    /// `.serious` heat, not dismissed: rates are halved and the banner says so.
    private(set) var showsThermalBanner = false
    private(set) var lowBatteryPercent: Int?
    private(set) var storage: CaptureLimits.Storage = .ok
    private(set) var bundle: ScanBundle?
    private(set) var manifest: ScanManifest?
    /// The live mesh, from the moment recording starts.
    private(set) var preview: QuickLidarPreview?
    private(set) var showsTips = false
    private(set) var haptic: CaptureHapticEvent?
    /// The bundle could not be written, the model could not be made: for the logs.
    private(set) var problem: String?
    /// Live-mesh extractions per second over the last second (internal diagnostics; S2: ≥ 10 Hz).
    private(set) var previewRate: Double = 0

    /// What the last finalize in this process took (internal diagnostics; S2: ≤ 5 s for 1 m).
    struct FinalizeSummary: Equatable, Sendable {
        var seconds: Double
        var triangles: Int
        var keyframes: Int
        var blocks: Int
    }

    static var lastFinalize: FinalizeSummary?

    private let session: any QuickLidarSessionDriving
    @ObservationIgnored private var pipeline: QuickLidarPipeline!
    private let now: () -> Date
    private let uptime: () -> Duration
    private let freeBytes: () -> Int64?
    private let availableMemory: () -> UInt64?
    private let makePreview: @MainActor (MetalFusionEngine) -> QuickLidarPreview?
    private let announce: @MainActor (String, Bool) -> Void
    private let onHandOff: (CaptureMode) -> Void
    private let onClose: (UUID?) -> Void

    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var recorded: Duration = .zero
    @ObservationIgnored private var segmentStart: Duration?
    @ObservationIgnored private var engine: MetalFusionEngine?
    @ObservationIgnored private var isSessionPaused = false
    @ObservationIgnored private var isActive = true
    @ObservationIgnored private var callSeen = false
    @ObservationIgnored private var thermalState = CaptureThermalState.nominal
    @ObservationIgnored private var thermalBannerDismissed = false
    @ObservationIgnored private var aimAtSurfaceUntil: Duration?
    @ObservationIgnored private var hapticCount = 0
    @ObservationIgnored private var lastIssue: Issue?
    @ObservationIgnored private var rateMark: (time: Duration, updates: Int)?
    /// ARKit's classified mesh taken at «Стоп» (internal builds, spike S-AI-3), written by the finalize.
    @ObservationIgnored private var sceneMesh: QuickLidarSceneMeshSnapshot?
    /// The flight recorder (docs/dev/diagnostics.md).
    @ObservationIgnored private let flight = QuickLidarFlightRecorder()

    init(
        libraryRoot: URL,
        modes: [CaptureMode],
        device: CaptureDevice,
        detail: QuickLidarDetail = .normal,
        session: any QuickLidarSessionDriving,
        now: @escaping () -> Date = Date.init,
        uptime: @escaping () -> Duration = QuickLidarModel.monotonicUptime(),
        freeBytes: @escaping () -> Int64? = { nil },
        availableMemory: @escaping () -> UInt64? = { QuickLidarMemory.available() },
        makePreview: @escaping @MainActor (MetalFusionEngine) -> QuickLidarPreview? = { try? QuickLidarPreview(engine: $0) },
        makeEngine: @escaping @Sendable (FusionParameters, (width: Int, height: Int)) throws -> MetalFusionEngine = {
            try MetalFusionEngine(parameters: $0, depthSize: $1)
        },
        announce: @escaping @MainActor (String, Bool) -> Void = { _, _ in },
        onHandOff: @escaping (CaptureMode) -> Void = { _ in },
        onClose: @escaping (UUID?) -> Void
    ) {
        self.libraryRoot = libraryRoot
        self.modes = modes
        self.device = device
        self.detail = detail
        self.session = session
        self.now = now
        self.uptime = uptime
        self.freeBytes = freeBytes
        self.availableMemory = availableMemory
        self.makePreview = makePreview
        self.announce = announce
        self.onHandOff = onHandOff
        self.onClose = onClose
        pipeline = QuickLidarPipeline(
            publish: { [weak self] stats in
                guard let self else { return }
                Task { @MainActor in self.apply(stats) }
            },
            makeEngine: makeEngine)
    }

    /// Time since an arbitrary start that never jumps (`ContinuousClock`).
    nonisolated static func monotonicUptime() -> () -> Duration {
        let clock = ContinuousClock()
        let origin = clock.now
        return { origin.duration(to: clock.now) }
    }

    // MARK: - Derived state

    var mode: CaptureMode { .quickLidar }

    /// The camera is on screen: everything but the failure screens and the end.
    var showsCamera: Bool {
        switch step {
        case .starting, .ready, .recording, .finalizing: pauseScreen == nil
        case .failed, .closed: false
        }
    }

    /// The pause or interruption screen over the camera, if any.
    var pauseScreen: CapturePauseReason? {
        step == .recording ? pauses.screen : nil
    }

    var isRecording: Bool { step == .recording }

    /// The detail is chosen before recording: it sets the voxel size of the volume.
    var canChangeDetail: Bool { step == .ready }

    var distanceHint: DistanceHint { DistanceHint(distance: stats.distance) }

    /// The chip under the HUD rows, if any.
    var issue: Issue? {
        guard step == .ready || step == .recording, !isSessionPaused else { return nil }
        if let until = aimAtSurfaceUntil, uptime() < until { return .aimAtSurface }
        if stats.tracking != .normal { return .trackingLost }
        if step == .recording, stats.isHoldingAfterJump { return .holdStill }
        if step == .recording, stats.isNearCapacity { return .sceneLimit }
        if stats.isMovingTooFast { return .movingTooFast }
        return nil
    }

    /// Something would be lost by closing: ask first.
    var needsCancelConfirmation: Bool {
        step == .recording && stats.recordedFrames > 0
    }

    func cameraView() -> AnyView {
        session.cameraView(preview: preview)
    }

    // MARK: - Start

    /// Starts the camera. The bundle waits for «Запис».
    func start() {
        guard step == .starting else { return }
        flight.opened(detail: detail)
        // The kernels compile while the user aims, not at «Запис».
        FusionKernels.warmUp()
        let pipeline = pipeline!
        session.start(
            frames: { frame in pipeline.submit(frame) },
            events: { [weak self] event in self?.handle(event) })
        startTicker()
    }

    /// Returns once the fusion queue has handled every frame submitted so far (the tests feed
    /// frames faster than real time; the newest-wins mailbox would drop the ones in between).
    func settle() async {
        let queue = pipeline.queue
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async { continuation.resume() }
        }
    }

    /// The screen went away.
    func tearDown() {
        ticker?.cancel()
        ticker = nil
    }

    // MARK: - Camera events

    func handle(_ event: QuickLidarSessionEvent) {
        flight.cameraEvent(event, isRecording: step == .recording)
        switch event {
        case .interrupted:
            // The app's own interruptions (background, a call) come through the scene phase and
            // CallKit; this is the camera itself going away.
            if step == .recording { pauses.insert(.cameraBusy) }
            reconcile()
        case .interruptionEnded:
            pauses.cameraBecameAvailable(isCapturing: step == .recording)
            reconcile()
        case .failed(let message):
            problem = message
            switch step {
            case .recording where stats.recordedFrames > 0:
                stop()
            case .starting, .ready, .recording:
                abandonRecording()
                session.stop()
                step = .failed(.camera(message))
            default:
                break
            }
        }
    }

    private func apply(_ newStats: QuickLidarStats) {
        let wasNear = stats.isNearCapacity
        stats = newStats
        if step == .starting { step = .ready }
        if step == .recording, !wasNear, newStats.isNearCapacity {
            flight.sceneLimit(newStats)
            emit(.warning)
            announce(String(localized: CaptureL10n.issueSceneLimit), true)
        }
        if case .critical = storage, step == .recording {
            // Out of space while recording: stop safely with what was captured.
            stop()
        }
    }

    // MARK: - Actions

    /// S06 switcher (also the swipe): before recording only. The camera stops and the screen
    /// opens the other mode's capture.
    func selectMode(_ newMode: CaptureMode) {
        guard step == .ready || step == .starting, newMode != .quickLidar, modes.contains(newMode) else { return }
        emit(.selection)
        flight.handedOff(to: newMode)
        session.stop()
        pipeline.cancel()
        closeStep()
        onHandOff(newMode)
    }

    func setDetail(_ newDetail: QuickLidarDetail) {
        guard canChangeDetail, newDetail != detail else { return }
        detail = newDetail
        flight.detailChanged(newDetail)
        emit(.selection)
    }

    /// «Обмежити»: a 2 m box around the surface in front of the camera; again to lift it.
    func toggleLimit() {
        guard step == .ready || step == .recording else { return }
        if limit != nil {
            limit = nil
        } else if let focus = stats.focus {
            limit = FusionBounds(center: focus, size: QuickLidarPolicy.limitBoxSize)
        } else {
            aimAtSurfaceUntil = uptime() + .seconds(3)
            flight.limitNeedsSurface()
            emit(.warning)
            return
        }
        aimAtSurfaceUntil = nil
        flight.limitChanged(limit, isRecording: step == .recording)
        pipeline.setBounds(limit)
        emit(.selection)
    }

    /// The shutter: «Запис» when ready, «Стоп» when recording.
    func shutter() {
        switch step {
        case .ready: record()
        case .recording: stop()
        default: break
        }
    }

    /// «Запис»: the bundle (`.capturing`), the volume, the live mesh, the timer.
    func record() {
        guard step == .ready, !pauses.isPaused, bundle == nil else { return }
        if case .critical(let free) = CaptureLimits.storage(freeBytes: freeBytes()) {
            flight.noRoom(freeBytes: free)
            session.stop()
            step = .failed(.noRoom(freeBytes: free))
            return
        }
        let manifest = ScanManifest.newCapture(
            name: CaptureNaming.defaultName(
                prefix: String(localized: CaptureL10n.scanNamePrefix), date: now(), locale: .current),
            mode: .quickLidar, device: device, at: now())
        let bundle: ScanBundle
        do {
            try FileManager.default.createDirectory(at: libraryRoot, withIntermediateDirectories: true)
            bundle = try ScanBundle.create(in: libraryRoot, manifest: manifest)
        } catch {
            problem = String(describing: error)
            Log.quickLidar.error("ql_bundle_failed", error: error)
            session.stop()
            step = .failed(.camera(String(describing: error)))
            return
        }
        self.bundle = bundle
        self.manifest = manifest
        step = .recording
        recorded = .zero
        segmentStart = uptime()
        elapsedSeconds = 0
        emit(.selection)
        let pipeline = pipeline!
        let detail = detail
        let limit = limit
        let memory = availableMemory()
        Task {
            do {
                let engine = try await pipeline.startRecording(
                    detail: detail, availableMemory: memory, bounds: limit, captureDirectory: bundle.captureURL)
                guard step == .recording || step == .finalizing else { return }
                self.engine = engine
                preview = makePreview(engine)
                flight.recordingStarted(
                    scan: manifest.id, detail: detail, parameters: engine.parameters, previewCapacity: preview?.capacity,
                    limit: limit != nil, availableMemory: memory, distance: stats.distance,
                    sceneMesh: session.sceneMeshCounts != nil)
            } catch {
                guard step == .recording else { return }
                flight.recordingFailed(Log.describe(error))
                problem = String(describing: error)
                abandonRecording()
                session.stop()
                step = .failed(.camera(String(describing: error)))
            }
        }
    }

    /// «Стоп»: the final model. The camera stops so the finalize has the device to itself.
    func stop() {
        guard step == .recording else { return }
        pauseClock()
        flight.stopped(stats, recordedSeconds: elapsedSeconds)
        step = .finalizing
        finalizeProgress = 0
        session.pause()
        sceneMesh = session.sceneMeshSnapshot()
        emit(.selection)
        Task { await finalize() }
    }

    /// X while recording, confirmed: the bundle goes.
    func discard() {
        if step == .recording || step == .starting || step == .ready { flight.discarded(isRecording: step == .recording) }
        switch step {
        case .recording:
            abandonRecording()
            session.stop()
            close(nil)
        case .starting, .ready:
            session.stop()
            pipeline.cancel()
            close(nil)
        case .failed(.finalize):
            // The scan with its raw data stays in the library.
            close(manifest?.id)
        case .failed, .finalizing, .closed:
            close(nil)
        }
    }

    /// «Продовжити» on the pause screen.
    func continueRecording() {
        pauses.continueByUser()
        reconcile()
    }

    func setTipsVisible(_ isVisible: Bool) {
        guard showsTips != isVisible else { return }
        showsTips = isVisible
        if isVisible { pauses.insert(.tips) } else { pauses.remove(.tips) }
        reconcile()
    }

    func dismissThermalBanner() {
        thermalBannerDismissed = true
        showsThermalBanner = false
    }

    // MARK: - Interruptions (S29)

    func scenePhaseChanged(_ phase: ScenePhase) {
        switch phase {
        case .active:
            isActive = true
            pauses.becameActive(isCapturing: step == .recording)
            if callSeen, pauses.contains(.background) {
                pauses.remove(.background)
                pauses.insert(.call)
            }
            callSeen = false
        case .inactive:
            isActive = false
            pauses.insert(.inactive)
        case .background:
            isActive = false
            pauses.insert(.inactive)
            if step == .recording { pauses.insert(.background) }
        @unknown default:
            break
        }
        reconcile()
    }

    // MARK: - Finalize

    private func finalize() async {
        guard let bundle, let manifest else {
            close(nil)
            return
        }
        let started = uptime()
        guard let fused = await pipeline.finish() else {
            fail(keepingRawData: false, message: "the volume was never created")
            return
        }
        let stats = fused.stats
        guard stats.recordedFrames > 0 || stats.fusedFrames > 0 else {
            fail(keepingRawData: false, message: "nothing was fused")
            return
        }
        if let sceneMesh {
            self.sceneMesh = nil
            await writeSceneMesh(sceneMesh, capture: bundle.captureURL)
        }
        let engine = fused.engine
        let detail = detail
        let name = manifest.name
        let modelPath = bundle.newModelPath(quality: .onDevice, fileExtension: "usdz", existing: manifest.models)
        let output = bundle.root.appendingPathComponent(modelPath)
        let capture = bundle.captureURL
        let progress = FinalizeProgress { [weak self] value in self?.finalizeProgress = value }
        let result = await Task.detached(priority: .userInitiated) { () -> Result<QuickLidarModelWriter.Report, any Error> in
            Result {
                try QuickLidarModelWriter.write(
                    field: engine.field(), capture: capture, detail: detail, name: name, to: output,
                    progress: { progress.report($0) })
            }
        }.value
        self.engine = nil
        switch result {
        case .success(let report):
            await writeThumbnail(bundle: bundle)
            let model = ModelEntry(
                path: modelPath, quality: .onDevice, pipelineVersion: QuickLidarPolicy.pipelineVersion,
                createdAt: now(), triangles: report.metrics.triangles,
                dimensionsMillimetres: report.metrics.dimensionsMillimetres,
                accuracyMillimetres: report.metrics.accuracyMillimetres, textureSize: report.metrics.largestTextureSide)
            let captureStats = CaptureStats(frames: stats.keyframes, passes: 1, durationSeconds: recordedSeconds)
            do {
                var final = manifest
                try final.finishQuickLidarCapture(name: name, stats: captureStats, model: model)
                try bundle.write(final)
                self.manifest = final
            } catch {
                problem = String(describing: error)
            }
            Self.lastFinalize = FinalizeSummary(
                seconds: Self.seconds(uptime() - started), triangles: report.metrics.triangles ?? 0,
                keyframes: report.keyframes, blocks: stats.blocks)
            flight.finalized(report, totalSeconds: Self.seconds(uptime() - started))
            emit(.passCompleted)
            close(manifest.id)
        case .failure(let error):
            fail(keepingRawData: stats.recordedFrames > 0, message: String(describing: error))
        }
    }

    /// The model could not be made: with raw data the scan stays («Обробити знову»), else it goes.
    private func fail(keepingRawData: Bool, message: String) {
        flight.finalizeFailed(message, keptRawData: keepingRawData)
        problem = message
        guard let bundle, var manifest else {
            step = .failed(.camera(message))
            return
        }
        guard keepingRawData else {
            try? FileManager.default.removeItem(at: bundle.root)
            self.bundle = nil
            self.manifest = nil
            step = .failed(.camera(message))
            return
        }
        let stats = CaptureStats(frames: self.stats.keyframes, passes: 1, durationSeconds: recordedSeconds)
        let failure = ScanFailure(code: CaptureFailureCode.quickLidarFinalizeFailed, message: message, at: now())
        do {
            try manifest.finishCapture(as: .later, name: manifest.name, stats: stats, failure: failure)
            try bundle.write(manifest)
            self.manifest = manifest
        } catch {
            problem = String(describing: error)
        }
        emit(.error)
        step = .failed(.finalize(message))
    }

    /// ARKit's classified mesh into the raw data (`capture/lidar/scene-mesh.*`), before the model: a
    /// finalize that fails still leaves it for the space lab. Its failure is logged, not fatal.
    private func writeSceneMesh(_ snapshot: QuickLidarSceneMeshSnapshot, capture: URL) async {
        let result = await Task.detached(priority: .userInitiated) { () -> Result<QuickLidarSceneMeshWrite, any Error> in
            Result {
                let clock = ContinuousClock()
                var start = clock.now
                let mesh = snapshot.convert()
                let convertSeconds = Self.seconds(start.duration(to: clock.now))
                start = clock.now
                let bytes = try SceneMeshFormat.write(mesh, captureDirectory: capture)
                return QuickLidarSceneMeshWrite(
                    mesh: mesh, bytes: bytes, convertSeconds: convertSeconds, writeSeconds: Self.seconds(start.duration(to: clock.now)))
            }
        }.value
        switch result {
        case .success(let written):
            flight.sceneMeshWritten(
                written.mesh, bytes: written.bytes, convertSeconds: written.convertSeconds, writeSeconds: written.writeSeconds)
        case .failure(let error):
            flight.sceneMeshFailed(String(describing: error))
        }
    }

    /// The library card's picture: the fourth keyframe, upright the way the device was held.
    private func writeThumbnail(bundle: ScanBundle) async {
        let capture = bundle.captureURL
        let destination = bundle.thumbnailURL
        _ = await Task.detached(priority: .utility) {
            QuickLidarModelWriter.writeThumbnail(capture: capture, to: destination)
        }.value
    }

    // MARK: - Internals

    private var recordedSeconds: Double {
        let total = recorded + (segmentStart.map { uptime() - $0 } ?? .zero)
        return Double(total.components.seconds)
    }

    nonisolated static func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) * 1e-18
    }

    private func pauseClock() {
        if let start = segmentStart {
            recorded += uptime() - start
            segmentStart = nil
        }
        elapsedSeconds = Int(recorded.components.seconds)
    }

    /// The live mesh and the timer, ten times a second (five when hot), at a fixed rate: each tick is
    /// due an interval after the previous one was due, not after its work ended (sleeping 0.1 s
    /// after the work made 8.6–8.9 Hz). A tick that comes late skips the ones it missed instead of
    /// bunching them up.
    private func startTicker() {
        ticker?.cancel()
        ticker = Task { [weak self] in
            let clock = ContinuousClock()
            var due = clock.now
            while !Task.isCancelled {
                guard let self else { return }
                self.tick()
                let interval = Duration.seconds(self.showsThermalBanner || self.thermalState == .serious
                    ? QuickLidarPolicy.hotPreviewInterval : QuickLidarPolicy.previewInterval)
                due += interval
                let now = clock.now
                while due <= now { due += interval }
                try? await Task.sleep(until: due, tolerance: .milliseconds(5), clock: clock)
            }
        }
    }

    private func tick() {
        guard step == .recording else { return }
        if let memory = availableMemory(), memory < QuickLidarPolicy.memoryStopBytes {
            memoryPressure(reason: "threshold", available: memory)
            return
        }
        flight.sample(
            stats, previewRate: previewRate, shownTriangles: preview?.triangles.shown, triangleCapacity: preview?.capacity,
            wantedTriangles: preview?.triangles.wanted, previewStride: preview?.triangles.stride,
            sceneMesh: session.sceneMeshCounts, isPaused: isSessionPaused)
        if let start = segmentStart {
            elapsedSeconds = Int((recorded + (uptime() - start)).components.seconds)
            preview?.update()
        }
        if let preview {
            let time = uptime()
            if let mark = rateMark {
                if time - mark.time >= .seconds(1) {
                    previewRate = Double(preview.updates - mark.updates) / Self.seconds(time - mark.time)
                    rateMark = (time, preview.updates)
                }
            } else {
                rateMark = (time, preview.updates)
            }
        }
        let current = issue
        if current != lastIssue {
            lastIssue = current
            if current != nil { emit(.warning) }
        }
    }

    /// Pauses the camera and the fusion while something holds them, resumes when nothing does.
    private func reconcile() {
        guard step == .recording || step == .ready || step == .starting else { return }
        let shouldPause = pauses.isPaused
        guard shouldPause != isSessionPaused else { return }
        isSessionPaused = shouldPause
        if shouldPause {
            session.pause()
            if step == .recording {
                flight.paused(pauses.screen)
                pipeline.pause()
                pauseClock()
                announce(String(localized: CaptureL10n.capturePaused), false)
            }
        } else {
            session.resume()
            if step == .recording {
                flight.resumed()
                pipeline.resume()
                segmentStart = uptime()
                announce(String(localized: CaptureL10n.captureResumed), false)
            }
        }
    }

    /// Memory runs out (the system's warning, or less than `QuickLidarPolicy.memoryStopBytes` left):
    /// recording stops with what it has, as on «Стоп», before the system ends the app and the scan
    /// with it. The finalize then extracts at a stride its memory allows («Пам'ять фіналізації»).
    private func memoryPressure(reason: String, available: UInt64?) {
        let stopping = step == .recording
        flight.memoryPressure(reason: reason, availableMemory: available, stats: stats, stopping: stopping)
        if stopping { stop() }
    }

    /// Recording ends without a model: the volume and the bundle go.
    private func abandonRecording() {
        flight.abandoned()
        pipeline.cancel()
        engine = nil
        preview = nil
        if let bundle {
            try? FileManager.default.removeItem(at: bundle.root)
        }
        bundle = nil
        manifest = nil
    }

    private func emit(_ kind: CaptureHaptic) {
        hapticCount += 1
        haptic = CaptureHapticEvent(id: hapticCount, haptic: kind)
    }

    private func closeStep() {
        step = .closed
        tearDown()
    }

    private func close(_ id: UUID?) {
        guard step != .closed else { return }
        session.stop()
        closeStep()
        preview = nil
        onClose(id)
    }
}

extension QuickLidarModel: CaptureMonitorReporting {
    /// A phone call started (CallKit): back in the app, the call screen offers to continue.
    func callChanged(isActive callIsActive: Bool) {
        guard callIsActive else { return }
        flight.call()
        callSeen = true
        if isActive, step == .recording {
            pauses.insert(.call)
            reconcile()
        }
    }

    /// `.serious`: half the rates and a banner; `.critical`: paused until cooler.
    func thermalStateChanged(_ state: CaptureThermalState) {
        flight.thermalChanged(state)
        thermalState = state
        switch CaptureLimits.thermal(state, isPausedForHeat: pauses.contains(.overheated)) {
        case .pause:
            pauses.insert(.overheated)
            showsThermalBanner = false
        case .banner:
            pauses.remove(.overheated)
            showsThermalBanner = !thermalBannerDismissed
        case .none:
            pauses.remove(.overheated)
            showsThermalBanner = false
            thermalBannerDismissed = false
        }
        pipeline.setHot(state == .serious || state == .critical)
        reconcile()
    }

    func batteryChanged(level: Double, isCharging: Bool) {
        lowBatteryPercent = CaptureLimits.lowBattery(level: level, isCharging: isCharging)
    }

    /// The system's memory warning (`UIApplication.didReceiveMemoryWarningNotification`).
    func memoryWarning() {
        memoryPressure(reason: "warning", available: availableMemory())
    }

    func freeSpaceChanged(_ bytes: Int64?) {
        storage = CaptureLimits.storage(freeBytes: bytes)
        flight.storageChanged(storage)
        if case .critical = storage, step == .recording {
            stop()
        }
    }

    func cameraInterrupted(byOtherApp: Bool, bySystemPressure: Bool) {
        guard step == .recording || step == .ready else { return }
        flight.cameraInterrupted(byOtherApp: byOtherApp, bySystemPressure: bySystemPressure)
        if byOtherApp, step == .recording { pauses.insert(.cameraBusy) }
        if bySystemPressure { pauses.insert(.overheated) }
        reconcile()
    }

    func cameraInterruptionEnded() {
        pauses.cameraBecameAvailable(isCapturing: step == .recording)
        thermalStateChanged(thermalState)
    }
}

/// Finalize progress from the writer's thread to the main actor, a few times a second at most.
private final class FinalizeProgress: @unchecked Sendable {
    private let lock = NSLock()
    private var last: Double = -1
    private let deliver: @MainActor @Sendable (Double) -> Void

    init(deliver: @escaping @MainActor @Sendable (Double) -> Void) {
        self.deliver = deliver
    }

    func report(_ value: Double) {
        lock.lock()
        defer { lock.unlock() }
        guard value - last >= 0.02 || value >= 1 else { return }
        last = value
        let deliver = deliver
        Task { @MainActor in deliver(value) }
    }
}

/// ARKit's classified mesh as written at «Стоп», for the flight recorder.
private struct QuickLidarSceneMeshWrite: Sendable {
    var mesh: ClassifiedSceneMesh
    var bytes: Int
    var convertSeconds: Double
    var writeSeconds: Double
}
