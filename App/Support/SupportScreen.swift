import LidarkaUI
import ScanCore
import StoreKit
import SwiftUI

/// «Підтримати проєкт»: the voluntary supporter purchase, pushed from Settings (S23), About (S25) and
/// the library's prompt. Built like sheet 16: an elevated card with the promise, the primary button
/// with the price from StoreKit (never hard-coded), «Відновити покупки», the small print. Monochrome:
/// colour only on a failure. Below, a neutral «Маєте код підтримки?» opens a field for a supporter
/// code; a `lidarka://support/redeem` link fills it in, and only the person's «Активувати» uses it.
/// docs/dev/support-purchase.md.
struct SupportScreen: View {
    @Environment(SupportStore.self) private var store
    @Environment(\.purchase) private var purchaseAction

    @State private var showsCodeEntry = false
    @State private var codeText = ""
    @FocusState private var codeFocused: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.x6) {
                card
                if !store.isSupporter {
                    VStack(alignment: .leading, spacing: Spacing.x3) {
                        offer
                        status
                        Button {
                            Task { await store.restore() }
                        } label: {
                            Text(SupportL10n.restore)
                        }
                        .buttonStyle(.text)
                        .frame(maxWidth: .infinity)
                        .disabled(store.activity == .purchasing || store.activity == .restoring)
                    }
                    codeEntry
                    Text(SupportL10n.smallPrint)
                        .font(Typography.footnote)
                        .foregroundStyle(.token(.fgSecondary))
                }
            }
            .frame(maxWidth: LayoutMetrics.readableWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(Spacing.screenMargin)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(.token(.bgPrimary))
        .navigationTitle(Text(SupportL10n.supportProject))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            // Opening the screen is a quiet retry after «no network» at launch.
            if store.offer == .unavailable { await store.loadProduct() }
        }
        .onChange(of: store.isSupporter) { _, supporter in
            if supporter { Announcer.post(String(localized: SupportL10n.thanksTitle)) }
        }
        .onChange(of: store.offeredCode, initial: true) { _, code in
            // From a redeem link: filled in and shown, never activated without a tap.
            guard let code else { return }
            codeText = code
            showsCodeEntry = true
            store.clearCodeFailure()
        }
        .onChange(of: codeText) { _, _ in
            store.clearCodeFailure()
        }
    }

    @ViewBuilder
    private var codeEntry: some View {
        if showsCodeEntry {
            VStack(alignment: .leading, spacing: Spacing.x3) {
                TextField(text: $codeText, axis: .vertical) {
                    Text(SupportL10n.codeField)
                }
                .font(Typography.monoFootnote)
                .foregroundStyle(.token(.fgPrimary))
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .lineLimit(2...6)
                .focused($codeFocused)
                .padding(Spacing.x3)
                .frame(minHeight: ControlMetrics.touchTarget)
                .background(.token(.bgElevated), in: .rect(cornerRadius: Radius.thumbnail))
                .accessibilityLabel(Text(SupportL10n.codeField))
                if let failure = store.codeFailure {
                    codeFailureBanner(failure)
                }
                Button {
                    codeFocused = false
                    store.redeem(codeText)
                } label: {
                    Text(SupportL10n.activate)
                }
                .buttonStyle(.secondary)
                .disabled(codeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        } else {
            Button {
                showsCodeEntry = true
                codeFocused = true
            } label: {
                Text(SupportL10n.haveCode)
            }
            .buttonStyle(.text)
            .frame(maxWidth: .infinity)
        }
    }

    private func codeFailureBanner(_ failure: SupportCodeError) -> some View {
        let (title, message): (LocalizedStringResource, LocalizedStringResource) = switch failure {
        case .damaged: (SupportL10n.codeDamagedTitle, SupportL10n.codeDamagedMessage)
        case .invalid: (SupportL10n.codeInvalidTitle, SupportL10n.codeInvalidMessage)
        case .unknownKey: (SupportL10n.codeUnknownKeyTitle, SupportL10n.codeUnknownKeyMessage)
        }
        return Banner(.danger, title: Text(title), message: Text(message), onClose: { store.clearCodeFailure() })
    }

    /// The promise, or the thanks with a small heart.
    private var card: some View {
        VStack(alignment: .leading, spacing: Spacing.x3) {
            Image(systemName: store.isSupporter ? "heart.fill" : "heart")
                .font(Typography.title2)
                .foregroundStyle(.token(.fgPrimary))
                .accessibilityHidden(true)
            if store.isSupporter {
                Text(SupportL10n.thanksTitle)
                    .font(Typography.title3)
                    .foregroundStyle(.token(.fgPrimary))
                    .accessibilityAddTraits(.isHeader)
                Text(SupportL10n.thanksMessage)
                    .font(Typography.body)
                    .foregroundStyle(.token(.fgSecondary))
            } else {
                Text(SupportL10n.pitch)
                    .font(Typography.body)
                    .foregroundStyle(.token(.fgPrimary))
            }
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
                Task { await store.loadProduct() }
            }
        case .available(let price):
            if store.activity == .pending {
                Banner(
                    .info, title: Text(SupportL10n.pendingTitle), message: Text(SupportL10n.pendingMessage),
                    systemImage: "hourglass")
            } else {
                Button {
                    buy()
                } label: {
                    Text(SupportL10n.supportFor(price))
                }
                .buttonStyle(.primary(isLoading: store.activity == .purchasing))
                .disabled(store.activity == .restoring)
            }
        }
    }

    @ViewBuilder
    private var status: some View {
        switch store.activity {
        case .failed(.purchase):
            Banner(
                .danger, title: Text(SupportL10n.purchaseFailedTitle), message: Text(SupportL10n.checkConnection),
                actionTitle: Text(SupportL10n.tryAgain), action: { buy() })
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

    private func buy() {
        let purchaseAction = purchaseAction
        Task {
            await store.purchase { product in try await purchaseAction(product, options: []) }
        }
    }
}

/// The row that opens `SupportScreen`: Settings' first section (S23) and About (S25). A supporter
/// sees the thanks; in Settings, with the PREMIUM badge.
struct SupportRow: View {
    let isSupporter: Bool
    /// Settings and About explain the purchase under its title.
    var showsDetail = false
    /// Settings: a supporter's row reads «PREMIUM · Дякуємо за підтримку ♥».
    var showsPremium = false

    var body: some View {
        NavigationLink(value: LibraryRoute.support) {
            Label {
                if isSupporter, showsPremium {
                    premiumThanks
                } else if isSupporter {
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
                Image(systemName: isSupporter ? "heart.fill" : "heart")
            }
        }
        .groupedListRow()
    }

    /// The badge, then the thanks; stacked when the text is too large for one line.
    private var premiumThanks: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Spacing.x2) {
                PremiumBadge()
                Text(SupportL10n.thanksForSupport).font(Typography.headline).lineLimit(1)
            }
            VStack(alignment: .leading, spacing: Spacing.x1) {
                PremiumBadge()
                Text(SupportL10n.thanksForSupport).font(Typography.headline)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(SupportL10n.premiumLabel))
    }
}

#Preview {
    NavigationStack {
        SupportScreen()
    }
    .environment(SupportStore())
}
