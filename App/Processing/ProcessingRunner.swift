import Foundation
import FusionCore
import Observation
import ScanCore
import UIKit

/// The device state the queue reads from the system.
struct SystemConditions: Equatable, Sendable {
    var thermal: ThermalLevel
    var isLowPowerMode: Bool

    static func current() -> SystemConditions {
        let info = ProcessInfo.processInfo
        let thermal: ThermalLevel = switch info.thermalState {
        case .nominal: .nominal
        case .fair: .fair
        case .serious: .serious
        case .critical: .critical
        @unknown default: .serious
        }
        return SystemConditions(thermal: thermal, isLowPowerMode: info.isLowPowerModeEnabled)
    }
}

/// The on-device processing queue (step 4): turns scans in `processing` into models, one at a
/// time, first in first out. The manifests say what waits; `ProcessingJournal` keeps the order
/// and what each job's runs did, so a job the app died in starts again from its checkpoint at the
/// next launch (and a crash loop ends as a failure, not a dead app).
///
/// Each run reads its scan fresh, reconstructs through `ReconstructionEngine`, inspects the model
/// and writes the manifest through `ScanLibrary`; the screens observe `queue`, `progress`, `hold`.
/// A drain of the queue runs inside one `BGContinuedProcessingTask` when the system grants it.
@MainActor @Observable
final class ProcessingRunner {
    enum StopReason: Equatable {
        /// «Скасувати».
        case cancel
        /// Paused at the checkpoint; resumes when the hold clears.
        case hold(ProcessingHold)
        /// The continued-processing task ended in the background.
        case expired
        /// The scan was deleted or left the queue under the run.
        case gone
    }

    let library: ScanLibrary
    /// FIFO, the running job first.
    private(set) var queue: [UUID] = []
    private(set) var running: UUID?
    /// The running job's progress.
    private(set) var progress: ProcessingProgress?
    /// Why queued work waits; nil while it runs or nothing is queued.
    private(set) var hold: ProcessingHold?
    /// Jobs resumed after the app died, with the fraction they had reached.
    private(set) var resumed: [UUID: Double] = [:]
    /// What the current continued-processing task allows (`.none` without one).
    private(set) var backgroundAllowance: BackgroundAllowance = .none

    /// The runner changed manifests: the library reloads.
    var onScansChanged: (@MainActor () async -> Void)?
    /// Results for VoiceOver.
    var announce: (@MainActor (String) -> Void)?

    private let engine: any ReconstructionEngine
    /// Quick LiDAR scans are rebuilt from their depth, not by photogrammetry.
    private let lidarEngine: any ReconstructionEngine
    private let inspector: any ModelInspecting
    private let background: any BackgroundProcessingHost
    private let notifier: any ProcessingNotifying
    private let store: ProcessingJournal.Store
    private let readConditions: @MainActor () -> SystemConditions
    private let now: @MainActor () -> Date
    private let systemMajorVersion: Int
    /// Keeps the screen on while a job runs in the foreground (`updateIdleTimer`).
    private let idleTimer: IdleTimerGuard

    private var journal = ProcessingJournal()
    private var conditions = ProcessingConditions()
    private var isPrepared = false
    private var isPreparing = false
    private var pendingWaiting: [WaitingScan]?
    private var job: Task<Void, Never>?
    private var stopReason: StopReason?
    private var spec: ProcessingJobSpec?
    private var eta: ETAEstimator?
    private var diagnostics = ReconstructionDiagnostics()
    private var inputComplete = false
    private var sawSessionStage = false
    /// The running job's `.measured` accuracy, for its model entry.
    private var measuredAccuracy: Double?
    private var backgroundedWithoutGPU = false
    private var lastProgressSave: Date?
    private var lastActivityUpdate: Date?
    private var activity: (any BackgroundActivity)?
    private var activityRequested = false
    /// The task ended or was refused during this foreground stay: no new one until the next.
    private var noActivityThisStay = false
    private var drainFinished = 0
    private var drainFailed = false
    /// When the running job started and its current stage began (`job_*` records, docs/dev/diagnostics.md).
    private var jobClock: (job: ContinuousClock.Instant, stage: ContinuousClock.Instant)?
    private var observers: [any NSObjectProtocol] = []

