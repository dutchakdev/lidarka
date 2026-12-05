import Foundation
import LidarkaUI
import ScanCore
import SwiftUI

/// This launch of the app: counted once at launch (`LidarkaApp.init`) in `AppSettings.Key.launches`.
@MainActor
enum AppSession {
    private(set) static var launchNumber = 0

    /// The first launch: onboarding and the first scans. The support prompt never shows then.
    static var isFirst: Bool { launchNumber <= 1 }

    static func begin(defaults: UserDefaults = .standard) {
        guard launchNumber == 0 else { return }
        launchNumber = defaults.integer(forKey: AppSettings.Key.launches) + 1
        defaults.set(launchNumber, forKey: AppSettings.Key.launches)
    }
}

/// The library's one gentle prompt (S04): «Подобається Lidarka? Підтримайте проєкт» · «Детальніше» · ×.
/// Non-modal, in the banner stack. When it shows: `SupportPrompt` (ScanCore); the memory lives in
/// `AppSettings` keys. «Детальніше» counts as a close too: the person has seen the offer.
struct SupportPromptBanner: View {
    /// A capture is on screen (the library is under it, but never offer then).
    let isCapturing: Bool
    let onLearnMore: () -> Void

    @Environment(SupportStore.self) private var store: SupportStore?
    @Environment(LibraryModel.self) private var library
    @Environment(ProcessingRunner.self) private var processing: ProcessingRunner?

    @AppStorage(AppSettings.Key.supportPromptDismissals) private var dismissals = 0
    @AppStorage(AppSettings.Key.supportPromptLastDismissedAt) private var lastDismissedAt = 0.0
    @AppStorage(AppSettings.Key.supportPromptReadyModels) private var readyModelsAtDismissal = 0
    @AppStorage(AppSettings.Key.supportPromptSupported) private var supported = false

    var body: some View {
        let ready = SupportPrompt.ownReadyModels(in: library.items)
        if SupportPrompt.shouldShow(memory, context(ready), now: .now) {
            Banner(
                .info, title: Text(SupportL10n.promptTitle), systemImage: "heart",
                actionTitle: Text(SupportL10n.learnMore),
                action: {
                    close(ready)
                    onLearnMore()
                },
                onClose: { close(ready) })
        }
    }

    private var memory: SupportPrompt.Memory {
        SupportPrompt.Memory(
            dismissals: dismissals,
            lastDismissedAt: lastDismissedAt > 0 ? Date(timeIntervalSince1970: lastDismissedAt) : nil,
            readyModelsAtDismissal: readyModelsAtDismissal, supported: supported)
    }

    private func context(_ ready: Int) -> SupportPrompt.Context {
        SupportPrompt.Context(
            ownReadyModels: ready, isFirstSession: AppSession.isFirst,
            isBusy: isCapturing || processing?.isWorking == true, canOffer: store?.canOffer == true)
    }

    private func close(_ ready: Int) {
        let next = SupportPrompt.dismissed(memory, ownReadyModels: ready, now: .now)
        dismissals = next.dismissals
        lastDismissedAt = next.lastDismissedAt?.timeIntervalSince1970 ?? 0
        readyModelsAtDismissal = next.readyModelsAtDismissal
    }
}
