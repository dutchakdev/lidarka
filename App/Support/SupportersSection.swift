import LidarkaUI
import MessageUI
import ScanCore
import SwiftUI
import UIKit

/// An experimental feature in this build, with its name: the supporters' section shows a switch for
/// each (`PremiumFeature.settingKey`, on by default: `PremiumFeature.isOnByDefault`). AI cleanup
/// is the one, while its `ReleaseScope` switch is on; a release without it lists none
/// (docs/dev/support-purchase.md).
struct ExperimentalFeature: Identifiable, Sendable {
    let feature: PremiumFeature
    let title: LocalizedStringResource
    let detail: LocalizedStringResource

    var id: String { feature.rawValue }

    static func shipping(in scope: ReleaseScope = .current) -> [ExperimentalFeature] {
        guard let ai = AIText(scope: scope) else { return [] }
        return [ExperimentalFeature(feature: .aiRefinement, title: ai.title, detail: ai.toggleDetail)]
    }

    static var inThisBuild: [ExperimentalFeature] { shipping() }
    static var shipped: [PremiumFeature] { inThisBuild.map(\.feature) }
}

/// «Для підтримувачів»: what a supporter sees in place of the offer (the owner's decisions of
/// 2026-12-06), reached from the library's badge, its «…» menu and Settings' first section. The
/// thanks with the badge of the highest tier they have; the experimental features in this build,
/// each with its own switch (with none, one calm line); «Запропонувати функцію», an email from the
/// person's own mail app; the roadmap; the support tiers, theirs marked, the others to buy
/// (2026-12-11), with «Відновити покупки». docs/dev/support-purchase.md.
struct SupportersSection: View {
    @Environment(SupportStore.self) private var store
    /// No mail account and no mail app: the address shows, with a copy button.
    @State private var showsAddress = false
    @State private var copied = false

    var body: some View {
        List {
            Section {
                thanks
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }

            Section {
                if ExperimentalFeature.inThisBuild.isEmpty {
                    Text(SupportL10n.experimentalAppearHere)
                        .font(Typography.body)
                        .foregroundStyle(.token(.fgSecondary))
                        .groupedListRow()
                } else {
                    ForEach(ExperimentalFeature.inThisBuild) { item in
                        ExperimentalFeatureToggle(item: item)
                    }
                }
            } header: {
                ListSectionHeader(Text(SupportL10n.experimentalFeatures))
            }

            Section {
                Button(action: suggest) {
                    Label {
                        VStack(alignment: .leading, spacing: Spacing.x1) {
                            Text(SupportL10n.suggestFeature).font(Typography.headline)
                            Text(SupportL10n.suggestFeatureDetail)
                                .font(Typography.footnote)
                                .foregroundStyle(.token(.fgSecondary))
                        }
                    } icon: {
                        Image(systemName: "envelope")
                    }
                }
                .groupedListRow()
                if showsAddress {
                    address
                }
                NavigationLink(value: LibraryRoute.roadmap) {
                    Label { Text(SupportL10n.roadmap) } icon: { Image(systemName: "map") }
                }
                .groupedListRow()
            }

            Section {
                SupportTiers(style: .list)
                if SupportStatus.shows(store) {
                    SupportStatus()
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
                RestorePurchasesButton()
                    .groupedListRow()
            } header: {
                ListSectionHeader(Text(SupportL10n.tiersTitle))
            } footer: {
                Text(SupportL10n.tiersNote)
                    .font(Typography.footnote)
                    .foregroundStyle(.token(.fgSecondary))
            }
        }
        .groupedListStyle()
    }

    /// The thanks with the badge of the highest tier, as the card the purchase showed before.
    private var thanks: some View {
        VStack(alignment: .leading, spacing: Spacing.x3) {
            if let tier = store.highestTier {
                SupporterBadge(tier: tier)
            }
            Text(SupportL10n.thanksTitle)
                .font(Typography.title3)
                .foregroundStyle(.token(.fgPrimary))
                .accessibilityAddTraits(.isHeader)
            Text(SupportL10n.thanksMessage)
                .font(Typography.body)
                .foregroundStyle(.token(.fgSecondary))
        }
        .padding(Spacing.x4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.token(.bgElevated), in: .rect(cornerRadius: Radius.card))
        .accessibilityElement(children: .combine)
    }

    /// The fallback's fallback: the address, selectable, and a button that copies it.
    private var address: some View {
        Group {
            VStack(alignment: .leading, spacing: Spacing.x1) {
                Text(SupportL10n.writeTo)
                    .font(Typography.footnote)
                    .foregroundStyle(.token(.fgSecondary))
                Text(verbatim: FeatureRequestMail.recipient)
                    .font(Typography.body)
                    .foregroundStyle(.token(.fgPrimary))
                    .textSelection(.enabled)
            }
            .accessibilityElement(children: .combine)
            .groupedListRow()
            Button {
                copyAddress()
            } label: {
                Label {
                    copied ? Text(SupportL10n.addressCopied) : Text(SupportL10n.copyAddress)
                } icon: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                }
            }
            .groupedListRow()
        }
    }

