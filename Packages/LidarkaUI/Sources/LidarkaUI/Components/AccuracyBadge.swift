import SwiftUI

/// The model's accuracy and how it was obtained (sheets 6, 13; S05, S16): «±2 мм · LiDAR + Mac ⓘ».
/// For `.lidarAgreement`, how closely the model follows the sensor: «±4 мм · медіана ⓘ», read out
/// as «Відповідність LiDAR».
public struct AccuracyBadge: View {
    public enum Method: Hashable, Sendable {
        case lidar, calibration, mac, lidarAndMac
        /// The median distance between the model and the LiDAR depth recorded during the scan:
        /// agreement with the sensor, not accuracy against a tape measure.
        case lidarAgreement

        var title: LocalizedStringResource {
            switch self {
            case .lidar: L10n.methodLiDAR
            case .calibration: L10n.methodCalibration
            case .mac: L10n.methodMac
            case .lidarAndMac: L10n.methodLiDARAndMac
            case .lidarAgreement: L10n.methodMedian
            }
        }

        /// What VoiceOver calls the number.
        var name: LocalizedStringResource {
            self == .lidarAgreement ? L10n.matchesLiDAR : L10n.accuracy
        }
    }

    let millimeters: Double
    let method: Method
    let onInfo: (() -> Void)?

    public init(millimeters: Double, method: Method, onInfo: (() -> Void)? = nil) {
        self.millimeters = millimeters
        self.method = method
        self.onInfo = onInfo
    }

    private var value: LocalizedStringResource {
        L10n.plusMinusMillimeters(millimeters.formatted(.number.precision(.fractionLength(0...1))))
    }

    public var body: some View {
        HStack(spacing: Spacing.x2) {
            HStack(spacing: Spacing.x2) {
                Text(value)
                    .font(Typography.footnoteEmphasized)
                    .monospacedDigit()
                    .foregroundStyle(.token(.fgOnAccent))
                    .padding(.horizontal, Spacing.x2)
                    .padding(.vertical, Spacing.x1)
                    .background(.token(.accent), in: .capsule)
                Text(method.title)
                    .font(Typography.footnote)
                    .foregroundStyle(.token(.fgSecondary))
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(method.name))
            .accessibilityValue(Text(verbatim: String(localized: value) + ", " + String(localized: method.title)))

            if let onInfo {
                Button(action: onInfo) {
                    Image(systemName: "info.circle")
                        .font(Typography.footnote)
                        .foregroundStyle(.token(.fgSecondary))
                        .frame(minWidth: ControlMetrics.touchTarget, minHeight: ControlMetrics.touchTarget)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(L10n.moreInfo))
            }
        }
    }
}

#Preview {
    VStack(alignment: .leading) {
        AccuracyBadge(millimeters: 2, method: .lidarAndMac) {}
        AccuracyBadge(millimeters: 1.5, method: .calibration)
        AccuracyBadge(millimeters: 4, method: .lidarAgreement) {}
    }
    .padding(Spacing.x4)
    .background(.token(.bgElevated))
}
