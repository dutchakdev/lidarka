import LidarkaUI
import ScanCore
import SwiftUI

/// The supporter's small capsule with their highest tier («PATRON ♥», «SUPPORTER ♥», «HERO ♥»,
/// «MAGNATE ♥»: `SupportTier.badge`, the same in every language), drawn like the cards' «Максимум ·
/// Mac» badge (accent fill, `fgOnAccent` text), so it is monochrome in light and dark. Shown to
/// supporters (`SupportEntry.showsBadge`): the library's header and Settings' first section; the
/// support screen shows each tier's badge beside its price.
struct SupporterBadge: View {
    let tier: SupportTier

    var body: some View {
        Text(verbatim: tier.badge)
            .font(Typography.captionEmphasized)
            .tracking(0.6)
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(.token(.fgOnAccent))
            .padding(.horizontal, Spacing.x2)
            .padding(.vertical, 2)
            .background(.token(.accent), in: .capsule)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(SupportL10n.badgeLabel(tier)))
    }
}

/// The badge in the library's header: tapping it opens «Для підтримувачів». The bar keeps its own
/// height, so the badge stops growing at the largest non-accessibility text size and offers the
/// large content viewer instead, like the bar's other items.
struct SupporterHeaderBadge: View {
    let tier: SupportTier
    let action: () -> Void

    /// The UI tests find the header's badge by this, whatever the tier and the language.
    static let identifier = "support.badge"

    var body: some View {
        Button(action: action) {
            SupporterBadge(tier: tier)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(SupportL10n.badgeLabel(tier)))
        .accessibilityHint(Text(SupportL10n.badgeHint))
        .accessibilityIdentifier(Self.identifier)
        .accessibilityShowsLargeContentViewer {
            Text(verbatim: tier.badge)
        }
    }
}

#Preview {
    VStack(spacing: Spacing.x4) {
        ForEach(SupportTier.allCases) { tier in
            SupporterBadge(tier: tier)
        }
        SupporterHeaderBadge(tier: .hero) {}
    }
    .padding(Spacing.x4)
    .background(.token(.bgPrimary))
}
