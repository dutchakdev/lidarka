import LidarkaUI
import ScanCore
import SwiftUI

/// «PREMIUM»: the supporter's small capsule, drawn like the cards' «Максимум · Mac» badge (accent
/// fill, `fgOnAccent` text), so it is monochrome in light and dark. Shown only to supporters
/// (`SupportEntry.showsBadge`): the library's header and Settings' first section.
struct PremiumBadge: View {
    var body: some View {
        Text(SupportL10n.premium)
            .font(Typography.captionEmphasized)
            .tracking(0.6)
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(.token(.fgOnAccent))
            .padding(.horizontal, Spacing.x2)
            .padding(.vertical, 2)
            .background(.token(.accent), in: .capsule)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(SupportL10n.premiumLabel))
    }
}

/// The badge in the library's header: tapping it opens «Підтримати проєкт», which thanks a supporter.
/// The bar keeps its own height, so the badge stops growing at the largest non-accessibility text
/// size and offers the large content viewer instead, like the bar's other items.
struct PremiumHeaderBadge: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            PremiumBadge()
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(SupportL10n.premiumLabel))
        .accessibilityHint(Text(SupportL10n.premiumHint))
        .accessibilityShowsLargeContentViewer {
            Text(SupportL10n.premium)
        }
    }
}

#Preview {
    VStack(spacing: Spacing.x4) {
        PremiumBadge()
        PremiumHeaderBadge {}
    }
    .padding(Spacing.x4)
    .background(.token(.bgPrimary))
}
