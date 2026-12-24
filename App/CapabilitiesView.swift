import LidarkaUI
import ScanCore
import SwiftUI

/// Settings › «Можливості пристрою»: what this device can do in Lidarka, per scan mode, with the
/// tier and the probe's raw facts. Onboarding card 3 shows the same rows (`DeviceCapabilityList`).
struct CapabilitiesView: View {
    let probe: DeviceProbe

    var body: some View {
        List {
            Section {
                DeviceCapabilityList(probe: probe)
                    .groupedListRow()
            } header: {
                ListSectionHeader(Text("Scan modes"))
            } footer: {
                Text(probe.capabilities.tier.summary)
                    .font(Typography.footnote)
                    .foregroundStyle(.token(.fgSecondary))
            }

            Section {
                LabeledContent {
                    Text(verbatim: probe.model)
                        .font(Typography.monoFootnote)
                        .foregroundStyle(.token(.fgSecondary))
                } label: {
                    Text("Model")
                }
                .groupedListRow()
                LabeledContent {
                    Text(verbatim: "iOS \(probe.systemVersion)")
                        .foregroundStyle(.token(.fgSecondary))
                } label: {
                    Text("System")
                }
                .groupedListRow()
                LabeledContent {
                    Text(probe.capabilities.tier.title)
                        .font(Typography.headline)
                } label: {
                    Text("Tier")
                }
                .groupedListRow()
            } header: {
                ListSectionHeader(Text("This device"))
            }
        }
        .groupedListStyle()
        .navigationTitle(Text("Device capabilities"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

extension DeviceTier {
    var title: LocalizedStringResource {
        switch self {
        case .full: "Full"
        case .lidar: "LiDAR"
        case .limited: "Limited"
        }
    }

    var summary: LocalizedStringResource {
        switch self {
        case .full: "Every scan mode, processed on this device."
        case .lidar: ScopedText.lidarTierSummary()
        case .limited: "No LiDAR: import, view, edit and export models, and AR."
        }
    }
}

extension CaptureMode {
    var title: LocalizedStringResource {
        switch self {
        case .object: "Object"
        case .quickLidar: "Quick LiDAR"
        case .area: "Area"
        case .room: "Room"
        case .photos: "From photos"
        }
    }

    var symbol: String {
        switch self {
        case .object: "cube"
        case .quickLidar: "dot.radiowaves.left.and.right"
        case .area: "square.dashed"
        case .room: "house"
        case .photos: "photo.on.rectangle.angled"
        }
    }
}

extension ModeAvailability {
    var title: LocalizedStringResource {
        switch self {
        case .available: "Available"
        case .captureOnly: ScopedText.captureOnlyTitle
        case .unavailable(.noLiDAR): "Needs LiDAR"
        case .unavailable(.noRoomPlan): "RoomPlan unsupported"
        case .unavailable(.noObjectCapture): "Object Capture unsupported"
        case .unavailable(.noPhotogrammetry): "Photos to 3D unsupported"
        case .unavailable(.notInRelease): "Not in this version"
        }
    }

    var symbol: String {
        switch self {
        case .available: "checkmark.circle.fill"
        case .captureOnly: "macbook"
        case .unavailable: "minus.circle"
        }
    }

    var isUsableHere: Bool {
        switch self {
        case .available, .captureOnly: true
        case .unavailable: false
        }
    }

    /// `DeviceCapabilityRow`'s ✓ / «частково» / «Недоступно».
    var rowStatus: DeviceCapabilityRow.Status {
        switch self {
        case .available: .available
        case .captureOnly: .partial
        case .unavailable: .unavailable
        }
    }

    /// The row's plain-words reason; none when the mode simply works.
    var explanation: Text? {
        switch self {
        case .available: nil
        case .captureOnly: Text(ScopedText.captureOnlyExplanation)
        case .unavailable(.noLiDAR): Text("Needs LiDAR")
        case .unavailable(.noRoomPlan): Text("This device doesn't support RoomPlan.")
        case .unavailable(.noObjectCapture): Text("This device doesn't support Object Capture.")
        case .unavailable(.noPhotogrammetry): Text("This device can't turn photos into a model.")
        // Never listed (`ReleaseScope.listedModes`).
        case .unavailable(.notInRelease): nil
        }
    }
}

extension Bundle {
    var marketingVersion: String { infoDictionary?["CFBundleShortVersionString"] as? String ?? "?" }
    var buildNumber: String { infoDictionary?["CFBundleVersion"] as? String ?? "?" }
}

#Preview("Full tier") {
    NavigationStack {
        CapabilitiesView(probe: DeviceProbe(
            model: "iPhone19,2", systemVersion: "27.2",
            capabilities: DeviceCapabilities(
                hasLiDAR: true, supportsObjectCapture: true, supportsRoomPlan: true, supportsNativeSplatRendering: true)))
    }
}

#Preview("Limited tier") {
    NavigationStack {
        CapabilitiesView(probe: DeviceProbe(
            model: "iPhone18,4", systemVersion: "27.2",
            capabilities: DeviceCapabilities(
                hasLiDAR: false, supportsObjectCapture: false, supportsRoomPlan: false, supportsNativeSplatRendering: true)))
    }
}
