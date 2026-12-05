#if DEBUG || LIDARKA_INTERNAL
import Foundation
import ScanCore
import UIKit

/// The screenshot mode's processing queue: the real `ProcessingRunner` (its screens and cards read
/// it as usual) over a stand-in engine that reaches 42 % at «Реконструкція», says «~3 хв» and
/// stays there until cancelled. Nothing asks for a permission or starts a background task; the
/// background capability is what a real device of this kind reports (the Simulator has none), so
/// S15's banner reads as it would on one.
enum FixtureProcessing {
    static let fraction = 0.42
    static let remaining: TimeInterval = 180

    @MainActor
    static func runner(root: URL, journal: URL) -> ProcessingRunner {
        let capability: BackgroundCapability = UIDevice.current.userInterfaceIdiom == .pad ? .gpu : .cpuOnly
        return ProcessingRunner(
            root: root, engine: HeldEngine(), lidarEngine: HeldEngine(), inspector: NoInspector(),
            background: FixtureBackgroundHost(capability: capability), notifier: SilentNotifier(),
            journal: ProcessingJournal.Store(directory: journal),
            readConditions: { SystemConditions(thermal: .nominal, isLowPowerMode: false) },
            now: { ScreenshotFixture.now })
    }
}

/// Reports the fixture's progress, then waits for cancellation.
private struct HeldEngine: ReconstructionEngine {
    @MainActor var isSupported: Bool { true }

    func reconstruct(
        _ request: ReconstructionRequest, events: @escaping @Sendable (ReconstructionUpdate) async -> Void
    ) async -> ReconstructionResult {
        await events(.inputComplete)
        await events(.progress(FixtureProcessing.fraction))
        await events(.progressInfo(stage: .reconstruction, remaining: FixtureProcessing.remaining))
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(3_600))
        }
        return .cancelled
    }
}

private struct NoInspector: ModelInspecting {
    @MainActor func inspect(_ url: URL) async -> ProcessedModelMetrics { ProcessedModelMetrics() }
}

/// Never grants a task: the queue simply runs in the foreground.
@MainActor
private final class FixtureBackgroundHost: BackgroundProcessingHost {
    let capability: BackgroundCapability

    init(capability: BackgroundCapability) {
        self.capability = capability
    }

    func begin(
        title: String, subtitle: String, wantsGPU: Bool,
        onStart: @escaping @MainActor @Sendable (any BackgroundActivity, BackgroundAllowance) -> Void,
        onExpire: @escaping @MainActor @Sendable () -> Void
    ) async -> BackgroundAllowance? {
        nil
    }
}

@MainActor
private final class SilentNotifier: ProcessingNotifying {
    func requestPermissionOnce() {}
    func modelReady(scan: UUID, name: String, thumbnail: URL?) {}
    func processingFailed(scan: UUID, name: String, reason: String) {}
}
#endif
