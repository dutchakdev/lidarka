import Foundation
import FusionCore
import ScanCore
import Synchronization
import Testing
@testable import Lidarka

// MARK: Fakes

/// Where a scripted run waits until the test opens it. Never opened: the run waits for its cancel.
final class Gate: Sendable {
    private let state = Mutex(false)

    var isOpen: Bool { state.withLock { $0 } }

    func open() {
        state.withLock { $0 = true }
    }
}

/// Plays one script per run, in order; then the default script (a clean success).
final class FakeEngine: ReconstructionEngine {
    struct Script: Sendable {
        var events: [ReconstructionUpdate] = [
            .inputComplete, .progress(0.4), .progressInfo(stage: .textures, remaining: 30), .progress(0.97),
        ]
        var result: ReconstructionResult = .completed
        var gate: Gate?
        /// Runs before the event at each index: the device changes mid-run.
        var beforeEvent: (@Sendable (Int) async -> Void)?
    }

    private struct State: Sendable {
        var scripts: [Script]
        var requests: [ReconstructionRequest] = []
    }

    private let state: Mutex<State>
    private let supported: Bool

    init(supported: Bool = true, scripts: [Script] = []) {
        self.supported = supported
        state = Mutex(State(scripts: scripts))
    }

    @MainActor var isSupported: Bool { supported }

    var requests: [ReconstructionRequest] { state.withLock { $0.requests } }

    func reconstruct(
        _ request: ReconstructionRequest, events: @escaping @Sendable (ReconstructionUpdate) async -> Void
    ) async -> ReconstructionResult {
        let script = state.withLock { current in
            current.requests.append(request)
            return current.scripts.isEmpty ? Script() : current.scripts.removeFirst()
        }
        for (index, event) in script.events.enumerated() {
            await script.beforeEvent?(index)
            if Task.isCancelled { return .cancelled }
            await events(event)
        }
        if let gate = script.gate {
            while !gate.isOpen {
                if Task.isCancelled { return .cancelled }
                try? await Task.sleep(for: .milliseconds(5))
            }
        }
        if Task.isCancelled { return .cancelled }
        if script.result == .completed {
            try? Data("usdz".utf8).write(to: request.output)
        }
        return script.result
    }
}

struct FakeInspector: ModelInspecting {
    var metrics = ProcessedModelMetrics(triangles: 120_000, extentsMetres: [0.1442, 0.2, 0.05], largestTextureSide: 2_048)

    @MainActor func inspect(_ url: URL) async -> ProcessedModelMetrics { metrics }
}

@MainActor
final class FakeActivity: BackgroundActivity {
    struct Update: Equatable {
        var completed: Int64
        var total: Int64
        var title: String
        var subtitle: String
    }

    private(set) var updates: [Update] = []
    private(set) var finished: [Bool] = []

    func update(completed: Int64, total: Int64, title: String, subtitle: String) {
        updates.append(Update(completed: completed, total: total, title: title, subtitle: subtitle))
    }

    func finish(success: Bool) {
        finished.append(success)
    }
}

@MainActor
final class FakeBackgroundHost: BackgroundProcessingHost {
    let capability: BackgroundCapability
    /// What `begin` grants; nil refuses.
    var grant: BackgroundAllowance?
    private(set) var requests: [(title: String, wantsGPU: Bool)] = []
    private(set) var activities: [FakeActivity] = []
    private var onExpire: (@MainActor @Sendable () -> Void)?

    init(capability: BackgroundCapability = .unavailable, grant: BackgroundAllowance? = nil) {
        self.capability = capability
        self.grant = grant
    }

    func begin(
        title: String, subtitle: String, wantsGPU: Bool,
        onStart: @escaping @MainActor @Sendable (any BackgroundActivity, BackgroundAllowance) -> Void,
        onExpire: @escaping @MainActor @Sendable () -> Void
    ) async -> BackgroundAllowance? {
        requests.append((title: title, wantsGPU: wantsGPU))
        guard let grant else { return nil }
        let activity = FakeActivity()
        activities.append(activity)
        self.onExpire = onExpire
        onStart(activity, grant)
        return grant
    }

