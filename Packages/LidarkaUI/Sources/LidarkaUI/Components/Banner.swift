import SwiftUI

/// A non-blocking message with an optional action (sheets 5, 9; S04, S27, S29): «Відновили обробку · OK»,
/// «Вільно 1,8 ГБ · Звільнити», the `serious` thermal banner over the camera. The kind sets the
/// icon and its colour; the text stays `fg.primary` / `fg.secondary`.
public struct Banner: View {
    public enum Kind: Sendable {
        case info, warning, success, danger
    }

    let kind: Kind
    let title: Text
    let message: Text?
    let systemImage: String?
    let actionTitle: Text?
    let action: (() -> Void)?

    @Environment(\.dynamicTypeSize) private var typeSize

    public init(
        _ kind: Kind, title: Text, message: Text? = nil, systemImage: String? = nil,
        actionTitle: Text? = nil, action: (() -> Void)? = nil
    ) {
        self.kind = kind
        self.title = title
        self.message = message
        self.systemImage = systemImage
        self.actionTitle = actionTitle
        self.action = action
    }

    public var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.x3))
            : AnyLayout(HStackLayout(alignment: .center, spacing: Spacing.x3))
        layout {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.x3) {
                Image(systemName: systemImage ?? kind.defaultSymbol)
                    .font(Typography.headline)
                    .foregroundStyle(.token(kind.token))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Spacing.x1) {
                    title
                        .font(Typography.subheadlineEmphasized)
                        .foregroundStyle(.token(.fgPrimary))
                    if let message {
                        message
                            .font(Typography.footnote)
                            .monospacedDigit()
                            .foregroundStyle(.token(.fgSecondary))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let actionTitle, let action {
                Button(action: action) { actionTitle }
                    .buttonStyle(.secondary(size: .compact))
            }
        }
        .padding(.horizontal, Spacing.x4)
        .padding(.vertical, Spacing.x3)
        .background(.token(.bgElevated), in: .rect(cornerRadius: Radius.card))
        .accessibilityElement(children: .contain)
    }
}

extension Banner.Kind {
    var token: ColorToken {
        switch self {
        case .info: .stateInfo
        case .warning: .stateWarning
        case .success: .stateSuccess
        case .danger: .stateDanger
        }
    }

    var defaultSymbol: String {
        switch self {
        case .info: "info.circle"
        case .warning: "exclamationmark.triangle"
        case .success: "checkmark.circle"
        case .danger: "xmark.circle"
        }
    }
}

#Preview {
    VStack(spacing: Spacing.x3) {
        Banner(.info, title: Text(verbatim: "Відновили обробку"),
               message: Text(verbatim: "«Голова, етюд» продовжується з 42 %"), systemImage: "arrow.counterclockwise",
               actionTitle: Text(verbatim: "OK")) {}
        Banner(.warning, title: Text(verbatim: "Вільно 1,8 ГБ"), message: Text(verbatim: "Сирі дані займають 9,4 ГБ"),
               actionTitle: Text(verbatim: "Звільнити")) {}
        Banner(.danger, title: Text(verbatim: "Формат не підтримується"))
        Banner(.success, title: Text(verbatim: "Збережено у Files"))
    }
    .padding(Spacing.screenMargin)
    .background(.token(.bgPrimary))
}