    init(
        root: URL,
        engine: any ReconstructionEngine,
        lidarEngine: any ReconstructionEngine = LidarReplayEngine(),
        inspector: any ModelInspecting,
        background: any BackgroundProcessingHost,
        notifier: any ProcessingNotifying,
        journal: ProcessingJournal.Store,
        readConditions: @escaping @MainActor () -> SystemConditions = { SystemConditions.current() },
        now: @escaping @MainActor () -> Date = { Date() },
        systemMajorVersion: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion,
        idleTimer: IdleTimerGuard? = nil
    ) {
        library = ScanLibrary(root: root)
        self.engine = engine
        self.lidarEngine = lidarEngine
        self.inspector = inspector
        self.background = background
        self.notifier = notifier
        store = journal
        self.readConditions = readConditions
        self.now = now
        self.systemMajorVersion = systemMajorVersion
        self.idleTimer = idleTimer ?? .shared
    }

    /// The app's runner: PhotogrammetrySession, continued processing, local notifications, the
    /// journal in `Application Support/Processing`.
    static func live(root: URL) -> ProcessingRunner {
        let runner = ProcessingRunner(
            root: root, engine: PhotogrammetryEngine(), inspector: USDZModelInspector(),
            background: SystemBackgroundHost(), notifier: LocalNotifier(),
            journal: ProcessingJournal.Store(directory: journalDirectory))
        runner.announce = { message in
            if UIAccessibility.isVoiceOverRunning { Announcer.post(message) }
        }
        return runner
    }

    static var journalDirectory: URL {
        URL.applicationSupportDirectory.appending(path: "Processing", directoryHint: .isDirectory)
    }

    // MARK: Reading

    var isWorking: Bool { !queue.isEmpty }

    /// What the system offers in the background on this device (the S15 banner says it honestly).
    var backgroundCapability: BackgroundCapability { background.capability }

    func progress(for id: UUID) -> ProcessingProgress? {
        id == running ? progress : nil
    }

    /// 1-based, the running job being 1.
    func position(of id: UUID) -> Int? {
        queue.firstIndex(of: id).map { $0 + 1 }
    }

    /// The running job's fraction, 0 while it prepares or nothing runs.
    var currentFraction: Double { progress?.fraction ?? 0 }

    // MARK: Lifecycle

    /// Once per launch, before any job: loads the journal and settles the jobs the app died in
    /// (resume from the checkpoint, or fail after too many deaths), then watches heat, power and
    /// memory.
    func prepare() async {
        guard !isPrepared, !isPreparing else { return }
        isPreparing = true
        let store = store
        journal = await Task.detached(priority: .userInitiated) { store.load() }.value
        var failed = false
        for verdict in journal.recoverAfterLaunch() {
            switch verdict {
            case .resume(let id, let fraction):
                resumed[id] = fraction ?? 0
                Log.processing.warning("job_resumed_after_launch", "", ["scan": .string(id.uuidString), "fraction": .double(fraction ?? 0)])
            case .fail(let id, let code):
                failed = true
                Log.processing.error("job_failed_after_launch", "", ["scan": .string(id.uuidString), "code": .string(code.rawValue)])
                let message = code == .outOfMemory
                    ? "the app was stopped \(ProcessingJournal.maxMemoryStops) times after memory warnings during processing"
                    : "the app was stopped \(ProcessingJournal.maxForegroundStops) times during processing"
                await write { try $0.failProcessing(id, code: code, message: message, now: Date()) }
            }
        }
        saveJournal()
        refreshConditions()
        observeSystem()
        isPrepared = true
        isPreparing = false
        if failed { await onScansChanged?() }
        if let pendingWaiting {
            self.pendingWaiting = nil
            apply(waiting: pendingWaiting)
        } else {
            publish()
            pump()
        }
    }

    /// The library's scans changed: queued ones join, others leave (a scan deleted while it runs
    /// stops its run).
    func sync(_ items: [LibraryScan]) {
        let waiting = ScanLibrary.waitingForProcessing(items)
        guard isPrepared else {
            pendingWaiting = waiting
            return
        }
        apply(waiting: waiting)
    }

    /// The scene moved between the foreground and the background (`.inactive` counts as foreground).
    func setForeground(_ foreground: Bool) {
        guard conditions.isForeground != foreground else { return }
        conditions.isForeground = foreground
        defer { updateIdleTimer() }
        journal.noteForeground(foreground)
        saveJournal()
        if foreground {
            noActivityThisStay = false
            if hold == .background { hold = nil }
            if running != nil {
                beginActivityIfNeeded()
            } else {
                pump()
            }
        } else if running != nil {
            switch conditions.background {
            case .none:
                // No task: the system suspends the app within seconds. Stop at the checkpoint.
                stop(.hold(.background))
            case .cpu:
                // A task without background GPU: go on for whatever the system allows; an error
                // from here on is an interruption (resumed in the foreground), not a failure.
                backgroundedWithoutGPU = true
            case .gpu:
                break
            }
        }
    }