    /// The system (or the person, from the Live Activity) ends the task.
    func expire() {
        onExpire?()
        onExpire = nil
    }
}

@MainActor
final class FakeNotifier: ProcessingNotifying {
    private(set) var permissionRequests = 0
    private(set) var ready: [UUID] = []
    private(set) var failed: [UUID] = []

    func requestPermissionOnce() {
        permissionRequests += 1
    }

    func modelReady(scan: UUID, name: String, thumbnail: URL?) {
        ready.append(scan)
    }

    func processingFailed(scan: UUID, name: String, reason: String) {
        failed.append(scan)
    }
}

/// What an `IdleTimerGuard` applied (true: the screen stays on), in order.
@MainActor
final class ScreenLog {
    var applied: [Bool] = []
}

/// Heat and Low Power Mode as the runner reads them.
@MainActor
final class FakeDevice {
    var conditions = SystemConditions(thermal: .nominal, isLowPowerMode: false)
}

/// A sample library on disk, a runner over it with fakes, the journal in its own folder.
@MainActor
struct ProcessingHarness {
    let root: URL
    let runner: ProcessingRunner
    let host: FakeBackgroundHost
    let notifier: FakeNotifier
    let device: FakeDevice
    let inspector: FakeInspector
    let journal: ProcessingJournal.Store
    /// The runner's own idle-timer guard (never the app's) and what it applied, in order.
    let screen: IdleTimerGuard
    let screenLog: ScreenLog

    init(
        samples: [SampleLibrary.Sample], engine: any ReconstructionEngine,
        lidarEngine: (any ReconstructionEngine)? = nil,
        host: FakeBackgroundHost? = nil, device: FakeDevice? = nil
    ) throws {
        let root = try SampleLibrary.make(samples: samples)
        let journal = ProcessingJournal.Store(directory: root.appending(path: ".processing", directoryHint: .isDirectory))
        let host = host ?? FakeBackgroundHost()
        let device = device ?? FakeDevice()
        let notifier = FakeNotifier()
        let inspector = FakeInspector()
        let screenLog = ScreenLog()
        let screen = IdleTimerGuard { screenLog.applied.append($0) }
        runner = ProcessingRunner(
            root: root, engine: engine, lidarEngine: lidarEngine ?? FakeEngine(), inspector: inspector,
            background: host, notifier: notifier,
            journal: journal, readConditions: { device.conditions }, systemMajorVersion: 27, idleTimer: screen)
        self.root = root
        self.journal = journal
        self.host = host
        self.device = device
        self.notifier = notifier
        self.inspector = inspector
        self.screen = screen
        self.screenLog = screenLog
    }

    var items: [LibraryScan] {
        get throws { try ScanLibrary(root: root).load().items }
    }

    func id(_ name: String) throws -> UUID {
        try #require(try items.first { $0.manifest.name == name }).id
    }

    func manifest(_ id: UUID) throws -> ScanManifest {
        try ScanLibrary(root: root).item(id).manifest
    }

    func bundle(_ id: UUID) -> ScanBundle {
        ScanLibrary(root: root).bundle(for: id)
    }

    /// `prepare()` then the library's scans, as `RootView` does.
    func start() async throws {
        await runner.prepare()
        runner.sync(try items)
    }

    /// Polls a condition the runner reaches asynchronously.
    func until(_ timeout: Duration = .seconds(10), _ condition: () -> Bool) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while !condition() {
            if clock.now >= deadline || Task.isCancelled { return false }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return true
    }
}

extension SampleLibrary.Sample {
    static func queued(_ name: String, daysAgo: Double, frames: Int = 30, mode: CaptureMode = .object) -> Self {
        Self(name: name, mode: mode, status: .processing, daysAgo: daysAgo, frames: frames, model: nil)
    }
}

// MARK: Tests

