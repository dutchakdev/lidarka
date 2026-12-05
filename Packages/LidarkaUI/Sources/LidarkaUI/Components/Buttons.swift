import SwiftUI

/// The app's buttons (sheets 1, 2, 9, 16). Pressed and disabled come from SwiftUI
/// (`configuration.isPressed`, `.disabled(_:)`); loading is a parameter.
///
///     Button("Далі") { … }.buttonStyle(.primary)
///     Button("Звільнити") { … }.buttonStyle(.secondary(size: .compact))
///     Button { … } label: { Image(systemName: "xmark") }.buttonStyle(.circleIcon)
///
/// While loading, the label hides behind a spinner and taps are ignored; also pass
/// `.disabled(true)` so VoiceOver cannot activate it.
public struct LidarkaButtonStyle: ButtonStyle {
    public enum Kind: Sendable {
        /// Capsule in `accent`: the one main action of a screen.
        case primary
        /// Capsule in `bg.secondary`.
        case secondary
        /// Text in `state.danger` («Скасувати зйомку», sheet 9).
        case destructive
        /// Text in `fg.primary` («До бібліотеки», sheet 2).
        case text
        /// A 44 pt circle with an icon; Liquid Glass in the capture theme.
        case circleIcon
    }

    public enum Size: Sendable {
        /// 52 pt tall, full width up to `LayoutMetrics.readableWidth` (a wide iPad gets a centred
        /// button, not a bar across the screen).
        case regular
        /// 32 pt tall, hugging its label, padded to a 44 pt touch target.
        case compact
    }

    let kind: Kind
    let size: Size
    let isLoading: Bool

    public init(_ kind: Kind, size: Size = .regular, isLoading: Bool = false) {
        self.kind = kind
        self.size = size
        self.isLoading = isLoading
    }

    public func makeBody(configuration: Configuration) -> some View {
        ButtonBody(kind: kind, size: size, isLoading: isLoading,
                   label: configuration.label, isPressed: configuration.isPressed)
    }
}

extension ButtonStyle where Self == LidarkaButtonStyle {
    public static var primary: Self { LidarkaButtonStyle(.primary) }
    public static func primary(size: LidarkaButtonStyle.Size = .regular, isLoading: Bool = false) -> Self {
        LidarkaButtonStyle(.primary, size: size, isLoading: isLoading)
    }
    public static var secondary: Self { LidarkaButtonStyle(.secondary) }
    public static func secondary(size: LidarkaButtonStyle.Size = .regular, isLoading: Bool = false) -> Self {
        LidarkaButtonStyle(.secondary, size: size, isLoading: isLoading)
    }
    public static var destructive: Self { LidarkaButtonStyle(.destructive) }
    public static var text: Self { LidarkaButtonStyle(.text) }
    public static var circleIcon: Self { LidarkaButtonStyle(.circleIcon) }
}

private struct ButtonBody: View {
    let kind: LidarkaButtonStyle.Kind
    let size: LidarkaButtonStyle.Size
    let isLoading: Bool
    let label: ButtonStyleConfiguration.Label
    let isPressed: Bool

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.tokenTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            switch kind {
            case .primary, .secondary: capsule
            case .destructive, .text: textOnly
            case .circleIcon: CircleIconBody(label: label, isPressed: isPressed)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            }
        }
        .accessibilityValue(isLoading ? Text(L10n.loading) : Text(verbatim: ""))
    }

    private var capsule: some View {
        label
            .font(size == .regular ? Typography.headline : Typography.subheadlineEmphasized)
            .multilineTextAlignment(.center)
            .foregroundStyle(.token(foreground))
            .opacity(isLoading ? 0 : 1)
            .overlay {
                if isLoading {
                    ProgressView().tint(Color(foreground, theme: theme))
                }
            }
            .padding(.horizontal, size == .regular ? Spacing.x6 : Spacing.x4)
            .padding(.vertical, Spacing.x2)
            .frame(
                maxWidth: size == .regular ? LayoutMetrics.readableWidth : nil,
                minHeight: size == .regular ? ControlMetrics.buttonHeight : ControlMetrics.compactHeight)
            .background(.token(fill), in: .capsule)
            .padding(.vertical, touchPadding)
            .contentShape(.rect)
            .allowsHitTesting(!isLoading)
            .animation(reduceMotion ? nil : Motion.snappy, value: isPressed)
    }

    /// Invisible padding that grows a compact capsule to the 44 pt touch target.
    private var touchPadding: CGFloat {
        size == .compact ? (ControlMetrics.touchTarget - ControlMetrics.compactHeight) / 2 : 0
    }

    private var textOnly: some View {
        label
            .font(Typography.headline)
            .multilineTextAlignment(.center)
            .foregroundStyle(.token(foreground))
            .opacity(isPressed ? 0.6 : 1)
            .padding(.horizontal, Spacing.x4)
            .frame(minHeight: ControlMetrics.touchTarget)
            .contentShape(.rect)
    }

    private var fill: ColorToken {
        switch kind {
        case .primary:
            guard isEnabled else { return .bgSecondary }
            return isPressed ? .accentPressed : .accent
        default:
            guard isEnabled else { return .bgSecondary }
            return isPressed ? .separator : .bgSecondary
        }
    }

    private var foreground: ColorToken {
        guard isEnabled else { return .fgTertiary }
        switch kind {
        case .primary: return .fgOnAccent
        case .destructive: return .stateDanger
        default: return .fgPrimary
        }
    }
}

private struct CircleIconBody: View {
    let label: ButtonStyleConfiguration.Label
    let isPressed: Bool

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.tokenTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var diameter = ControlMetrics.circleIcon

    var body: some View {
        let icon = label
            .font(Typography.headline)
            .foregroundStyle(.token(isEnabled ? .fgPrimary : .fgTertiary))
            .frame(width: max(diameter, ControlMetrics.circleIcon), height: max(diameter, ControlMetrics.circleIcon))

        Group {
            if theme == .capture {
                icon.captureGlass(in: Circle(), interactive: true)
            } else {
                icon
                    .background(.token(isPressed ? .bgSecondary : .bgElevated), in: .circle)
                    .elevation(Elevation.raised)
            }
        }
        .scaleEffect(isPressed && !reduceMotion ? 0.92 : 1)
        .contentShape(.circle)
        .accessibilityShowsLargeContentViewer()
        .animation(reduceMotion ? nil : Motion.snappy, value: isPressed)
    }
}

#Preview("Light") {
    ButtonsPreview()
}

#Preview("Capture") {
    ButtonsPreview()
        .captureTheme()
}

private struct ButtonsPreview: View {
    var body: some View {
        VStack(spacing: Spacing.x3) {
            Button {} label: { Text(verbatim: "Далі") }.buttonStyle(.primary)
            Button {} label: { Text(verbatim: "Далі") }.buttonStyle(.primary(isLoading: true)).disabled(true)
            Button {} label: { Text(verbatim: "Завершити прохід") }.buttonStyle(.secondary)
            Button {} label: { Text(verbatim: "Звільнити") }.buttonStyle(.secondary(size: .compact))
            Button {} label: { Text(verbatim: "Скасувати зйомку") }.buttonStyle(.destructive)
            Button {} label: { Image(systemName: "xmark") }.buttonStyle(.circleIcon)
        }
        .padding(Spacing.screenMargin)
        .background(.token(.bgPrimary))
    }
}
