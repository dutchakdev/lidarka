import SwiftUI

/// One feature of the device (sheet 1; S02, S23): ✓ / «частково» / «Недоступно», with an optional
/// explanation. Maps onto `ScanCore.ModeAvailability` in the app: available → `.available`,
/// capture here, process on Mac → `.partial`, unavailable → `.unavailable`.
public struct DeviceCapabilityRow: View {
    public enum Status: Hashable, Sendable {
        case available, partial, unavailable
    }

    let title: Text
    let systemImage: String
    let status: Status
    let explanation: Text?

    @Environment(\.dynamicTypeSize) private var typeSize

    public init(title: Text, systemImage: String, status: Status, explanation: Text? = nil) {
        self.title = title
        self.systemImage = systemImage
        self.status = status
        self.explanation = explanation
    }

    public var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.x2))
            : AnyLayout(HStackLayout(alignment: .center, spacing: Spacing.x3))
        layout {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.x3) {
                Image(systemName: systemImage)
                    .foregroundStyle(.token(status == .unavailable ? .fgTertiary : .fgPrimary))
                    .frame(minWidth: Spacing.x6)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.x1) {
                    title
                        .font(Typography.body)
                        .foregroundStyle(.token(status == .unavailable ? .fgSecondary : .fgPrimary))
                    if let explanation {
                        explanation
                            .font(Typography.footnote)
                            .foregroundStyle(.token(.fgSecondary))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            statusView
        }
        .padding(.vertical, Spacing.x3)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var statusView: some View {
        switch status {
        case .available:
            Image(systemName: "checkmark")
                .font(Typography.headline)
                .foregroundStyle(.token(.fgPrimary))
                .accessibilityLabel(Text(L10n.available))
        case .partial:
            Text(L10n.partial)
                .font(Typography.footnote)
                .foregroundStyle(.token(.fgSecondary))
                .padding(.horizontal, Spacing.x2)
                .padding(.vertical, Spacing.x1)
                .overlay(Capsule().strokeBorder(.token(.fgSecondary), lineWidth: 1))
        case .unavailable:
            Text(L10n.unavailable)
                .font(Typography.footnote)
                .foregroundStyle(.token(.fgTertiary))
        }
    }
}

#Preview {
    VStack(spacing: 0) {
        DeviceCapabilityRow(title: Text(verbatim: "Об'єкт"), systemImage: "cube", status: .available)
        DeviceCapabilityRow(title: Text(verbatim: "Максимум на Mac"), systemImage: "laptopcomputer", status: .partial,
                            explanation: Text(verbatim: "Потрібен Mac з Apple silicon поруч"))
        DeviceCapabilityRow(title: Text(verbatim: "Приміщення"), systemImage: "house", status: .unavailable)
    }
    .padding(.horizontal, Spacing.x4)
    .background(.token(.bgElevated))
}
