import Foundation
import FusionCore
import Observation
import ScanCore

/// What a run of AI cleanup is doing.
enum AICleanupStage: Equatable, Sendable {
    /// Reading the scan's own model.
    case preparing
    /// Vision on the keyframes: `done` of `total`.
    case looking(done: Int, total: Int)
    /// The cleanup on the model, the route known.
    case cleaning(AIProcessingKind)
    /// The new version's texture and file.
    case saving

    /// The share of the run done, for a progress bar: Vision is most of it.
    var fraction: Double? {
        switch self {
        case .preparing: 0
        case .looking(let done, let total): total > 0 ? 0.85 * Double(done) / Double(total) : 0
        case .cleaning: nil
        case .saving: nil
        }
    }
}

/// What a finished run did, and the version it saved (nil when it changed nothing).
struct AICleanupResult: Equatable, Sendable {
    var summary: AICleanupSummary
    var saved: ModelEntry?
}

/// Why a run stopped, worded for people by `AIText`.
enum AICleanupFailure: Error, Equatable, Sendable {
    /// The scan can't (no raw data, no original, busy): the action's own reasons.
    case unavailable(AICleanupAvailability.Reason)
    /// Vision, the model file, the capture: something failed on the way. The model is untouched.
    case failed
    /// The new version could not be written (free space).
    case saveFailed
}

/// Runs AI cleanup on a scan: the app's real one is `DeviceAICleanupEngine`; tests pass a fake.
protocol AICleanupEngine: Sendable {
    /// Runs off the main actor; cancellable (a cancel ends it with `CancellationError` before it saves).
    func run(_ item: LibraryScan, progress: @escaping @Sendable (AICleanupStage) -> Void) async throws -> AICleanupResult
}

/// AI cleanup's state in the viewer (docs/dev/ai-cleanup.md): one run at a time, its stage, what it
/// did, a cancel. The screen stays on while it runs (`IdleTimerGuard.Reason.aiCleanup`); the work
/// itself is the engine's, off the main actor.
@MainActor @Observable
final class AICleanupModel {
    enum Phase: Equatable {
        case idle
        case running(AICleanupStage)
        /// Cancel tapped: the run stops at its next keyframe or step.
        case cancelling
        case finished(AICleanupResult)
        case failed(AICleanupFailure)
        case cancelled
    }

    private(set) var phase: Phase = .idle

    @ObservationIgnored private let engine: any AICleanupEngine
    @ObservationIgnored private let idleTimer: IdleTimerGuard
    @ObservationIgnored private var task: Task<AICleanupResult, any Error>?

    init(engine: any AICleanupEngine, idleTimer: IdleTimerGuard = .shared) {
        self.engine = engine
        self.idleTimer = idleTimer
    }

    var isRunning: Bool {
        switch phase {
        case .running, .cancelling: true
        default: false
        }
    }

    /// Runs on `item`; returns whether a new model version was saved (the viewer reloads then).
    @discardableResult
    func start(_ item: LibraryScan) async -> Bool {
        guard !isRunning else { return false }
        phase = .running(.preparing)
        idleTimer.hold(.aiCleanup)
        defer { idleTimer.release(.aiCleanup) }
        let engine = engine
        let task = Task { () async throws -> AICleanupResult in
            try await engine.run(item) { stage in
                Task { @MainActor in self.advance(stage) }
            }
        }
        self.task = task
        defer { self.task = nil }
        do {
            let result = try await task.value
            phase = .finished(result)
            return result.saved != nil
        } catch is CancellationError {
            phase = .cancelled
        } catch let failure as AICleanupFailure {
            phase = .failed(failure)
        } catch {
            phase = .failed(.failed)
        }
        return false
    }

    /// Stops the run before it saves anything.
    func cancel() {
        guard case .running = phase, let task else { return }
        phase = .cancelling
        task.cancel()
    }

    /// Back to the start (the sheet closed).
    func reset() {
        guard !isRunning else { return }
        phase = .idle
    }

    #if DEBUG || LIDARKA_INTERNAL
    /// The screenshot mode's AI screen (`ScreenshotFixture`): `result` as a run that has just ended
    /// shows it. Vision does not run in the Simulator; the fixture's run is the cleanup's own on a
    /// synthetic scene (`FixtureAICleanup`). Internal builds only.
    func showFinished(_ result: AICleanupResult) {
        guard !isRunning else { return }
        phase = .finished(result)
    }
    #endif

    private func advance(_ stage: AICleanupStage) {
        // A late update after a cancel or the end changes nothing.
        guard case .running = phase else { return }
        phase = .running(stage)
    }
}
