import LidarkaUI
import SwiftUI

/// S07: four tips before the first capture, then behind «?» (sheet 7, middle). The camera is paused
/// while it is up (`CapturePauseReason.tips`).
struct CaptureTipsSheet: View {
    struct Tip: Identifiable {
        let id: Int
        let symbol: String
        let title: LocalizedStringResource
        let message: LocalizedStringResource
    }

    static let tips: [Tip] = [
        Tip(id: 1, symbol: "square.3.layers.3d.down.forward",
            title: CaptureL10n.tipSurfaceTitle, message: CaptureL10n.tipSurfaceMessage),
        Tip(id: 2, symbol: "cloud.sun", title: CaptureL10n.tipLightTitle, message: CaptureL10n.tipLightMessage),
        Tip(id: 3, symbol: "figure.walk.circle", title: CaptureL10n.tipMotionTitle, message: CaptureL10n.tipMotionMessage),
        Tip(id: 4, symbol: "arrow.triangle.2.circlepath",
            title: CaptureL10n.tipFlipTitle, message: CaptureL10n.tipFlipMessage),
    ]

    let onDone: () -> Void
    let onDontShowAgain: () -> Void

    @State private var page = 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: Spacing.x4) {
            TabView(selection: $page) {
                ForEach(Self.tips) { tip in
                    CaptureTipPage(tip: tip, count: Self.tips.count)
                        .tag(tip.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))

            PageDots(count: Self.tips.count, current: page)
                .animation(reduceMotion ? nil : Motion.snappy, value: page)

            VStack(spacing: Spacing.x1) {
                Button(action: onDone) { Text(CaptureL10n.gotIt) }
                    .buttonStyle(.primary)
                Button(action: onDontShowAgain) { Text(CaptureL10n.dontShowAgain) }
                    .buttonStyle(.text)
            }
        }
        .padding(.horizontal, Spacing.screenMargin + Spacing.x1)
        .padding(.top, Spacing.x6)
        .padding(.bottom, Spacing.x2)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationBackground(.token(.bgPrimary))
        .captureTheme()
    }
}

private struct CaptureTipPage: View {
    let tip: CaptureTipsSheet.Tip
    let count: Int

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.x4) {
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: Radius.card)
                        .fill(.token(.bgElevated))
                        .aspectRatio(4 / 3, contentMode: .fit)
                        .overlay {
                            Image(systemName: tip.symbol)
                                .font(.system(size: ControlMetrics.heroIcon, weight: .light))
                                .foregroundStyle(.token(.fgPrimary))
                        }
                    Text(verbatim: "\(tip.id) / \(count)")
                        .font(Typography.captionEmphasized)
                        .monospacedDigit()
                        .foregroundStyle(.token(.fgPrimary))
                        .padding(.horizontal, Spacing.x2)
                        .padding(.vertical, Spacing.x1)
                        .background(.token(.bgSecondary), in: .capsule)
                        .padding(Spacing.x3)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(CaptureL10n.tipPosition(tip.id, of: count)))

                Text(tip.title)
                    .font(Typography.title2)
                    .foregroundStyle(.token(.fgPrimary))
                    .accessibilityAddTraits(.isHeader)
                Text(tip.message)
                    .font(Typography.body)
                    .foregroundStyle(.token(.fgSecondary))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

/// «▬ ▬ ▬ ▬» under the tips: the current one is longer and white.
private struct PageDots: View {
    let count: Int
    let current: Int

    var body: some View {
        HStack(spacing: Spacing.x1 + 2) {
            ForEach(1...count, id: \.self) { index in
                Capsule()
                    .fill(.token(index == current ? .fgPrimary : .separator))
                    .frame(width: index == current ? Spacing.x8 : Spacing.x4, height: Spacing.x1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityHidden(true)
    }
}

#Preview {
    Color.black
        .sheet(isPresented: .constant(true)) {
            CaptureTipsSheet(onDone: {}, onDontShowAgain: {})
        }
}