    /// «Продовжити все одно» on the Low Power Mode hold.
    func allowLowPower() {
        conditions.allowsLowPower = true
        if hold == .lowPower { hold = nil }
        pump()
    }

    /// «Скасувати»: the running job stops and leaves the queue; a queued one just leaves.
    func cancel(_ id: UUID) async {
        if id == running {
            stop(.cancel)
            return
        }
        guard queue.contains(id) else { return }
        journal.remove(id)
        resumed[id] = nil
        saveJournal()
        publish()
        await write { try $0.cancelProcessing(id) }
        await onScansChanged?()
        pump()
    }

    /// Tests: waits until no job runs (a job that ends may start the next; this waits for it too).
    /// A cancelled wait (a test over its time limit) cancels the job it waits on and returns: a job
    /// that never ends fails its test instead of holding the whole run.
    func waitUntilSettled() async {
        while let current = job, !Task.isCancelled {
            await withTaskCancellationHandler {
                await current.value
            } onCancel: {
                current.cancel()
            }
        }
    }

    // MARK: Queue

    private func apply(waiting: [WaitingScan]) {
        let left = journal.sync(waiting: waiting, now: now())
        for id in left {
            resumed[id] = nil
        }
        if let running, left.contains(running) {
            stop(.gone)
        }
        saveJournal()
        publish()
        pump()
    }

    /// Starts the next job when nothing runs and nothing holds it back.
    private func pump() {
        guard isPrepared, job == nil else { return }
        guard let next = journal.order.first else {
            hold = nil
            endDrain()
            publish()
            return
        }
        refreshConditions()
        if let reason = ProcessingPolicy.hold(conditions, starting: true) {
            hold = reason
            endDrain()
            publish()
            return
        }
        hold = nil
        start(next)
    }

    private func start(_ id: UUID) {
        running = id
        progress = ProcessingProgress()
        eta = ETAEstimator(startedAt: now())
        diagnostics = ReconstructionDiagnostics()
        inputComplete = false
        sawSessionStage = false
        measuredAccuracy = nil
        backgroundedWithoutGPU = !conditions.isForeground && conditions.background != .gpu
        stopReason = nil
        spec = nil
        lastProgressSave = nil
        lastActivityUpdate = nil
        publish()
        updateIdleTimer()
        notifier.requestPermissionOnce()
        job = Task { [weak self] in
            await self?.run(id)
        }
    }

    private func run(_ id: UUID) async {
        let library = library
        let prepared = await Task.detached(priority: .userInitiated) { Result { try library.prepareProcessing(id) } }.value
        guard case .success(let spec) = prepared else {
            // No longer queued (cancelled, deleted, already done): just leave the queue.
            journal.remove(id)
            await conclude(id, changedScans: false)
            return
        }
        self.spec = spec
        diagnostics.frames = spec.frames
        let clockStart = ContinuousClock.now
        jobClock = (clockStart, clockStart)
        Log.processing.notice("job_start", "", [
            "scan": .string(id.uuidString), "mode": .string(spec.mode.rawValue), "frames": .int(spec.frames),
            "foreground": .bool(conditions.isForeground), "background": .string(String(describing: background.capability)),
        ])
        let isLidar = spec.mode == .quickLidar
        let engine = isLidar ? lidarEngine : self.engine
        // Quick LiDAR rebuilds from capture/lidar; its engine says when that holds too little.
        if !isLidar, spec.frames < ProcessingPolicy.minimumFrames {
            await fail(id, spec: spec, code: .notEnoughImages, message: "no frames in capture/images")
            return
        }
        guard engine.isSupported else {
            await fail(id, spec: spec, code: .unsupported, message: "PhotogrammetrySession.isSupported is false")
            return
        }
        guard stopReason == nil else {
            await finishRun(id, spec: spec, result: .cancelled)
            return
        }
        journal.runStarted(id, foreground: conditions.isForeground)
        saveJournal()
        beginActivityIfNeeded()
        updateActivity(force: true)
        let request = ReconstructionRequest(
            images: spec.imagesURL, checkpoint: spec.checkpointURL, output: spec.outputURL,
            objectMasking: spec.usesObjectMasking, ignoresBoundingBox: spec.ignoresBoundingBox,
            isolatesObject: spec.isolatesObject, capture: spec.captureURL, name: spec.name)
        let result = await engine.reconstruct(request) { [weak self] event in
            await self?.handle(event, for: id)
        }
        await finishRun(id, spec: spec, result: result)
    }

