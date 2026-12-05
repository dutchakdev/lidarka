import SwiftUI

/// Where the space goes (sheets 6, 16; S05, S24): a segmented bar plus a legend. Raw data is hatched,
/// so the segments differ by pattern as well as by shade. The legend carries the numbers for VoiceOver.
public struct StorageMeter: View {
    public enum Kind: Hashable, Sendable {
        case models, rawData, cache
    }

    public struct Segment: Identifiable {
        public let kind: Kind
        public let bytes: Int64
        let label: Text?

        public var id: Kind { kind }

        /// - Parameter label: overrides the default («Моделі», «Сирі дані», «Кеш»), e.g. «Модель» on S05.
        public init(_ kind: Kind, bytes: Int64, label: Text? = nil) {
            self.kind = kind
            self.bytes = bytes
            self.label = label
        }
    }

    public enum Legend: Sendable {
        /// One row per segment (S24).
        case list
        /// One line under the bar, the total at the end (S05).
        case inline
    }

    let segments: [Segment]
    let capacity: Int64?
    let legend: Legend

    /// - Parameter capacity: the whole bar; `nil` makes the segments fill it.
    public init(segments: [Segment], capacity: Int64? = nil, legend: Legend = .list) {
        self.segments = segments
        self.capacity = capacity
        self.legend = legend
    }

    private var used: Int64 { segments.reduce(0) { $0 + max($1.bytes, 0) } }
    private var total: Int64 { max(capacity ?? used, 1) }

    public var body: some View {
        VStack(alignment: .leading, spacing: Spacing.x3) {
            bar
            switch legend {
            case .list: listLegend
            case .inline: inlineLegend
            }
        }
    }

    private var bar: some View {
        GeometryReader { proxy in
            HStack(spacing: 1) {
                ForEach(segments) { segment in
                    StorageFill(kind: segment.kind)
                        .frame(width: proxy.size.width * CGFloat(max(segment.bytes, 0)) / CGFloat(total))
                }
                Spacer(minLength: 0)
            }
        }
        .frame(height: ControlMetrics.storageBar)
        .background(.token(.bgSecondary))
        .clipShape(.capsule)
        .accessibilityHidden(true)
    }

    private var listLegend: some View {
        VStack(alignment: .leading, spacing: Spacing.x2) {
            ForEach(segments) { segment in
                HStack(spacing: Spacing.x2) {
                    StorageSwatch(kind: segment.kind)
                    title(of: segment)
                    Spacer(minLength: Spacing.x2)
                    Text(segment.bytes, format: .byteCount(style: .file))
                        .monospacedDigit()
                }
                .font(Typography.footnote)
                .foregroundStyle(.token(.fgPrimary))
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var inlineLegend: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Spacing.x3) {
                inlineItems
                Spacer(minLength: Spacing.x2)
                totalText
            }
            VStack(alignment: .leading, spacing: Spacing.x1) {
                inlineItems
                totalText
            }
        }
        .font(Typography.footnote)
        .foregroundStyle(.token(.fgPrimary))
    }

    private var inlineItems: some View {
        ForEach(segments) { segment in
            HStack(spacing: Spacing.x1) {
                StorageSwatch(kind: segment.kind)
                title(of: segment)
                Text(segment.bytes, format: .byteCount(style: .file)).monospacedDigit()
            }
            .accessibilityElement(children: .combine)
        }
    }

    private var totalText: some View {
        Text(used, format: .byteCount(style: .file))
            .monospacedDigit()
            .foregroundStyle(.token(.fgSecondary))
    }

    private func title(of segment: Segment) -> Text {
        if let label = segment.label { return label }
        switch segment.kind {
        case .models: return Text(L10n.models)
        case .rawData: return Text(L10n.rawData)
        case .cache: return Text(L10n.cache)
        }
    }
}

private struct StorageFill: View {
    let kind: StorageMeter.Kind

    var body: some View {
        switch kind {
        case .models: Rectangle().fill(.token(.fgPrimary))
        case .rawData: HatchPattern(line: .fgSecondary, background: .separator)
        case .cache: Rectangle().fill(.token(.strokeSubtle))
        }
    }
}

private struct StorageSwatch: View {
    let kind: StorageMeter.Kind
    @ScaledMetric(relativeTo: .footnote) private var side = Spacing.x3

    var body: some View {
        StorageFill(kind: kind)
            .frame(width: side, height: side)
            .clipShape(.rect(cornerRadius: Radius.swatch))
            .accessibilityHidden(true)
    }
}

#Preview {
    VStack(spacing: Spacing.x8) {
        StorageMeter(segments: [
            .init(.models, bytes: 2_800_000_000), .init(.rawData, bytes: 8_800_000_000), .init(.cache, bytes: 1_000_000_000),
        ], capacity: 16_000_000_000)
        StorageMeter(segments: [
            .init(.models, bytes: 86_000_000, label: Text(verbatim: "Модель")), .init(.rawData, bytes: 1_100_000_000),
        ], legend: .inline)
    }
    .padding(Spacing.x4)
    .background(.token(.bgElevated))
}