/// The processing queue (step 4) over a real library on disk, with a scripted engine.
@MainActor
@Suite("Processing runner", .timeLimit(.minutes(1)))
struct ProcessingRunnerTests {
    @Test func quickLidarScansGoToTheLidarEngine() async throws {
        let engine = FakeEngine()
        let lidar = FakeEngine()
        let harness = try ProcessingHarness(
            samples: [.queued("Room", daysAgo: 1, mode: .quickLidar)], engine: engine, lidarEngine: lidar)
        let id = try harness.id("Room")
        try await harness.start()
        await harness.runner.waitUntilSettled()
        #expect(engine.requests.isEmpty)
        let request = try #require(lidar.requests.first)
        #expect(request.capture == harness.bundle(id).captureURL)
        #expect(request.name == "Room")
        let manifest = try harness.manifest(id)
        #expect(manifest.status == .ready)
        #expect(manifest.models.last?.pipelineVersion == QuickLidarPolicy.pipelineVersion)
    }

    @Test func processesTheQueueOldestFirstIntoOnDeviceModels() async throws {
        let engine = FakeEngine()
        let harness = try ProcessingHarness(
            samples: [
                .queued("Newer", daysAgo: 1),
                .queued("Older", daysAgo: 2, mode: .area),
                SampleLibrary.Sample(name: "Kept", mode: .object, status: .captured, daysAgo: 0, frames: 10, model: nil),
            ],
            engine: engine)
        let older = try harness.id("Older")
        let newer = try harness.id("Newer")
        let kept = try harness.id("Kept")

        try await harness.start()
        #expect(harness.runner.queue == [older, newer])
        #expect(harness.runner.running == older)
        #expect(harness.runner.position(of: newer) == 2)
        await harness.runner.waitUntilSettled()

        #expect(engine.requests.map(\.images) == [harness.bundle(older).imagesURL, harness.bundle(newer).imagesURL])
        let first = try #require(engine.requests.first)
        #expect(first.checkpoint == harness.bundle(older).checkpointURL)
        #expect(first.output == harness.bundle(older).root.appendingPathComponent("models/on-device.usdz"))
        #expect(first.objectMasking == false)
        #expect(engine.requests.last?.objectMasking == true)

        for id in [older, newer] {
            let manifest = try harness.manifest(id)
            #expect(manifest.status == .ready)
            #expect(manifest.failure == nil)
            let model = try #require(manifest.models.last)
            #expect(model.path == "models/on-device.usdz")
            #expect(model.quality == .onDevice)
            #expect(model.pipelineVersion == "oc-reduced-ios27")
            #expect(model.triangles == 120_000)
            #expect(model.dimensionsMillimetres == harness.inspector.metrics.dimensionsMillimetres)
            #expect(model.textureSize == 2_048)
            #expect(FileManager.default.fileExists(atPath: harness.bundle(id).url(of: model).path))
        }
        #expect(try harness.manifest(kept).status == .captured)
        #expect(harness.runner.queue.isEmpty)
        #expect(harness.runner.running == nil)
        #expect(harness.runner.progress == nil)
        #expect(harness.runner.hold == nil)
        #expect(harness.journal.load().isEmpty)
        // In the foreground: no notifications; permission was asked for when the queue started.
        #expect(harness.notifier.ready.isEmpty)
        #expect(harness.notifier.permissionRequests >= 1)
    }

