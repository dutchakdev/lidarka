import SwiftUI

/// A progress ring with the percent in monospaced digits (sheets 8, 9; S09). The small variant
/// (`ControlMetrics.progressRingSmall`) shows a count instead, e.g. scans in processing (sheet 3).
public struct ProgressRing: View {
    let fraction: Double
    let diameter: Double
    let label: Text?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// - Parameter label: replaces the percent in the middle; VoiceOver still reads the percent.
    public init(_ fraction: Double, diameter: Double = ControlMetrics.progressRing, label: Text? = nil) {
        self.fraction = min(max(fraction, 0), 1)
        self.diameter = diameter
        self.label = label
    }

    private var percent: Int { Int((fraction * 100).rounded()) }

    public var body: some View {
        ZStack {
            Circle()
                .stroke(.token(.separator), lineWidth: ControlMetrics.ringStroke)
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(.token(.accent), style: StrokeStyle(lineWidth: ControlMetrics.ringStroke, lineCap: .round))
                .rotationEffect(.degrees(-90))
            (label ?? Text(L10n.percent(percent)))
                .font(diameter >= ControlMetrics.captureTouchTarget ? Typography.headline : Typography.captionEmphasized)
                .monospacedDigit()
                .foregroundStyle(.token(.fgPrimary))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .padding(ControlMetrics.ringStroke * 2)
        }
        .frame(width: diameter, height: diameter)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .animation(reduceMotion ? nil : Motion.standard, value: fraction)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(L10n.progress))
        .accessibilityValue(Text(L10n.percent(percent)))
    }
}

#Preview {
    HStack(spacing: Spacing.x8) {
        ProgressRing(0.64)
        ProgressRing(0.3, diameter: ControlMetrics.progressRingSmall, label: Text(verbatim: "2"))
    }
    .padding(Spacing.x6)
    .background(.token(.bgCapture))
    .captureTheme()
}
