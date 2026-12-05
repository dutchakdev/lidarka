import SwiftUI

/// The stages of processing a scan (sheet 12; S15).
public enum ProcessingStage: Int, CaseIterable, Comparable, Sendable {
    case frames, reconstruction, textures, saving

    public var title: LocalizedStringResource {
        switch self {
        case .frames: L10n.stageFrames
        case .reconstruction: L10n.stageReconstruction
        case .textures: L10n.stageTextures
        case .saving: L10n.stageSaving
        }
    }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// Linear stages with the current one's percent and time left (sheet 12): «Реконструкція · 42 % · ~3 хв».
/// From XXL type the bars give way to a list, so the stage names never truncate.
public struct ProgressStages: View {
    let stage: ProcessingStage
    let progress: Double
    let remaining: Duration?

    @Environment(\.dynamicTypeSize) private var typeSize

    /// - Parameters:
    ///   - progress: 0...1 within the current stage.
    ///   - remaining: time left for the whole run, if known.
    public init(stage: ProcessingStage, progress: Double, remaining: Duration? = nil) {
        self.stage = stage
        self.progress = min(max(progress, 0), 1)
        self.remaining = remaining
    }

    private var percent: Int { Int((progress * 100).rounded()) }

    public var body: some View {
        VStack(alignment: .leading, spacing: Spacing.x3) {
            summary
            if typeSize >= .xxLarge { stageList } else { stageBars }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: voiceOverLabel))
        .accessibilityValue(Text(verbatim: voiceOverValue))
    }

    private var summary: some View {
        HStack(spacing: Spacing.x1) {
            Text(stage.title)
            Text(verbatim: "·")
            Text(L10n.percent(percent))
            if let eta = etaText {
                Text(verbatim: "·")
                Text(eta)
            }
        }
        .font(Typography.footnote)
        .monospacedDigit()
        .foregroundStyle(.token(.fgSecondary))
    }

    private var stageBars: some View {
        HStack(alignment: .top, spacing: Spacing.x1) {
            ForEach(ProcessingStage.allCases, id: \.self) { item in
                VStack(alignment: .leading, spacing: Spacing.x1) {
                    LinearProgressBar(value: fill(of: item))
                    Text(item.title)
                        .font(item == stage ? Typography.captionEmphasized : Typography.caption)
                        .foregroundStyle(.token(item == stage ? .fgPrimary : .fgSecondary))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var stageList: some View {
        VStack(alignment: .leading, spacing: Spacing.x2) {
            ForEach(ProcessingStage.allCases, id: \.self) { item in
                HStack(alignment: .firstTextBaseline, spacing: Spacing.x2) {
                    Image(systemName: item < stage ? "checkmark.circle.fill" : item == stage ? "circle.dotted" : "circle")
                        .foregroundStyle(.token(item > stage ? .fgTertiary : .fgPrimary))
                    Text(item.title)
                        .font(item == stage ? Typography.subheadlineEmphasized : Typography.subheadline)
                        .foregroundStyle(.token(item > stage ? .fgSecondary : .fgPrimary))
                }
            }
            LinearProgressBar(value: progress)
        }
    }

    private func fill(of item: ProcessingStage) -> Double {
        item < stage ? 1 : item == stage ? progress : 0
    }

    private var etaText: LocalizedStringResource? {
        guard let remaining else { return nil }
        let minutes = Int((Double(remaining.components.seconds) / 60).rounded(.up))
        return minutes < 1 ? L10n.underAMinute : L10n.minutesLeft(minutes)
    }

    private var voiceOverLabel: String {
        String(localized: stage.title) + ", "
            + String(localized: L10n.stage(stage.rawValue + 1, of: ProcessingStage.allCases.count))
    }

    private var voiceOverValue: String {
        [String(localized: L10n.percent(percent)), etaText.map { String(localized: $0) }]
            .compactMap { $0 }
            .joined(separator: ", ")
    }
}

#Preview {
    VStack(spacing: Spacing.x8) {
        ProgressStages(stage: .reconstruction, progress: 0.42, remaining: .seconds(170))
        ProgressStages(stage: .saving, progress: 0.9, remaining: .seconds(20))
            .dynamicTypeSize(.accessibility2)
    }
    .padding(Spacing.x4)
    .background(.token(.bgElevated))
}
