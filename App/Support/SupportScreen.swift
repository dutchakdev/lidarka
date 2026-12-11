import LidarkaUI
import ScanCore
import StoreKit
import SwiftUI

/// «Підтримати проєкт»: the voluntary support tiers, pushed from Settings' first section (S23),
/// About (S25), the library's «…» menu, its badge and its prompt. Built like sheet 16: an elevated
/// card with the promise and the one line on what supporters get (the same for every tier), then the
/// four tiers in a card, each with its price from StoreKit (never hard-coded), the line saying every
/// tier gets the same thanks and the badge names the highest, «Відновити покупки», the small print.
/// Monochrome: colour only on a failure. A supporter sees «Для підтримувачів» instead
/// (`SupportersSection`), with the tiers to buy a higher one. docs/dev/support-purchase.md.
struct SupportScreen: View {
    @Environment(SupportStore.self) private var store

    var body: some View {
        Group {
            if store.entry.showsSupportersSection {
                SupportersSection()
            } else {
                offerScreen
            }
        }
        .navigationTitle(
            store.entry.showsSupportersSection ? Text(SupportL10n.forSupporters) : Text(SupportL10n.supportProject))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            // Opening the screen is a quiet retry after «no network» at launch.
            if store.offer == .unavailable { await store.loadProducts() }
        }
        .onChange(of: store.ownedTiers) { before, after in
            if after.count > before.count { Announcer.post(String(localized: SupportL10n.thanksTitle)) }
        }
    }

    private var offerScreen: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.x6) {
                card
                VStack(alignment: .leading, spacing: Spacing.x3) {
                    ListSectionHeader(Text(SupportL10n.tiersTitle))
                    offer
                    Text(SupportL10n.tiersNote)
                        .font(Typography.footnote)
                        .foregroundStyle(.token(.fgSecondary))
                    SupportStatus()
                    RestorePurchasesButton()
                }
                Text(SupportL10n.smallPrint)
                    .font(Typography.footnote)
                    .foregroundStyle(.token(.fgSecondary))
            }
            .frame(maxWidth: LayoutMetrics.readableWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(Spacing.screenMargin)
        }
        .background(.token(.bgPrimary))
    }

    /// The promise, then the one honest line on what supporters see (with AI cleanup in the release,
    /// its early access: `ScopedText.supportersSee`); no future feature is named.
    private var card: some View {
        VStack(alignment: .leading, spacing: Spacing.x3) {
            Image(systemName: "heart")
                .font(Typography.title2)
                .foregroundStyle(.token(.fgPrimary))
                .accessibilityHidden(true)
            Text(SupportL10n.pitch)
                .font(Typography.body)
                .foregroundStyle(.token(.fgPrimary))
            Text(ScopedText.supportersSee())
                .font(Typography.footnote)
                .foregroundStyle(.token(.fgSecondary))
        }
        .padding(Spacing.x4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.token(.bgElevated), in: .rect(cornerRadius: Radius.card))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var offer: some View {
        switch store.offer {
        case .loading:
            HStack(spacing: Spacing.x2) {
                ProgressView()
                Text(SupportL10n.loadingPrice)
                    .font(Typography.footnote)
                    .foregroundStyle(.token(.fgSecondary))
            }
            .frame(maxWidth: .infinity, minHeight: ControlMetrics.buttonHeight)
            .accessibilityElement(children: .combine)
        case .unavailable:
            Banner(
                .info, title: Text(SupportL10n.unavailableTitle), message: Text(SupportL10n.unavailableMessage),
                systemImage: "bag", actionTitle: Text(SupportL10n.tryAgain)
            ) {
                Task { await store.loadProducts() }
            }
        case .available:
            SupportTiers(style: .card)
        }
    }
}

/// The row that opens `SupportScreen`: Settings' first section (S23) and About (S25). A supporter
/// sees the thanks; in Settings, with the badge of their highest tier.
struct SupportRow: View {
    /// The highest tier the person has; nil for someone who hasn't supported.
    let tier: SupportTier?
    /// Settings and About explain the purchase under its title.
    var showsDetail = false
    /// Settings: a supporter's row reads «HERO ♥ · Дякуємо за підтримку».
    var showsBadge = false

    var body: some View {
        NavigationLink(value: LibraryRoute.support) {
            Label {
                if let tier, showsBadge {
                    badgeThanks(tier)
                } else if tier != nil {
                    Text(SupportL10n.youSupport)
                } else if showsDetail {
                    VStack(alignment: .leading, spacing: Spacing.x1) {
                        Text(SupportL10n.supportProject).font(Typography.headline)
                        Text(SupportL10n.aboutDetail)
                            .font(Typography.footnote)
                            .foregroundStyle(.token(.fgSecondary))
                    }
                } else {
                    Text(SupportL10n.supportProject)
                }
            } icon: {
                Image(systemName: tier != nil ? "heart.fill" : "heart")
            }
        }
        .groupedListRow()
    }

    /// The badge, then the thanks; stacked when the text is too large for one line.
    private func badgeThanks(_ tier: SupportTier) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Spacing.x2) {
                SupporterBadge(tier: tier)
                Text(SupportL10n.thanksForSupport).font(Typography.headline).lineLimit(1)
            }
            VStack(alignment: .leading, spacing: Spacing.x1) {
                SupporterBadge(tier: tier)
                Text(SupportL10n.thanksForSupport).font(Typography.headline)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(SupportL10n.badgeLabel(tier)))
    }
}

#Preview {
    NavigationStack {
        SupportScreen()
    }
    .environment(SupportStore())
}
