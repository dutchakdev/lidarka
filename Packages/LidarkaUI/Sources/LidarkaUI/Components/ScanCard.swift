import SwiftUI

/// A scan in the library grid (sheets 3, 5; S04, S27): preview, status badge, title, meta line and,
/// while processing, a progress strip. VoiceOver reads it as one element.
public struct ScanCard<Preview: View>: View {
    let title: Text
    let meta: Text
    let status: StatusBadge.Status?
    let progress: Double?
    let preview: Preview

    /// - Parameters:
    ///   - meta: date, size, page count… («Сьогодні 14:32 · 2,1 ГБ»); digits are monospaced.
    ///   - progress: 0...1 while processing, else `nil`.
    ///   - preview: drawn over `bg.secondary` in a 4:3 frame.
    public init(
        title: Text, meta: Text, status: StatusBadge.Status? = nil, progress: Double? = nil,
        @ViewBuilder preview: () -> Preview
    ) {
        self.title = title
        self.meta = meta
        self.status = status
        self.progress = progress
        self.preview = preview()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle()
                .fill(.token(.bgSecondary))
                .aspectRatio(4 / 3, contentMode: .fit)
                .overlay { preview }
                .overlay(alignment: .topLeading) {
                    if let status {
                        StatusBadge(status).padding(Spacing.x2)
                    }
                }
                .clipped()

            VStack(alignment: .leading, spacing: Spacing.x1) {
                title
                    .font(Typography.headline)
                    .foregroundStyle(.token(.fgPrimary))
                    .lineLimit(3)
                meta
                    .font(Typography.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(.token(.fgSecondary))
                if let progress {
                    LinearProgressBar(value: progress).padding(.top, Spacing.x2)
                }
            }
            .padding(Spacing.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(.token(.bgElevated))
        .clipShape(.rect(cornerRadius: Radius.card))
        .accessibilityElement(children: .combine)
    }
}

extension ScanCard where Preview == EmptyView {
    public init(title: Text, meta: Text, status: StatusBadge.Status? = nil, progress: Double? = nil) {
        self.init(title: title, meta: meta, status: status, progress: progress) { EmptyView() }
    }
}

/// The card's loading placeholder (sheet 5). The shimmer stops under Reduce Motion.
public struct SkeletonCard: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.tokenTheme) private var theme
    @State private var phase: CGFloat = 0

    public init() {}

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle()
                .fill(.token(.bgSecondary))
                .aspectRatio(4 / 3, contentMode: .fit)
            VStack(alignment: .leading, spacing: Spacing.x2) {
                bar(trailing: Spacing.x10)
                bar(trailing: Spacing.x12 + Spacing.x8)
            }
            .padding(Spacing.cardPadding)
        }
        .background(.token(.bgElevated))
        .overlay {
            if !reduceMotion { shimmer }
        }
        .clipShape(.rect(cornerRadius: Radius.card))
        .accessibilityElement()
        .accessibilityLabel(Text(L10n.loading))
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(Motion.shimmer) { phase = 1 }
        }
    }

    private func bar(trailing: CGFloat) -> some View {
        HStack(spacing: 0) {
            Capsule().fill(.token(.bgSecondary)).frame(height: Spacing.x3)
            Spacer(minLength: trailing)
        }
    }

    private var shimmer: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            LinearGradient(
                colors: [.clear, Color(.bgElevated, theme: theme).opacity(0.7), .clear],
                startPoint: .leading, endPoint: .trailing)
                .frame(width: width * 0.6)
                .offset(x: -width * 0.6 + phase * width * 1.6)
        }
        .allowsHitTesting(false)
    }
}

#Preview {
    LazyVGrid(columns: [GridItem(spacing: Spacing.gridGap), GridItem()], spacing: Spacing.gridGap) {
        ScanCard(title: Text(verbatim: "Голова, етюд"), meta: Text(verbatim: "Сьогодні 14:32 · 2,1 ГБ"),
                 status: .processing(percent: 42), progress: 0.42) {
            LidarDotsIllustration().padding(Spacing.x4)
        }
        ScanCard(title: Text(verbatim: "Керамічна ваза"), meta: Text(verbatim: "18 лист · 86 МБ"), status: .maximumOnMac)
        SkeletonCard()
        SkeletonCard()
    }
    .padding(Spacing.screenMargin)
    .background(.token(.bgPrimary))
}
