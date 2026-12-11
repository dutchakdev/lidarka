import LidarkaUI
import ScanCore
import StoreKit
import SwiftUI

/// The four support tiers (`SupportTier`, the owner's decision of 2026-12-11), one row each: the
/// tier's name and its badge, then its price from StoreKit (`Product.displayPrice`) as the button
/// that buys it, or «Ваш» for a tier the person has. The same rows on «Підтримати проєкт» (an
/// elevated card) and in «Для підтримувачів» (list rows), where a supporter can buy a higher tier.
/// A tier that is neither owned nor loaded is left out. docs/dev/support-purchase.md.
struct SupportTiers: View {
    enum Style {
        /// «Підтримати проєкт»: one elevated card, the rows divided.
        case card
        /// «Для підтримувачів»: grouped-list rows.
        case list
    }

    let style: Style

    @Environment(SupportStore.self) private var store
    @Environment(\.purchase) private var purchaseAction

    /// The UI tests find a tier's price button by this: `support.buy.<tier>`.
    static func buyIdentifier(_ tier: SupportTier) -> String { "support.buy.\(tier.rawValue)" }

    private var shown: [SupportTier] {
        SupportTier.allCases.filter { store.ownedTiers.contains($0) || store.offer.price($0) != nil }
    }

    var body: some View {
        switch style {
        case .card:
            VStack(alignment: .leading, spacing: Spacing.x3) {
                ForEach(Array(shown.enumerated()), id: \.element) { index, tier in
                    if index > 0 { Divider() }
                    row(tier)
                }
            }
            .padding(Spacing.x4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.token(.bgElevated), in: .rect(cornerRadius: Radius.card))
        case .list:
            ForEach(shown) { tier in
                row(tier)
                    // The separator under the row from its leading edge, not from the «Yours» label's title.
                    .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
                    .groupedListRow()
            }
        }
    }

    private func row(_ tier: SupportTier) -> some View {
        SupportTierRow(
            tier: tier, price: store.offer.price(tier), isOwned: store.ownedTiers.contains(tier),
            isPurchasing: store.activity == .purchasing && store.purchasingTier == tier,
            isDisabled: store.activity == .purchasing || store.activity == .restoring || store.activity == .pending
        ) {
            Self.buy(tier, store: store, purchaseAction: purchaseAction)
        }
    }

    /// Buys a tier through the environment's `PurchaseAction` (the payment sheet over this scene).
    static func buy(_ tier: SupportTier, store: SupportStore, purchaseAction: PurchaseAction) {
        Task {
            await store.purchase(tier) { product in try await purchaseAction(product, options: []) }
        }
    }
}

/// One tier: its name and badge, then its price button or «Ваш». Side by side; stacked at the
/// accessibility text sizes. VoiceOver reads the button as «Герой, 9,99 $» and an owned tier as
/// «Герой, Ваш».
struct SupportTierRow: View {
    let tier: SupportTier
    let price: String?
    let isOwned: Bool
    let isPurchasing: Bool
    let isDisabled: Bool
    let buy: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.x2))
            : AnyLayout(HStackLayout(alignment: .center, spacing: Spacing.x3))
        layout {
            VStack(alignment: .leading, spacing: Spacing.x1) {
                Text(SupportL10n.name(tier))
                    .font(Typography.headline)
                    .foregroundStyle(.token(.fgPrimary))
                SupporterBadge(tier: tier)
            }
            .accessibilityHidden(!isOwned)
            if !typeSize.isAccessibilitySize {
                Spacer(minLength: Spacing.x2)
            }
            trailing
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(OwnedTierAccessibility(isOwned: isOwned, tier: tier))
    }

    @ViewBuilder
    private var trailing: some View {
        if isOwned {
            Label {
                Text(SupportL10n.owned)
            } icon: {
                Image(systemName: "checkmark.circle.fill")
            }
            .font(Typography.subheadlineEmphasized)
            .foregroundStyle(.token(.fgPrimary))
        } else if let price {
            Button(action: buy) {
                Text(verbatim: price)
            }
            .buttonStyle(.secondary(size: .compact, isLoading: isPurchasing))
            .disabled(isDisabled)
            .accessibilityLabel(Text(verbatim: "\(String(localized: SupportL10n.name(tier))), \(price)"))
            .accessibilityIdentifier(SupportTiers.buyIdentifier(tier))
        }
    }
}

/// An owned tier is one element, «Герой, Ваш»; a tier to buy is its button alone.
private struct OwnedTierAccessibility: ViewModifier {
    let isOwned: Bool
    let tier: SupportTier

    func body(content: Content) -> some View {
        if isOwned {
            content
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(
                    Text(verbatim: "\(String(localized: SupportL10n.name(tier))), \(String(localized: SupportL10n.owned))"))
        } else {
            content
        }
    }
}

/// What the store is doing, under the tiers: Ask to Buy waiting, a failure with «Спробувати ще раз»,
/// or a restore that found nothing. Nothing otherwise.
struct SupportStatus: View {
    @Environment(SupportStore.self) private var store
    @Environment(\.purchase) private var purchaseAction

    /// There is something to say (a list leaves the row out otherwise).
    static func shows(_ store: SupportStore) -> Bool {
        switch store.activity {
        case .pending, .failed: true
        case .idle, .purchasing, .restoring: store.restoreFoundNothing
        }
    }

    var body: some View {
        switch store.activity {
        case .pending:
            Banner(
                .info, title: Text(SupportL10n.pendingTitle), message: Text(SupportL10n.pendingMessage),
                systemImage: "hourglass")
        case .failed(.purchase(let tier)):
            Banner(
                .danger, title: Text(SupportL10n.purchaseFailedTitle), message: Text(SupportL10n.checkConnection),
                actionTitle: Text(SupportL10n.tryAgain)
            ) {
                SupportTiers.buy(tier, store: store, purchaseAction: purchaseAction)
            }
        case .failed(.unverified):
            Banner(
                .danger, title: Text(SupportL10n.unverifiedTitle), message: Text(SupportL10n.unverifiedMessage),
                onClose: { store.dismissFailure() })
        case .failed(.restore):
            Banner(
                .danger, title: Text(SupportL10n.restoreFailedTitle), message: Text(SupportL10n.checkConnection),
                actionTitle: Text(SupportL10n.tryAgain)
            ) {
                Task { await store.restore() }
            }
        default:
            if store.restoreFoundNothing {
                Banner(.info, title: Text(SupportL10n.nothingToRestore), systemImage: "arrow.clockwise")
            }
        }
    }
}

/// «Відновити покупки»: every tier the Apple Account bought.
struct RestorePurchasesButton: View {
    @Environment(SupportStore.self) private var store

    var body: some View {
        Button {
            Task { await store.restore() }
        } label: {
            Text(SupportL10n.restore)
        }
        .buttonStyle(.text)
        .frame(maxWidth: .infinity)
        .disabled(store.activity == .purchasing || store.activity == .restoring)
    }
}

#Preview {
    VStack(spacing: Spacing.x4) {
        SupportTierRow(tier: .patron, price: "$0.99", isOwned: false, isPurchasing: false, isDisabled: false) {}
        SupportTierRow(tier: .hero, price: "$9.99", isOwned: true, isPurchasing: false, isDisabled: false) {}
    }
    .padding(Spacing.x4)
    .background(.token(.bgPrimary))
}
