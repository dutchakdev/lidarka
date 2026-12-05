import ScanCore
import SwiftUI

/// The S0 shell: what this device can do in Lidarka. It is replaced by the library (S04) once
/// capture lands; the probe and the rules stay.
struct CapabilitiesView: View {
    let probe: DeviceProbe

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("Model", value: probe.model)
                    LabeledContent("System", value: "iOS \(probe.systemVersion)")
                    LabeledContent("Tier") {
                        Text(probe.capabilities.tier.title)
                            .fontWeight(.semibold)
                            .foregroundStyle(.tint)
                    }
                } header: {
                    Text("This device")
                } footer: {
                    Text(probe.capabilities.tier.summary)
                }

                Section {
                    ForEach(CaptureMode.allCases, id: \.self) { mode in
                        ModeRow(mode: mode, availability: probe.capabilities.availability(of: mode))
                    }
                } header: {
                    Text("Scan modes")
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Free · No account · Nothing leaves your device")
                        Text("Version \(Bundle.main.marketingVersion) (\(Bundle.main.buildNumber))")
                            .monospacedDigit()
                    }
                }
            }
            .navigationTitle(Text(verbatim: "Lidarka"))
            .internalToolsMenu()
        }
    }
}

private struct ModeRow: View {
    let mode: CaptureMode
    let availability: ModeAvailability

    var body: some View {
        LabeledContent {
            Label(availability.title, systemImage: availability.symbol)
                .labelStyle(.titleAndIcon)
                .foregroundStyle(availability.isUsableHere ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
        } label: {
            Label(mode.title, systemImage: mode.symbol)
        }
        .accessibilityElement(children: .combine)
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
        case .lidar: "Quick LiDAR here; objects are captured here and processed on your Mac."
        case .limited: "No LiDAR: view, import and export models."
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
        }
    }

    var symbol: String {
        switch self {
        case .object: "cube"
        case .quickLidar: "dot.radiowaves.left.and.right"
        case .area: "square.dashed"
        case .room: "house"
        }
    }
}

extension ModeAvailability {
    var title: LocalizedStringResource {
        switch self {
        case .available: "Available"
        case .captureOnly: "Capture here, process on Mac"
        case .unavailable(.noLiDAR): "Needs LiDAR"
        case .unavailable(.noRoomPlan): "RoomPlan unsupported"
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
}

extension Bundle {
    var marketingVersion: String { infoDictionary?["CFBundleShortVersionString"] as? String ?? "?" }
    var buildNumber: String { infoDictionary?["CFBundleVersion"] as? String ?? "?" }
}

#Preview("Full tier") {
    CapabilitiesView(probe: DeviceProbe(
        model: "iPhone19,2", systemVersion: "27.2",
        capabilities: DeviceCapabilities(
            hasLiDAR: true, supportsObjectCapture: true, supportsRoomPlan: true, supportsNativeSplatRendering: true)))
}

#Preview("Limited tier") {
    CapabilitiesView(probe: DeviceProbe(
        model: "iPhone18,4", systemVersion: "27.2",
        capabilities: DeviceCapabilities(
            hasLiDAR: false, supportsObjectCapture: false, supportsRoomPlan: false, supportsNativeSplatRendering: true)))
}