    private func handle(_ event: ReconstructionUpdate, for id: UUID) {
        guard id == running, var progress else { return }
        let stage = progress.stage
        switch event {
        case .inputComplete:
            inputComplete = true
        case .progress(let fraction):
            progress.advance(fraction: fraction)
            eta?.observe(fraction: progress.fraction, systemEstimate: nil, at: now())
        case .progressInfo(let sessionStage, let remaining):
            if let sessionStage {
                sawSessionStage = true
                progress.advance(to: sessionStage)
            }
            if remaining != nil {
                eta?.observe(fraction: progress.fraction, systemEstimate: remaining, at: now())
            }
        case .invalidSample:
            diagnostics.invalidSamples += 1
        case .skippedSample:
            diagnostics.skippedSamples += 1
        case .stitchingIncomplete:
            diagnostics.stitchingIncomplete = true
        case .automaticDownsampling:
            ProcessingLog.logger.info("processing: the session downsampled the frames")
        case .measured(let accuracyMillimetres):
            measuredAccuracy = accuracyMillimetres
        }
        if !sawSessionStage {
            progress.advance(to: ProcessingProgress.fallbackStage(fraction: progress.fraction, inputComplete: inputComplete))
        }
        progress.remaining = eta?.remaining(at: now())
        self.progress = progress
        let stageChanged = progress.stage != stage
        if stageChanged || (lastProgressSave.map { now().timeIntervalSince($0) >= 15 } ?? true) {
            journal.noteProgress(id, stage: progress.stage, fraction: progress.fraction)
            saveJournal()
            lastProgressSave = now()
        }
        updateActivity(force: stageChanged)
        if stageChanged, let clock = jobClock {
            let now = ContinuousClock.now
            Log.processing.info("job_stage", "", [
                "scan": .string(id.uuidString), "from": .string(String(describing: stage)),
                "to": .string(String(describing: progress.stage)),
                "stage_s": .seconds(AppUptime.seconds(clock.stage.duration(to: now))),
                "fraction": .double(progress.fraction),
            ])
            jobClock = (clock.job, now)
        }
        if stageChanged {
            // Between stages: the checkpoint holds what is done, so pausing here loses little.
            refreshConditions()
            if let reason = ProcessingPolicy.hold(conditions, starting: false) {
                stop(.hold(reason))
            }
        }
    }

    private func stop(_ reason: StopReason) {
        guard running != nil, stopReason == nil else { return }
        stopReason = reason
        job?.cancel()
        updateIdleTimer()
    }

    /// The screen stays on while a job runs in the foreground and nothing is stopping it: Object
    /// Capture reconstruction on iPhone runs only in the foreground, and a dimmed, locked screen
    /// stalls it. Released when the job ends, fails, pauses, is cancelled or the app leaves.
    private func updateIdleTimer() {
        idleTimer.set(.processing, held: running != nil && stopReason == nil && conditions.isForeground)
    }

    /// `job_end`: how the run ended and how long it took.
    private func logRunEnd(_ id: UUID, spec: ProcessingJobSpec, reason: StopReason?, result: ReconstructionResult) {
        var fields: Log.Fields = ["scan": .string(id.uuidString), "mode": .string(spec.mode.rawValue)]
        if let clock = jobClock { fields["seconds"] = .seconds(AppUptime.seconds(clock.job.duration(to: .now))) }
        jobClock = nil
        if let reason { fields["stop"] = .string(String(describing: reason)) }
        switch result {
        case .completed:
            fields["result"] = "completed"
            Log.processing.notice("job_end", "", fields)
        case .cancelled:
            fields["result"] = "cancelled"
            Log.processing.info("job_end", "", fields)
        case .failed(let kind, let message):
            fields["result"] = "failed"
            fields["kind"] = .string(String(describing: kind))
            Log.processing.error("job_end", Log.redact(message), fields)
        }
    }