    @Test func progressReachesTheScreenAsStageAndPercent() async throws {
        let gate = Gate()
        var script = FakeEngine.Script()
        script.events = [.inputComplete, .progress(0.42), .progressInfo(stage: .reconstruction, remaining: 180)]
        script.gate = gate
        let harness = try ProcessingHarness(samples: [.queued("Vase", daysAgo: 0)], engine: FakeEngine(scripts: [script]))
        let vase = try harness.id("Vase")

        try await harness.start()
        #expect(await harness.until {
            harness.runner.progress?.percent == 42 && harness.runner.progress?.remaining != nil
        })
        let progress = try #require(harness.runner.progress(for: vase))
        #expect(progress.stage == .reconstruction)
        #expect(progress.remaining != nil)
        #expect(harness.runner.currentFraction == 0.42)
        #expect(try harness.manifest(vase).status == .processing)

        gate.open()
        await harness.runner.waitUntilSettled()
        #expect(try harness.manifest(vase).status == .ready)
        #expect(harness.runner.progress(for: vase) == nil)
    }

    @Test func failuresKeepAStableCodeAndTheSystemMessage() async throws {
        var stitching = FakeEngine.Script()
        stitching.events = [.inputComplete, .stitchingIncomplete]
        stitching.result = .failed(.other, message: "stitching failed")
        var storage = FakeEngine.Script()
        storage.result = .failed(.insufficientStorage, message: "disk full")
        var other = FakeEngine.Script()
        other.result = .failed(.other, message: "boom")
        let engine = FakeEngine(scripts: [stitching, storage, other])
        let harness = try ProcessingHarness(
            samples: [
                .queued("Stitching", daysAgo: 4), .queued("Storage", daysAgo: 3), .queued("Other", daysAgo: 2),
                .queued("No frames", daysAgo: 1, frames: 0),
            ],
            engine: engine)

        try await harness.start()
        await harness.runner.waitUntilSettled()

        let expected: [(String, ProcessingFailureCode, String?)] = [
            ("Stitching", .notEnoughImages, "stitching failed"),
            ("Storage", .insufficientStorage, "disk full"),
            ("Other", .reconstructionFailed, "boom"),
            ("No frames", .notEnoughImages, nil),
        ]
        for (name, code, message) in expected {
            let id = try harness.id(name)
            let manifest = try harness.manifest(id)
            #expect(manifest.status == .failed, "\(name)")
            #expect(manifest.failure?.code == code.rawValue, "\(name)")
            if let message {
                #expect(manifest.failure?.message == message, "\(name)")
            }
            #expect(manifest.models.isEmpty, "\(name)")
            #expect(!FileManager.default.fileExists(atPath: harness.bundle(id).root.appendingPathComponent("models/on-device.usdz").path))
        }
        // A capture without frames never reaches the engine.
        #expect(engine.requests.count == 3)
        #expect(harness.runner.queue.isEmpty)
        #expect(harness.notifier.failed.isEmpty)
    }

    @Test func cancelReturnsTheScanToCapturedAndKeepsTheRawData() async throws {
        var running = FakeEngine.Script()
        running.events = [.inputComplete, .progress(0.2)]
        running.gate = Gate()
        let engine = FakeEngine(scripts: [running])
        let harness = try ProcessingHarness(samples: [.queued("First", daysAgo: 2), .queued("Second", daysAgo: 1)], engine: engine)
        let first = try harness.id("First")
        let second = try harness.id("Second")

        try await harness.start()
        #expect(await harness.until { harness.runner.currentFraction >= 0.2 })

        // A queued job just leaves the queue.
        await harness.runner.cancel(second)
        #expect(harness.runner.queue == [first])
        #expect(try harness.manifest(second).status == .captured)

        // The running one stops; nothing else is waiting.
        await harness.runner.cancel(first)
        await harness.runner.waitUntilSettled()
        let manifest = try harness.manifest(first)
        #expect(manifest.status == .captured)
        #expect(manifest.models.isEmpty)
        #expect(manifest.failure == nil)
        #expect(try harness.items.first { $0.id == first }?.hasRawData == true)
        #expect(harness.runner.queue.isEmpty)
        #expect(engine.requests.count == 1)
        #expect(harness.journal.load().isEmpty)
    }

    @Test func criticalHeatPausesBetweenStagesThenResumes() async throws {
        let device = FakeDevice()
        var hot = FakeEngine.Script()
        // Frames, then the device overheats; the next stage boundary (input complete) pauses.
        hot.events = [.progress(0.1), .inputComplete, .progress(0.3)]
        hot.beforeEvent = { index in
            if index == 1 { await MainActor.run { device.conditions.thermal = .critical } }
        }
        let engine = FakeEngine(scripts: [hot])
        let harness = try ProcessingHarness(samples: [.queued("Warm", daysAgo: 0)], engine: engine, device: device)
        let warm = try harness.id("Warm")
        let runner = harness.runner

        try await harness.start()
        await runner.waitUntilSettled()
        #expect(runner.hold == .thermal)
        #expect(runner.running == nil)
        #expect(runner.queue == [warm])
        #expect(try harness.manifest(warm).status == .processing)
        #expect(engine.requests.count == 1)
        #expect(harness.journal.load().entry(warm)?.runs == 1)

        // Still hot: nothing starts.
        runner.systemConditionsChanged()
        #expect(runner.running == nil)

        device.conditions.thermal = .fair
        runner.systemConditionsChanged()
        #expect(runner.hold == nil)
        await runner.waitUntilSettled()
        #expect(try harness.manifest(warm).status == .ready)
        #expect(engine.requests.count == 2)
    }

    @Test func lowPowerModeHoldsUntilThePersonContinues() async throws {
        let engine = FakeEngine()
        let harness = try ProcessingHarness(samples: [.queued("Lamp", daysAgo: 0)], engine: engine)
        harness.device.conditions.isLowPowerMode = true
        let lamp = try harness.id("Lamp")

        try await harness.start()
        #expect(harness.runner.hold == .lowPower)
        #expect(harness.runner.queue == [lamp])
        #expect(harness.runner.running == nil)
        #expect(engine.requests.isEmpty)

        harness.runner.allowLowPower()
        await harness.runner.waitUntilSettled()
        #expect(try harness.manifest(lamp).status == .ready)
        #expect(harness.runner.hold == nil)
    }

    @Test func leavingWithoutABackgroundTaskPausesAtTheCheckpoint() async throws {
        var waiting = FakeEngine.Script()
        waiting.events = [.inputComplete, .progress(0.5)]
        waiting.gate = Gate()
        let engine = FakeEngine(scripts: [waiting])
        let harness = try ProcessingHarness(samples: [.queued("Chair", daysAgo: 0)], engine: engine)
        let chair = try harness.id("Chair")

        try await harness.start()
        #expect(await harness.until { harness.runner.currentFraction >= 0.5 })
        harness.runner.setForeground(false)
        await harness.runner.waitUntilSettled()
        #expect(harness.runner.hold == .background)
        #expect(harness.runner.queue == [chair])
        #expect(try harness.manifest(chair).status == .processing)
        #expect(harness.host.requests.isEmpty)

        harness.runner.setForeground(true)
        #expect(harness.runner.hold == nil)
        await harness.runner.waitUntilSettled()
        #expect(try harness.manifest(chair).status == .ready)
        #expect(engine.requests.count == 2)
        // The checkpoint folder is the same for both runs: the second picks up from the first.
        #expect(engine.requests.map(\.checkpoint) == Array(repeating: harness.bundle(chair).checkpointURL, count: 2))
    }

    @Test func aBackgroundTaskCarriesTheQueueAndNotifies() async throws {
        let gate = Gate()
        var first = FakeEngine.Script()
        first.events = [.inputComplete, .progress(0.4)]
        first.gate = gate
        let engine = FakeEngine(scripts: [first])
        let host = FakeBackgroundHost(capability: .gpu, grant: .gpu)
        let harness = try ProcessingHarness(
            samples: [.queued("Statue", daysAgo: 2), .queued("Bust", daysAgo: 1)], engine: engine, host: host)
        let statue = try harness.id("Statue")
        let bust = try harness.id("Bust")

        try await harness.start()
        #expect(await harness.until { harness.runner.backgroundAllowance == .gpu && harness.runner.currentFraction >= 0.4 })
        #expect(host.requests.count == 1)
        #expect(host.requests.first?.wantsGPU == true)

        harness.runner.setForeground(false)
        gate.open()
        await harness.runner.waitUntilSettled()

        #expect(try harness.manifest(statue).status == .ready)
        #expect(try harness.manifest(bust).status == .ready)
        #expect(harness.notifier.ready == [statue, bust])
        // One task for the whole drain, ended once with success when the queue emptied.
        #expect(host.requests.count == 1)
        let activity = try #require(host.activities.first)
        #expect(activity.finished == [true])
        #expect(activity.updates.contains { $0.total == 2_000 && $0.title.contains("Bust") })
        #expect(activity.updates.allSatisfy { $0.completed <= $0.total })
        #expect(harness.runner.backgroundAllowance == BackgroundAllowance.none)
    }

    @Test func anExpiredTaskInTheBackgroundStopsAtTheCheckpoint() async throws {
        var waiting = FakeEngine.Script()
        waiting.events = [.inputComplete, .progress(0.3)]
        waiting.gate = Gate()
        let engine = FakeEngine(scripts: [waiting])
        let host = FakeBackgroundHost(capability: .cpuOnly, grant: .cpu)
        let harness = try ProcessingHarness(samples: [.queued("Shoe", daysAgo: 0)], engine: engine, host: host)
        let shoe = try harness.id("Shoe")

        try await harness.start()
        #expect(await harness.until { harness.runner.backgroundAllowance == .cpu && harness.runner.currentFraction >= 0.3 })

        // A CPU-only task keeps the run going in the background until the system ends it.
        harness.runner.setForeground(false)
        #expect(harness.runner.running == shoe)
        host.expire()
        await harness.runner.waitUntilSettled()
        #expect(harness.runner.hold == .background)
        #expect(harness.runner.queue == [shoe])
        #expect(try harness.manifest(shoe).status == .processing)
        #expect(harness.notifier.failed.isEmpty)

        harness.runner.setForeground(true)
        await harness.runner.waitUntilSettled()
        #expect(try harness.manifest(shoe).status == .ready)
    }

    @Test func launchResumesFromTheCheckpointAndEndsACrashLoop() async throws {
        let gate = Gate()
        var resumedRun = FakeEngine.Script()
        resumedRun.gate = gate
        let engine = FakeEngine(scripts: [resumedRun])
        let harness = try ProcessingHarness(
            samples: [.queued("Crashing", daysAgo: 2), .queued("Resuming", daysAgo: 1)], engine: engine)
        let crashing = try harness.id("Crashing")
        let resuming = try harness.id("Resuming")

        // The journal as the previous launches left it: «Crashing» killed the app twice in the
        // foreground and was running a third time; «Resuming» was running once, at 60 %.
        var journal = ProcessingJournal()
        _ = journal.sync(waiting: ScanLibrary.waitingForProcessing(try harness.items), now: SampleLibrary.now)
        for _ in 0..<2 {
            journal.runStarted(crashing, foreground: true)
            _ = journal.recoverAfterLaunch()
        }
        journal.runStarted(crashing, foreground: true)
        journal.runStarted(resuming, foreground: true)
        journal.noteProgress(resuming, stage: .textures, fraction: 0.6)
        try harness.journal.save(journal)

        await harness.runner.prepare()
        let failed = try harness.manifest(crashing)
        #expect(failed.status == .failed)
        #expect(failed.failure?.code == ProcessingFailureCode.interrupted.rawValue)
        #expect(harness.runner.resumed[resuming] == 0.6)

        harness.runner.sync(try harness.items)
        #expect(harness.runner.queue == [resuming])
        #expect(harness.runner.running == resuming)
        gate.open()
        await harness.runner.waitUntilSettled()
        #expect(try harness.manifest(resuming).status == .ready)
        #expect(harness.runner.resumed.isEmpty)
        #expect(engine.requests.count == 1)
    }

    // MARK: The screen stays on while a job runs in the foreground

    @Test func aQueueKeepsTheScreenOnUntilItEmpties() async throws {
        let gate = Gate()
        var first = FakeEngine.Script()
        first.gate = gate
        let harness = try ProcessingHarness(
            samples: [.queued("First", daysAgo: 2), .queued("Second", daysAgo: 1)], engine: FakeEngine(scripts: [first]))

        try await harness.start()
        #expect(harness.runner.running != nil)
        #expect(harness.screen.holds(.processing))
        #expect(harness.screenLog.applied == [true])

        // From one job to the next the screen doesn't flicker; it lets go once, when the queue empties.
        gate.open()
        await harness.runner.waitUntilSettled()
        #expect(harness.runner.queue.isEmpty)
        #expect(!harness.screen.holds(.processing))
        #expect(harness.screenLog.applied == [true, false])
    }

    @Test func aFailureOrACancelLetsTheScreenDim() async throws {
        var failing = FakeEngine.Script()
        failing.result = .failed(.other, message: "boom")
        let failed = try ProcessingHarness(samples: [.queued("Broken", daysAgo: 0)], engine: FakeEngine(scripts: [failing]))
        try await failed.start()
        await failed.runner.waitUntilSettled()
        #expect(try failed.manifest(try failed.id("Broken")).status == .failed)
        #expect(failed.screenLog.applied == [true, false])

        var waiting = FakeEngine.Script()
        waiting.gate = Gate()
        let dropping = FakeEngine(scripts: [waiting])
        let cancelled = try ProcessingHarness(samples: [.queued("Dropped", daysAgo: 0)], engine: dropping)
        try await cancelled.start()
        #expect(cancelled.screen.holds(.processing))
        // Cancel inside the engine run, so the gated script is the one the cancel ends.
        #expect(await cancelled.until { !dropping.requests.isEmpty })
        // Released the moment the person cancels, before the engine has wound down.
        await cancelled.runner.cancel(try cancelled.id("Dropped"))
        #expect(!cancelled.screen.holds(.processing))
        await cancelled.runner.waitUntilSettled()
        #expect(cancelled.screenLog.applied == [true, false])
    }

    @Test func aHeatPauseLetsTheScreenDimAndTheResumeHoldsItAgain() async throws {
        let device = FakeDevice()
        var hot = FakeEngine.Script()
        hot.events = [.progress(0.1), .inputComplete, .progress(0.3)]
        hot.beforeEvent = { index in
            if index == 1 { await MainActor.run { device.conditions.thermal = .critical } }
        }
        let harness = try ProcessingHarness(samples: [.queued("Warm", daysAgo: 0)], engine: FakeEngine(scripts: [hot]), device: device)

        try await harness.start()
        await harness.runner.waitUntilSettled()
        #expect(harness.runner.hold == .thermal)
        #expect(!harness.screen.holds(.processing))
        #expect(harness.screenLog.applied == [true, false])

        device.conditions.thermal = .fair
        harness.runner.systemConditionsChanged()
        #expect(harness.screen.holds(.processing))
        await harness.runner.waitUntilSettled()
        #expect(harness.screenLog.applied == [true, false, true, false])
    }

    @Test func aHeldQueueNeverHoldsTheScreen() async throws {
        let harness = try ProcessingHarness(samples: [.queued("Lamp", daysAgo: 0)], engine: FakeEngine())
        harness.device.conditions.isLowPowerMode = true
        try await harness.start()
        #expect(harness.runner.hold == .lowPower)
        #expect(harness.screenLog.applied.isEmpty)
    }

    @Test func leavingTheAppLetsGoOfTheScreenEvenWhenTheJobRunsOn() async throws {
        // Without a background task the job pauses; returning starts it again and holds the screen.
        var paused = FakeEngine.Script()
        paused.gate = Gate()
        let interrupted = FakeEngine(scripts: [paused])
        let pausing = try ProcessingHarness(samples: [.queued("Chair", daysAgo: 0)], engine: interrupted)
        try await pausing.start()
        // Leave only once the engine runs. A stop before that ends the job without calling the
        // engine, so the restarted job would get the gated script, which nobody opens: a hang.
        #expect(await pausing.until { !interrupted.requests.isEmpty })
        pausing.runner.setForeground(false)
        #expect(!pausing.screen.holds(.processing))
        await pausing.runner.waitUntilSettled()
        #expect(pausing.runner.hold == .background)
        pausing.runner.setForeground(true)
        #expect(pausing.screen.holds(.processing))
        await pausing.runner.waitUntilSettled()
        #expect(interrupted.requests.count == 2)
        #expect(pausing.screenLog.applied == [true, false, true, false])

        // With a CPU task the job carries on in the background, but the screen isn't held there.
        let gate = Gate()
        var carried = FakeEngine.Script()
        carried.events = [.inputComplete, .progress(0.3)]
        carried.gate = gate
        let host = FakeBackgroundHost(capability: .cpuOnly, grant: .cpu)
        let carrying = try ProcessingHarness(
            samples: [.queued("Shoe", daysAgo: 0)], engine: FakeEngine(scripts: [carried]), host: host)
        try await carrying.start()
        #expect(await carrying.until { carrying.runner.backgroundAllowance == .cpu })
        carrying.runner.setForeground(false)
        #expect(carrying.runner.running != nil)
        #expect(!carrying.screen.holds(.processing))
        gate.open()
        await carrying.runner.waitUntilSettled()
        #expect(carrying.screenLog.applied == [true, false])
    }

    @Test func aScanDeletedWhileItRunsLeavesTheQueue() async throws {
        var waiting = FakeEngine.Script()
        waiting.gate = Gate()
        let engine = FakeEngine(scripts: [waiting])
        let harness = try ProcessingHarness(samples: [.queued("Gone", daysAgo: 0)], engine: engine)
        let gone = try harness.id("Gone")

        try await harness.start()
        #expect(await harness.until { !engine.requests.isEmpty })
        try ScanLibrary(root: harness.root).delete(gone)
        harness.runner.sync(try harness.items)
        await harness.runner.waitUntilSettled()
        #expect(harness.runner.queue.isEmpty)
        #expect(harness.runner.running == nil)
        #expect(harness.journal.load().isEmpty)
    }

    #if targetEnvironment(simulator)
    /// The Simulator has no `PhotogrammetrySession`: the real engine refuses, and the queue turns
    /// that into a clean `unsupported` failure with the raw data kept.
    @Test func theSimulatorFailsCleanlyAsUnsupported() async throws {
        let engine = PhotogrammetryEngine()
        #expect(!engine.isSupported)
        let scratch = FileManager.default.temporaryDirectory
        let result = await engine.reconstruct(
            ReconstructionRequest(images: scratch, checkpoint: scratch, output: scratch.appending(path: "x.usdz"), objectMasking: true)
        ) { _ in }
        guard case .failed(.unsupported, _) = result else {
            Issue.record("expected an unsupported failure, got \(result)")
            return
        }

        let harness = try ProcessingHarness(samples: [.queued("Simulated", daysAgo: 0)], engine: engine)
        let simulated = try harness.id("Simulated")
        try await harness.start()
        await harness.runner.waitUntilSettled()
        let manifest = try harness.manifest(simulated)
        #expect(manifest.status == .failed)
        #expect(manifest.failure?.code == ProcessingFailureCode.unsupported.rawValue)
        #expect(try harness.items.first { $0.id == simulated }?.hasRawData == true)
        #expect(!ProcessingFailureCode.unsupported.canRetry)
    }
    #endif
}

/// How processing reads on screen.
@Suite("Processing text")
struct ProcessingTextTests {
    @Test func stagesMapOneToOneOntoTheDesignSystem() {
        for stage in [ReconstructionStage.frames, .reconstruction, .textures, .saving] {
            #expect(stage.uiStage.rawValue == stage.rawValue)
        }
    }

    @Test func timeLeftIsUnknownUntilEstimated() {
        #expect(ProcessingText.eta(nil) == nil)
        #expect(ProcessingText.etaDuration(nil) == nil)
        #expect(ProcessingText.etaDuration(170) == .seconds(180))
        #expect(ProcessingText.eta(10) != nil)
    }
}