    /// The system mail composer; without a mail account, a `mailto:` link; without a mail app, the
    /// address. The app itself sends nothing.
    private func suggest() {
        let mail = FeatureRequestMail.current()
        if FeatureRequestMailer.shared.compose(mail) { return }
        guard let url = mail.mailtoURL else {
            showsAddress = true
            return
        }
        Task {
            let opened = await UIApplication.shared.open(url, options: [:])
            if !opened { showsAddress = true }
        }
    }

    private func copyAddress() {
        UIPasteboard.general.string = FeatureRequestMail.recipient
        Announcer.post(String(localized: SupportL10n.addressCopied))
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }
}

/// One experimental feature's switch, stored under `PremiumFeature.settingKey`; until the supporter
/// touches it, `PremiumFeature.isOnByDefault` (AI cleanup: on, so the thank-you is there at once).
struct ExperimentalFeatureToggle: View {
    let item: ExperimentalFeature
    @AppStorage private var isOn: Bool

    init(item: ExperimentalFeature) {
        self.item = item
        _isOn = AppStorage(wrappedValue: item.feature.isOnByDefault, item.feature.settingKey)
    }

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: Spacing.x1) {
                Text(item.title)
                Text(item.detail)
                    .font(Typography.footnote)
                    .foregroundStyle(.token(.fgSecondary))
            }
        }
        .groupedListRow()
    }
}

extension FeatureRequestMail {
    /// The feature request in the app's language, with this build and device in the footer.
    @MainActor
    static func current() -> FeatureRequestMail {
        FeatureRequestMail(
            subject: String(localized: SupportL10n.mailSubject),
            prompt: String(localized: SupportL10n.mailPrompt),
            footer: Footer(
                version: BuildInfo.version, build: BuildInfo.build, commit: BuildInfo.commit,
                device: DeviceProbe.modelIdentifier()))
    }
}

/// Presents the system mail composer over the topmost screen, filled in; the person reads, edits and
/// sends it (or not) from their own account. Nothing is sent by the app.
@MainActor
final class FeatureRequestMailer: NSObject, @preconcurrency MFMailComposeViewControllerDelegate {
    static let shared = FeatureRequestMailer()

    /// False when the device has no mail account set up (or nothing to present over): the caller
    /// falls back to `mailto:`.
    func compose(_ mail: FeatureRequestMail) -> Bool {
        guard MFMailComposeViewController.canSendMail(), let presenter = FileHandoff.topViewController() else { return false }
        let controller = MFMailComposeViewController()
        controller.mailComposeDelegate = self
        controller.setToRecipients([FeatureRequestMail.recipient])
        controller.setSubject(mail.subject)
        controller.setMessageBody(mail.body, isHTML: false)
        presenter.present(controller, animated: true)
        return true
    }

    func mailComposeController(
        _ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult, error: (any Error)?
    ) {
        controller.dismiss(animated: true)
    }
}
