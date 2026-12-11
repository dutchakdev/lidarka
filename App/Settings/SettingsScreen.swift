import LidarkaUI
import ScanCore
import SwiftUI
import UIKit

/// S23 · Settings (sheet 16), pushed from the library. Toggles and pickers write the
/// `AppSettings` keys the capture flow and export read. No account, no sign-in, no «rate us». The
/// first section opens the voluntary support tiers («Підтримати проєкт»; for a supporter
/// «HERO ♥ · Дякуємо за підтримку», their highest tier).
/// The scanning section and the processing quality are hidden without LiDAR (S27); the Mac
/// companion row appears when it exists.
struct SettingsScreen: View {
    @Environment(LibraryModel.self) private var library
    @Environment(\.deviceProbe) private var probe
    @Environment(\.openURL) private var openURL
    @Environment(SupportStore.self) private var support: SupportStore?

    @AppStorage(AppSettings.Key.autoCapture) private var autoCapture = AppSettings.Default.autoCapture
    @AppStorage(AppSettings.Key.shotHaptics) private var shotHaptics = AppSettings.Default.shotHaptics
    @AppStorage(AppSettings.Key.coverageTones) private var coverageTones = AppSettings.Default.coverageTones
    @AppStorage(AppSettings.Key.openCameraOnLaunch) private var openCameraOnLaunch = AppSettings.Default.openCameraOnLaunch
    @AppStorage(AppSettings.Key.processingQuality) private var quality = QualitySetting.default.rawValue
    @AppStorage(AppSettings.Key.exportPreset) private var exportPreset = ExportPresetSetting.default.rawValue
    @AppStorage(AppSettings.Key.units) private var units = AppSettings.Default.units

    @State private var showsOnboarding = false

    var body: some View {
        List {
            // First, so it is easy to find (the owner's decision of 2026-12-06): the offer with one
            // line under it, or the supporter's «HERO ♥ · Дякуємо за підтримку» (their highest tier).
            Section {
                SupportRow(tier: support?.highestTier, showsDetail: true, showsBadge: true)
            }

            if probe.canScan {
                Section {
                    Toggle(isOn: $autoCapture) { Text("Auto capture") }
                        .groupedListRow()
                    Toggle(isOn: $shotHaptics) { Text("Frame haptics") }
                        .groupedListRow()
                    Toggle(isOn: $coverageTones) { Text("Coverage tones") }
                        .groupedListRow()
                    Toggle(isOn: $openCameraOnLaunch) { Text("Open the camera at launch") }
                        .groupedListRow()
                } header: {
                    ListSectionHeader(Text("Scanning"))
                }
            }

            Section {
                if probe.canScan {
                    Picker(selection: $quality) {
                        ForEach(QualitySetting.allCases) { option in
                            Text(option.title).tag(option.rawValue)
                        }
                    } label: {
                        Text("Quality")
                    }
                    .groupedListRow()
                }
                Picker(selection: $exportPreset) {
                    ForEach(ExportPresetSetting.allCases) { option in
                        Text(option.title).tag(option.rawValue)
                    }
                } label: {
                    Text("Export preset")
                }
                .groupedListRow()
                Picker(selection: $units) {
                    ForEach(UnitsSetting.allCases) { option in
                        Text(verbatim: option.symbol).tag(option.rawValue)
                    }
                } label: {
                    Text("Units")
                }
                .groupedListRow()
            } header: {
                ListSectionHeader(probe.canScan ? Text("Processing and export") : Text("Export"))
            }

            Section {
                NavigationLink(value: LibraryRoute.storage) {
                    LabeledContent {
                        Text(verbatim: ScanFormat.bytes(library.totalUsage.total))
                            .monospacedDigit()
                    } label: {
                        Label { Text("Storage") } icon: { Image(systemName: "folder") }
                    }
                }
                .groupedListRow()
                NavigationLink(value: LibraryRoute.capabilities) {
                    Label { Text("Device capabilities") } icon: { Image(systemName: "iphone.gen3") }
                }
                .groupedListRow()
                NavigationLink(value: LibraryRoute.tips) {
                    Label { Text("Scanning tips") } icon: { Image(systemName: "questionmark.circle") }
                }
                .groupedListRow()
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                } label: {
                    Label { Text("Language") } icon: { Image(systemName: "globe") }
                }
                .groupedListRow()
                Button {
                    showsOnboarding = true
                } label: {
                    Label { Text("Introduction") } icon: { Image(systemName: "sparkles") }
                }
                .groupedListRow()
                NavigationLink(value: LibraryRoute.about) {
                    Label { Text("About") } icon: { Image(systemName: "chevron.left.forwardslash.chevron.right") }
                }
                .groupedListRow()
                NavigationLink(value: LibraryRoute.developerReport) {
                    Label { Text("Report for the developer") } icon: { Image(systemName: "ladybug") }
                }
                .groupedListRow()
            }
        }
        .groupedListStyle()
        .navigationTitle(Text("Settings"))
        .fullScreenCover(isPresented: $showsOnboarding) {
            OnboardingView(probe: probe) { showsOnboarding = false }
        }
    }
}
