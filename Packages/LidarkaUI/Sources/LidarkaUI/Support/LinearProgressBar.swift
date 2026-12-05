import SwiftUI

/// A thin progress bar: `accent` on a `separator` track (sheets 3, 12).
struct LinearProgressBar: View {
    let value: Double

    var body: some View {
        let fraction = min(max(value, 0), 1)
        Capsule()
            .fill(.token(.separator))
            .frame(height: ControlMetrics.progressBar)
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    Capsule()
                        .fill(.token(.accent))
                        .frame(width: proxy.size.width * fraction)
                }
            }
            .accessibilityElement()
            .accessibilityLabel(Text(L10n.progress))
            .accessibilityValue(Text(fraction, format: .percent.precision(.fractionLength(0))))
    }
}
