import SwiftUI

/// The status of a scan on its card (sheets 3, 5).
public struct StatusBadge: View {
    public enum Status: Hashable, Sendable {
        /// «Обробляється 42 %».
        case processing(percent: Int)
        /// «У черзі»: waiting for processing (reprocess requested, the queue has not started it).
        case queued
        /// «Максимум · Mac»: processed at the highest quality on the user's Mac.
        case maximumOnMac
        /// «Тільки сирі дані»: dashed outline, nothing processed yet.
        case rawOnly
        /// «Помилка».
        case failed
        /// «Імпорт».
        case imported
        /// «Демо».
        case demo
    }

    let status: Status

    public init(_ status: Status) {
        self.status = status
    }

    public var body: some View {
        Text(title)
            .font(Typography.footnoteEmphasized)
            .monospacedDigit()
            .lineLimit(2)
            .foregroundStyle(.token(foreground))
            .padding(.horizontal, Spacing.x2)
            .padding(.vertical, Spacing.x1)
            .background {
                switch status {
                case .rawOnly:
                    Capsule().strokeBorder(.token(.fgSecondary), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                case .maximumOnMac:
                    Capsule().fill(.token(.accent))
                default:
                    Capsule().fill(.token(.bgElevated))
                }
            }
    }

    private var title: LocalizedStringResource {
        switch status {
        case .processing(let percent): L10n.processing(percent)
        case .queued: L10n.queued
        case .maximumOnMac: L10n.maximumOnMac
        case .rawOnly: L10n.rawOnly
        case .failed: L10n.failed
        case .imported: L10n.imported
        case .demo: L10n.demo
        }
    }

    private var foreground: ColorToken {
        switch status {
        case .maximumOnMac: .fgOnAccent
        case .rawOnly: .fgSecondary
        case .failed: .stateDanger
        default: .fgPrimary
        }
    }

    /// Every status, for the gallery and the tests.
    public static let samples: [Status] = [.processing(percent: 42), .queued, .maximumOnMac, .rawOnly, .failed, .imported, .demo]
}

#Preview {
    VStack(alignment: .leading, spacing: Spacing.x2) {
        ForEach(StatusBadge.samples, id: \.self) { StatusBadge($0) }
    }
    .padding(Spacing.x4)
    .background(.token(.bgSecondary))
}
