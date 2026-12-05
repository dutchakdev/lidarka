import SwiftUI

/// The floating capsule at the bottom of the library (sheets 3, 5): «Сканувати», or «Імпортувати»
/// in the limited mode (S27). 64 pt tall, in the lower third, within reach of one hand.
public struct ScanButton: View {
    public enum Kind: Sendable {
        /// «Сканувати»: `accent`, the library's main action.
        case scan
        /// «Імпортувати»: `bg.elevated`, for devices without LiDAR (S27).
        case importModels
    }

    let kind: Kind
    let action: () -> Void

    public init(_ kind: Kind = .scan, action: @escaping () -> Void) {
        self.kind = kind
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Label {
                Text(kind == .scan ? L10n.scan : L10n.importModels)
            } icon: {
                Image(systemName: kind == .scan ? "viewfinder" : "square.and.arrow.down")
            }
            .font(Typography.headline)
            .multilineTextAlignment(.center)
        }
        .buttonStyle(FloatingCapsuleStyle(isProminent: kind == .scan))
    }
}

private struct FloatingCapsuleStyle: ButtonStyle {
    let isProminent: Bool

    func makeBody(configuration: Configuration) -> some View {
        FloatingCapsule(isProminent: isProminent, label: configuration.label, isPressed: configuration.isPressed)
    }
}

private struct FloatingCapsule: View {
    let isProminent: Bool
    let label: ButtonStyleConfiguration.Label
    let isPressed: Bool

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        label
            .foregroundStyle(.token(foreground))
            .padding(.horizontal, Spacing.x6)
            .frame(minHeight: ControlMetrics.scanButtonHeight)
            .background(.token(fill), in: .capsule)
            .elevation(Elevation.floating)
            .scaleEffect(isPressed && !reduceMotion ? 0.97 : 1)
            .contentShape(.capsule)
            .animation(reduceMotion ? nil : Motion.snappy, value: isPressed)
    }

    private var fill: ColorToken {
        guard isEnabled else { return .bgSecondary }
        if isProminent { return isPressed ? .accentPressed : .accent }
        return isPressed ? .bgSecondary : .bgElevated
    }

    private var foreground: ColorToken {
        guard isEnabled else { return .fgTertiary }
        return isProminent ? .fgOnAccent : .fgPrimary
    }
}

#Preview {
    VStack(spacing: Spacing.x6) {
        ScanButton {}
        ScanButton(.importModels) {}
    }
    .padding(Spacing.x8)
    .background(.token(.bgPrimary))
}