    private func finishRun(_ id: UUID, spec: ProcessingJobSpec, result: ReconstructionResult) async {
        let reason = stopReason
        logRunEnd(id, spec: spec, reason: reason, result: result)
        switch (reason, result) {
        case (.cancel?, _):
            journal.remove(id)
            await write { try $0.cancelProcessing(id, partialModelPath: spec.outputPath) }
            announce?(String(localized: "Processing of “\(spec.name)” cancelled"))
            await conclude(id, changedScans: true)
        case (.gone?, _):
            journal.remove(id)
            try? FileManager.default.removeItem(at: spec.outputURL)
            await conclude(id, changedScans: false)
        case (_, .completed):
            await succeed(id, spec: spec)
        case (.hold(let hold)?, _):
            journal.runStopped(id)
            self.hold = hold
            await conclude(id, changedScans: false)
        case (.expired?, _):
            journal.runStopped(id)
            await conclude(id, changedScans: false)
        case (nil, .cancelled):
            // Cancelled by the system, not by us: resume later from the checkpoint.
            journal.runStopped(id, interrupted: true)
            await conclude(id, changedScans: false)
        case (nil, .failed(let kind, let message)):
            let interruptions = journal.entry(id)?.interruptions ?? 0
            if kind != .unsupported,
               ProcessingPolicy.isInterruption(backgroundedWithoutGPU: backgroundedWithoutGPU, interruptions: interruptions) {
                ProcessingLog.logger.info("processing: interrupted in the background: \(message, privacy: .public)")
                journal.runStopped(id, interrupted: true)
                if !conditions.isForeground { hold = .background }
                await conclude(id, changedScans: false)
                return
            }
            diagnostics.sawMemoryWarning = diagnostics.sawMemoryWarning || journal.entry(id)?.sawMemoryWarning == true
            await fail(id, spec: spec, code: ProcessingFailureCode.classify(kind, diagnostics: diagnostics), message: message)
        }
    }

    private func succeed(_ id: UUID, spec: ProcessingJobSpec) async {
        if var progress {
            progress.advance(to: .saving)
            progress.remaining = 0
            self.progress = progress
        }
        var inspected = await inspector.inspect(spec.outputURL)
        if inspected.accuracyMillimetres == nil { inspected.accuracyMillimetres = measuredAccuracy }
        let metrics = inspected
        let major = systemMajorVersion
        let pipeline: String? = spec.mode == .quickLidar ? QuickLidarPolicy.pipelineVersion : nil
        let unused = diagnostics.invalidSamples + diagnostics.skippedSamples
        let written = await write {
            try $0.completeProcessing(
                id, modelPath: spec.outputPath, metrics: metrics, systemMajorVersion: major, unusedFrames: unused,
                pipelineVersion: pipeline)
        }
        journal.remove(id)
        Log.processing.notice("job_done", "", [
            "scan": .string(id.uuidString), "mode": .string(spec.mode.rawValue), "written": .bool(written),
            "triangles": .int(metrics.triangles ?? 0), "texture": .int(metrics.largestTextureSide ?? 0),
        ])
        if written {
            drainFinished += 1
            if !conditions.isForeground {
                notifier.modelReady(scan: id, name: spec.name, thumbnail: spec.thumbnailURL)
            }
            announce?(String(localized: "“\(spec.name)” is ready"))
        }
        await conclude(id, changedScans: true)
    }

    private func fail(_ id: UUID, spec: ProcessingJobSpec, code: ProcessingFailureCode, message: String) async {
        Log.processing.error("job_failed", Log.redact(message), [
            "scan": .string(id.uuidString), "mode": .string(spec.mode.rawValue), "code": .string(code.rawValue),
        ])
        journal.remove(id)
        let written = await write {
            try $0.failProcessing(id, code: code, message: message, partialModelPath: spec.outputPath)
        }
        if written {
            drainFailed = true
            let reason = String(localized: code.reason(for: spec.mode))
            if !conditions.isForeground {
                notifier.processingFailed(scan: id, name: spec.name, reason: reason)
            }
            announce?(String(localized: "Couldn't process “\(spec.name)”") + ". " + reason)
        }
        await conclude(id, changedScans: true)
    }

    /// The run is over: the library reloads, then the next job may start.
    private func conclude(_ id: UUID, changedScans: Bool) async {
        if journal.entry(id) == nil {
            resumed[id] = nil
        }
        saveJournal()
        if changedScans {
            await onScansChanged?()
        }
        running = nil
        progress = nil
        eta = nil
        spec = nil
        stopReason = nil
        job = nil
        publish()
        pump()
        // After pump: a next job keeps the screen on without a flicker; none lets it dim.
        updateIdleTimer()
    }

