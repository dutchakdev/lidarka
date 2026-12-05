import LidarkaUI
import SwiftUI

/// The app's root (F1): onboarding until it is done, then the library. Owns the library model and
/// the device probe for everything below, and applies the chosen appearance.
struct RootView: View {
    @AppStorage(AppSettings.Key.onboardingDone) private var onboardingDone = false
    @AppStorage(AppSettings.Key.appearance) private var appearance = AppSettings.Default.appearance

    @State private var library: LibraryModel
    @State private var probe: DeviceProbe

    init(library: LibraryModel, probe: DeviceProbe) {
        _library = State(initialValue: library)
        _probe = State(initialValue: probe)
    }

    var body: some View {
        Group {
            if onboardingDone {
                LibraryScreen()
            } else {
                OnboardingView(probe: probe) {
                    onboardingDone = true
                }
            }
        }
        .environment(library)
        .environment(\.deviceProbe, probe)
        .preferredColorScheme(AppearanceSetting(stored: appearance).colorScheme)
    }
}
