import LidarkaUI
import ScanCore
import SwiftUI

/// The app's root (F1): onboarding until it is done, then the library. Owns the library model, the
/// processing queue and the device probe for everything below, and applies the chosen appearance.
/// The queue follows the library: every reload tells it which scans wait (`status == .processing`),
/// and each job it finishes reloads the library.
struct RootView: View {
    @AppStorage(AppSettings.Key.onboardingDone) private var onboardingDone = false
    @AppStorage(AppSettings.Key.appearance) private var appearance = AppSettings.Default.appearance
    @Environment(\.scenePhase) private var scenePhase

    @State private var library: LibraryModel
    @State private var probe: DeviceProbe
    @State private var processing: ProcessingRunner
    private let start: AppStart

    init(library: LibraryModel, probe: DeviceProbe, processing: ProcessingRunner, start: AppStart = AppStart()) {
        _library = State(initialValue: library)
        _probe = State(initialValue: probe)
        _processing = State(initialValue: processing)
        self.start = start
    }

    var body: some View {
        Group {
            if onboardingDone {
                LibraryScreen(start: start)
            } else {
                OnboardingView(probe: probe, startPage: start.onboardingPage) {
                    onboardingDone = true
                }
            }
        }
        .environment(library)
        .environment(processing)
        .environment(\.deviceProbe, probe)
        .preferredColorScheme(AppearanceSetting(stored: appearance).colorScheme)
        .task {
            let library = library
            processing.onScansChanged = { await library.refresh() }
            await processing.prepare()
        }
        .onChange(of: loadedItems, initial: true) { _, items in
            if let items { processing.sync(items) }
        }
        .onChange(of: scenePhase) { _, phase in
            processing.setForeground(phase != .background)
        }
    }

    /// The scans once the library has loaded; nil before. The queue must not read «nothing
    /// waits» from a library that has not loaded yet: it would forget the jobs it resumes.
    private var loadedItems: [LibraryScan]? {
        library.phase == .loaded ? library.items : nil
    }
}
