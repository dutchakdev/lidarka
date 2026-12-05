import SwiftUI

/// An empty screen with a way forward (sheet 5; S04, S27): illustration, title, one or two
/// sentences, actions. The default illustration is the brand's dot vase.
public struct EmptyState<Illustration: View, Actions: View>: View {
    let title: Text
    let message: Text
    let illustration: Illustration
    let actions: Actions

    public init(
        title: Text, message: Text,
        @ViewBuilder illustration: () -> Illustration,
        @ViewBuilder actions: () -> Actions
    ) {
        self.title = title
        self.message = message
        self.illustration = illustration()
        self.actions = actions()
    }

    public var body: some View {
        VStack(spacing: Spacing.x6) {
            illustration
                .frame(maxWidth: ControlMetrics.illustration)
                .accessibilityHidden(true)
            VStack(spacing: Spacing.x2) {
                title
                    .font(Typography.title3)
                    .foregroundStyle(.token(.fgPrimary))
                message
                    .font(Typography.body)
                    .foregroundStyle(.token(.fgSecondary))
            }
            .multilineTextAlignment(.center)
            .accessibilityElement(children: .combine)
            actions
        }
        .padding(.horizontal, Spacing.screenMarginWide)
        .frame(maxWidth: .infinity)
    }
}

extension EmptyState where Illustration == LidarDotsIllustration {
    public init(title: Text, message: Text, @ViewBuilder actions: () -> Actions) {
        self.init(title: title, message: message, illustration: { LidarDotsIllustration() }, actions: actions)
    }
}

extension EmptyState where Illustration == LidarDotsIllustration, Actions == EmptyView {
    public init(title: Text, message: Text) {
        self.init(title: title, message: message, illustration: { LidarDotsIllustration() }, actions: { EmptyView() })
    }
}

#Preview {
    EmptyState(
        title: Text(verbatim: "Зроби перший скан"),
        message: Text(verbatim: "Постав предмет на стіл і обійди його по колу. Близько 5 хвилин.")
    ) {
        ScanButton {}
    }
    .padding(.vertical, Spacing.x8)
    .background(.token(.bgPrimary))
}
