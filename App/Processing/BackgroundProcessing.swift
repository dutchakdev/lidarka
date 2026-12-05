import BackgroundTasks
import Foundation
import ScanCore
import os

/// The queue's log (Console: subsystem `com.dutchakdev.lidarka`, category `processing`).
enum ProcessingLog {
    static let logger = Logger(subsystem: "com.dutchakdev.lidarka", category: "processing")
}

/// What continued processing can offer on this device.
enum BackgroundCapability: Equatable, Sendable {
    /// No `BGContinuedProcessingTask` (the Simulator).
    case unavailable
    /// Continued processing without background GPU (iPhones, per Apple DTS in 2025).
    case cpuOnly
    /// `BGTaskScheduler.supportedResources` contains `.gpu` (iPads with M3 or newer, per DTS).
    case gpu
}

/// A running continued-processing task: the system's Live Activity shows its progress.
@MainActor
protocol BackgroundActivity: AnyObject {
    /// `completed` of `total` units; the title and subtitle the system shows.
    func update(completed: Int64, total: Int64, title: String, subtitle: String)
    /// Ends the task (once): the system updates its UI briefly, then dismisses it.
    func finish(success: Bool)
}

/// Starts continued-processing tasks for the queue. The queue never waits for one: work starts at
/// once, and the task, if the system grants it, attaches when its launch handler runs (Apple DTS).
@MainActor
protocol BackgroundProcessingHost: AnyObject {
    var capability: BackgroundCapability { get }

    /// Asks for a task now (the app must be in the foreground). Returns what was granted, nil
    /// when refused. `onStart` gets the task (and what it allows) when it starts; `onExpire` runs
    /// when the system or the person (the Live Activity's stop button) ends it early.
    func begin(
        title: String, subtitle: String, wantsGPU: Bool,
        onStart: @escaping @MainActor @Sendable (any BackgroundActivity, BackgroundAllowance) -> Void,
        onExpire: @escaping @MainActor @Sendable () -> Void
    ) async -> BackgroundAllowance?
}

/// `BGContinuedProcessingTask` (iOS 26+). Each request gets a fresh identifier under the wildcard
/// `<bundle id>.processing.*` (Info.plist `BGTaskSchedulerPermittedIdentifiers`) and its launch
/// handler is registered just before the submit: continued-processing handlers are registered
/// when the work is asked for, not at launch, and registering one identifier twice kills the app.
/// GPU is asked for only when `supportedResources` has it; a refusal with GPU (e.g. the
/// entitlement is missing from the signed app) is retried once without it.
@MainActor
final class SystemBackgroundHost: BackgroundProcessingHost {
    private let prefix: String

    init(bundleIdentifier: String = Bundle.main.bundleIdentifier ?? "com.dutchakdev.lidarka") {
        prefix = "\(bundleIdentifier).processing."
    }

    var capability: BackgroundCapability {
        #if targetEnvironment(simulator)
        .unavailable
        #else
        BGTaskScheduler.supportedResources.contains(.gpu) ? .gpu : .cpuOnly
        #endif
    }

    func begin(
        title: String, subtitle: String, wantsGPU: Bool,
        onStart: @escaping @MainActor @Sendable (any BackgroundActivity, BackgroundAllowance) -> Void,
        onExpire: @escaping @MainActor @Sendable () -> Void
    ) async -> BackgroundAllowance? {
        guard capability != .unavailable else { return nil }
        let gpu = wantsGPU && capability == .gpu
        if await submit(gpu: gpu, title: title, subtitle: subtitle, onStart: onStart, onExpire: onExpire) {
            return gpu ? .gpu : .cpu
        }
        if gpu, await submit(gpu: false, title: title, subtitle: subtitle, onStart: onStart, onExpire: onExpire) {
            return .cpu
        }
        return nil
    }

    private func submit(
        gpu: Bool, title: String, subtitle: String,
        onStart: @escaping @MainActor @Sendable (any BackgroundActivity, BackgroundAllowance) -> Void,
        onExpire: @escaping @MainActor @Sendable () -> Void
    ) async -> Bool {
        let identifier = prefix + UUID().uuidString
        // The handler runs on the main queue; the task crosses into the main actor in a box (it
        // is thread-safe, only not annotated).
        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
            let box = TaskBox(task: task)
            MainActor.assumeIsolated {
                guard let task = box.task as? BGContinuedProcessingTask else {
                    box.task.setTaskCompleted(success: false)
                    return
                }
                task.expirationHandler = Self.expirationHandler(onExpire)
                onStart(SystemBackgroundActivity(task: task), gpu ? .gpu : .cpu)
            }
        }
        guard registered else {
            ProcessingLog.logger.error("continued processing: \(identifier, privacy: .public) is not permitted by Info.plist")
            return false
        }
        do {
            try await Self.submitRequest(identifier: identifier, title: title, subtitle: subtitle, gpu: gpu)
            ProcessingLog.logger.info("continued processing: submitted \(identifier, privacy: .public), gpu \(gpu)")
            return true
        } catch {
            ProcessingLog.logger.error("continued processing: submit failed (gpu \(gpu)): \(String(describing: error), privacy: .public)")
            return false
        }
    }

    /// Off the main thread, as the scheduler asks. `.fail`: start now or say no, never queue.
    nonisolated private static func submitRequest(identifier: String, title: String, subtitle: String, gpu: Bool) async throws {
        let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: title, subtitle: subtitle)
        request.strategy = .fail
        if gpu {
            request.requiredResources = .gpu
        }
        if #available(iOS 27.0, *) {
            try await BGTaskScheduler.shared.submitTaskRequest(request)
        } else {
            try BGTaskScheduler.shared.submit(request)
        }
    }

    /// Made outside the main actor: the system calls it on a queue of its own.
    nonisolated private static func expirationHandler(_ onExpire: @escaping @MainActor @Sendable () -> Void) -> @Sendable () -> Void {
        { Task { @MainActor in onExpire() } }
    }
}

private struct TaskBox: @unchecked Sendable {
    let task: BGTask
}

/// The task, held on the main actor (it is thread-safe but not annotated `Sendable`).
@MainActor
final class SystemBackgroundActivity: BackgroundActivity {
    private let task: BGContinuedProcessingTask
    private var isFinished = false
    private var shown: (title: String, subtitle: String)?

    init(task: BGContinuedProcessingTask) {
        self.task = task
    }

    func update(completed: Int64, total: Int64, title: String, subtitle: String) {
        guard !isFinished else { return }
        // The system UI follows completed units (not `fractionCompleted`): fine-grained units.
        task.progress.totalUnitCount = max(total, 1)
        task.progress.completedUnitCount = min(max(completed, 0), max(total, 1))
        if shown?.title != title || shown?.subtitle != subtitle {
            shown = (title, subtitle)
            task.updateTitle(title, subtitle: subtitle)
        }
    }

    func finish(success: Bool) {
        guard !isFinished else { return }
        isFinished = true
        task.setTaskCompleted(success: success)
    }
}