    // MARK: Background

    private func beginActivityIfNeeded() {
        guard activity == nil, !activityRequested, !noActivityThisStay, conditions.isForeground, running != nil,
              background.capability != .unavailable
        else { return }
        activityRequested = true
        let text = activityText()
        Task { [weak self] in
            guard let self else { return }
            let granted = await self.background.begin(
                title: text.title, subtitle: text.subtitle, wantsGPU: true,
                onStart: { [weak self] activity, allowance in
                    self?.activityStarted(activity, allowance: allowance)
                },
                onExpire: { [weak self] in
                    self?.activityExpired()
                })
            if granted == nil {
                // Refused (or not eligible now): foreground only until the next foreground stay.
                self.activityRequested = false
                self.noActivityThisStay = true
            }
        }
    }

    private func activityStarted(_ activity: any BackgroundActivity, allowance: BackgroundAllowance) {
        guard activityRequested, self.activity == nil, isWorking else {
            activity.finish(success: true)
            return
        }
        self.activity = activity
        conditions.background = allowance
        backgroundAllowance = allowance
        updateActivity(force: true)
    }

    private func activityExpired() {
        activity = nil
        activityRequested = false
        conditions.background = .none
        backgroundAllowance = .none
        noActivityThisStay = true
        if running != nil, !conditions.isForeground {
            stop(.expired)
        }
    }

    /// The drain is over (empty or held): the task ends and the system dismisses its UI.
    private func endDrain() {
        activity?.finish(success: !drainFailed)
        activity = nil
        activityRequested = false
        conditions.background = .none
        backgroundAllowance = .none
        drainFinished = 0
        drainFailed = false
    }

    private func updateActivity(force: Bool) {
        guard let activity else { return }
        if !force, let last = lastActivityUpdate, now().timeIntervalSince(last) < 1 { return }
        lastActivityUpdate = now()
        let units: Int64 = 1_000
        let total = Int64(drainFinished + max(queue.count, 1)) * units
        let completed = Int64(drainFinished) * units + Int64((progress?.fraction ?? 0) * Double(units))
        let text = activityText()
        activity.update(completed: completed, total: total, title: text.title, subtitle: text.subtitle)
    }

    private func activityText() -> (title: String, subtitle: String) {
        let title = spec.map { String(localized: "Processing “\($0.name)”") } ?? String(localized: "Processing scans")
        guard let progress else { return (title, String(localized: "Starting…")) }
        return (title, ProcessingText.summary(progress))
    }

    // MARK: System

    private func refreshConditions() {
        let system = readConditions()
        conditions.thermal = system.thermal
        if !system.isLowPowerMode {
            conditions.allowsLowPower = false
        }
        conditions.isLowPowerMode = system.isLowPowerMode
    }

    private func observeSystem() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        let names = [ProcessInfo.thermalStateDidChangeNotification, Notification.Name.NSProcessInfoPowerStateDidChange]
        for name in names {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.systemConditionsChanged() }
            })
        }
        observers.append(center.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.memoryWarning() }
        })
    }

    /// Heat or Low Power Mode changed: a held queue may go on (a running job is checked at its
    /// next stage boundary).
    func systemConditionsChanged() {
        refreshConditions()
        if running == nil {
            pump()
        }
    }

    func memoryWarning() {
        guard running != nil else { return }
        diagnostics.sawMemoryWarning = true
        journal.noteMemoryWarning()
        saveJournal()
    }

    // MARK: Files

    private func publish() {
        let order = journal.order
        if queue != order { queue = order }
    }

    /// The journal is a few hundred bytes: written at once, so writes never reorder.
    private func saveJournal() {
        do {
            try store.save(journal)
        } catch {
            ProcessingLog.logger.error("processing: the journal was not saved: \(String(describing: error), privacy: .public)")
        }
    }

    /// Runs a library change off the main actor; false (logged) when it threw.
    @discardableResult
    private func write(_ work: @escaping @Sendable (ScanLibrary) throws -> ScanManifest) async -> Bool {
        let library = library
        let result = await Task.detached(priority: .userInitiated) { Result { try work(library) } }.value
        if case .failure(let error) = result {
            ProcessingLog.logger.error("processing: manifest not changed: \(String(describing: error), privacy: .public)")
            return false
        }
        return true
    }
}
