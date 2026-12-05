import SwiftUI

/// The brand motif (sheets 1, 5): a vase drawn as a LiDAR dot cloud, with its contact shadow.
/// Decorative: hidden from VoiceOver. Draws in `fg.primary` of the current theme.
public struct LidarDotsIllustration: View {
    @Environment(\.tokenTheme) private var theme

    public init() {}

    public var body: some View {
        Canvas { context, size in
            let dot = Color(.fgPrimary, theme: theme)
            let shadow = Color(.bgSecondary, theme: theme)
            let step = max(size.width / 16, 4)
            let radius = step * 0.28
            let shadowHeight = step * 1.5
            let bodyHeight = size.height - shadowHeight

            context.fill(
                Path(ellipseIn: CGRect(x: size.width * 0.15, y: size.height - shadowHeight,
                                       width: size.width * 0.7, height: shadowHeight)),
                with: .color(shadow))

            var y = step / 2
            while y < bodyHeight {
                let half = Self.profile(y / bodyHeight) * size.width / 2
                let count = Int(half / step)
                for i in -count...count {
                    let x = size.width / 2 + CGFloat(i) * step
                    context.fill(
                        Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)),
                        with: .color(dot))
                }
                y += step
            }
        }
        .aspectRatio(0.75, contentMode: .fit)
        .accessibilityHidden(true)
    }

    /// Half-width of the vase, 0...1, from the rim (0) to the foot (1).
    nonisolated static func profile(_ t: CGFloat) -> CGFloat {
        let neck: CGFloat = 0.35, belly: CGFloat = 0.62
        if t < 0.15 { return neck }
        let u = (t - 0.15) / 0.85
        return neck + (1 - neck) * sin(.pi * pow(u, belly))
    }
}

#Preview {
    LidarDotsIllustration()
        .frame(width: 120)
        .padding()
}
