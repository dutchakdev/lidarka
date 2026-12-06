import SwiftUI

/// Live feedback over the camera (sheets 7, 8, 9, 19; S09, S12, S13): an icon and up to three words.
/// HUD components cap Dynamic Type at XXXL (brief §11) and offer the Large Content Viewer instead.
public struct FeedbackChip: View {
    public enum Kind: Sendable {
        /// A hint on glass: «Підлаштуй рамку».
        case info
        /// Orange with dark text: «Повільніше», «Понад 2 м — краще Швидкий LiDAR».
        case warning
        /// Capture is held until this is fixed: «Повернись туди, де зупинився».
        case blocking
    }

    let kind: Kind
    let title: Text
    let systemImage: String

    public init(_ kind: Kind, title: Text, systemImage: String) {
        self.kind = kind
        self.title = title
        self.systemImage = systemImage
    }

    public var body: some View {
        let label = Label { title } icon: { Image(systemName: systemImage) }
            .font(Typography.subheadlineEmphasized)
            .lineLimit(2)
            .multilineTextAlignment(.center)
            .foregroundStyle(.token(foreground))
            .padding(.horizontal, Spacing.x4)
            .padding(.vertical, Spacing.x2)
            .frame(minHeight: ControlMetrics.touchTarget)

        Group {
            switch kind {
            case .info: label.captureGlass(in: Capsule())
            case .warning: label.background(.token(.stateWarningFill), in: .capsule)
            case .blocking: label.background(.token(.accent), in: .rect(cornerRadius: Radius.card))
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityShowsLargeContentViewer()
        .accessibilityElement(children: .combine)
    }

    private var foreground: ColorToken {
        switch kind {
        case .info: .fgPrimary
        case .warning: .fgOnWarning
        case .blocking: .fgOnAccent
        }
    }
}

/// A counter on glass over the camera (sheets 8, 11, 19): «Прохід 1 з 3», «84 / 200», «● 0:32»,
/// or a line the app words itself («16 кадрів»). Digits are monospaced so the chip does not jitter
/// while counting.
public struct HUDCounter: View {
    public enum Value: Hashable, Sendable {
        case pass(current: Int, total: Int)
        case frames(captured: Int, target: Int)
        case elapsed(seconds: Int)
        /// Localized by the caller, with plurals: «16 кадрів», «ще 30 до ліміту». VoiceOver reads
        /// `accessibilityLabel`.
        case text(String, accessibilityLabel: String)
    }

    let value: Value

    public init(_ value: Value) {
        self.value = value
    }

    public var body: some View {
        HStack(spacing: Spacing.x2) {
            switch value {
            case .pass(let current, let total):
                PassDots(current: current, total: total)
                Text(L10n.pass(current, of: total))
            case .frames(let captured, let target):
                Text(verbatim: "\(captured.formatted()) / \(target.formatted())")
            case .elapsed(let seconds):
                Circle().fill(.token(.fgPrimary)).frame(width: Spacing.x2, height: Spacing.x2)
                Text(verbatim: Duration.seconds(seconds).formatted(.time(pattern: .minuteSecond)))
            case .text(let text, _):
                Text(verbatim: text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .font(Typography.subheadlineEmphasized)
        .monospacedDigit()
        .foregroundStyle(.token(.fgPrimary))
        .padding(.horizontal, Spacing.x4)
        .frame(minHeight: ControlMetrics.touchTarget - Spacing.x1)
        .captureGlass(in: Capsule())
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityShowsLargeContentViewer()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: accessibilityText))
        .accessibilityAddTraits(.updatesFrequently)
    }

    private var accessibilityText: String {
        switch value {
        case .pass(let current, let total): String(localized: L10n.pass(current, of: total))
        case .frames(let captured, let target): String(localized: L10n.frames(captured, of: target))
        case .text(_, let accessibilityLabel): accessibilityLabel
        case .elapsed(let seconds):
            String(localized: L10n.recording) + ", "
                + Duration.seconds(seconds).formatted(.units(allowed: [.minutes, .seconds], width: .wide))
        }
    }
}

/// «●○○»: passes done and to go.
private struct PassDots: View {
    let current: Int
    let total: Int

    var body: some View {
        HStack(spacing: Spacing.x1 / 2) {
            ForEach(0..<max(total, 0), id: \.self) { index in
                Circle()
                    .fill(.token(index < current ? .fgPrimary : .fgTertiary))
                    .frame(width: Spacing.x2, height: Spacing.x2)
            }
        }
        .accessibilityHidden(true)
    }
}

#Preview {
    VStack(spacing: Spacing.x4) {
        FeedbackChip(.warning, title: Text(verbatim: "Повільніше"), systemImage: "gauge.with.dots.needle.33percent")
        FeedbackChip(.info, title: Text(verbatim: "Підлаштуй рамку"), systemImage: "cube")
        FeedbackChip(.blocking, title: Text(verbatim: "Повернись туди, де зупинився"), systemImage: "xmark.circle")
        HStack {
            HUDCounter(.pass(current: 1, total: 3))
            Spacer()
            HUDCounter(.frames(captured: 84, target: 200))
        }
        HUDCounter(.elapsed(seconds: 32))
    }
    .padding(Spacing.x4)
    .background(.token(.bgCapture))
    .captureTheme()
}
