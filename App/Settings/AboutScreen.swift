import LidarkaUI
import SwiftUI
import UIKit

/// S25 · About (sheet 16): the icon, the version (prominent) and the 12-digit build number (small,
/// copied on tap; design review fix 7), the privacy promise, the licence (PolyForm Perimeter: the
/// source is available, not open source), and links to the public repository: the source code,
/// contributors and problem reports. The last card opens the voluntary supporter purchase.
struct AboutScreen: View {
    /// Public addresses; `nil` hides the row.
    struct Links {
        var sourceCode: URL?
        var contributors: URL?
        var reportProblem: URL?

        /// The public repository (CONTRIBUTING.md: issues are the contact for problem reports).
        static let current = Links(
            sourceCode: URL(string: "https://github.com/dutchakdev/lidarka"),
            contributors: URL(string: "https://github.com/dutchakdev/lidarka/graphs/contributors"),
            reportProblem: URL(string: "https://github.com/dutchakdev/lidarka/issues/new/choose")
        )
    }

    var links: Links = .current
    var version: String = Bundle.main.marketingVersion
    var build: String = Bundle.main.buildNumber

    @Environment(SupportStore.self) private var support: SupportStore?
    @State private var copied = false

    var body: some View {
        List {
            Section {
                header
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }

            Section {
                VStack(alignment: .leading, spacing: Spacing.x2) {
                    Label { Text("Privacy").font(Typography.headline) } icon: { Image(systemName: "checkmark.shield") }
                    Text("We don't collect any data. Nothing leaves your device.")
                        .font(Typography.body)
                }
                .padding(.vertical, Spacing.x2)
                .groupedListRow()
                .accessibilityElement(children: .combine)
            }

            Section {
                NavigationLink(value: LibraryRoute.license) {
                    LabeledContent {
                        Text(verbatim: LidarkaLicense.name)
                    } label: {
                        Label { Text("License") } icon: { Image(systemName: "doc.text") }
                    }
                }
                .groupedListRow()
                if let url = links.sourceCode {
                    linkRow(Text("Source on GitHub"), systemImage: "chevron.left.forwardslash.chevron.right", url: url)
                }
                // Sheet 16: after «Код на GitHub», before «Контриб'ютори».
                NavigationLink(value: LibraryRoute.thirdPartyLicenses) {
                    Label { Text(ViewerL10n.thirdPartyLicenses) } icon: { Image(systemName: "doc.text") }
                }
                .groupedListRow()
                if let url = links.contributors {
                    linkRow(Text("Contributors"), systemImage: "heart", url: url)
                }
                if let url = links.reportProblem {
                    linkRow(Text("Report a problem"), systemImage: "exclamationmark.bubble", url: url)
                }
            }

            // Sheet 16's «Підтримати проєкт» card: now the voluntary supporter purchase.
            Section {
                SupportRow(isSupporter: support?.isSupporter == true, showsDetail: true)
            }
        }
        .groupedListStyle()
        .navigationTitle(Text("About"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private var header: some View {
        HStack(spacing: Spacing.x4) {
            Image("LaunchMark")
                .resizable()
                .scaledToFit()
                .padding(Spacing.x2)
                .frame(width: ControlMetrics.heroIcon, height: ControlMetrics.heroIcon)
                .background(.token(.bgCapture), in: .rect(cornerRadius: Radius.thumbnail, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.x1) {
                Text(verbatim: "Lidarka")
                    .font(Typography.title2)
                    .foregroundStyle(.token(.fgPrimary))
                Text("Version \(version)")
                    .font(Typography.headline)
                    .monospacedDigit()
                    .foregroundStyle(.token(.fgPrimary))
                Button {
                    copyBuild()
                } label: {
                    Group {
                        if copied {
                            Text("Copied")
                        } else {
                            Text("Build \(build)")
                        }
                    }
                    .font(Typography.monoFootnote)
                    .foregroundStyle(.token(.fgSecondary))
                    .frame(minHeight: ControlMetrics.touchTarget, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Build \(build)"))
                .accessibilityHint(Text("Copies the build number"))
                // Debug and TestFlight builds, not in screenshots: the git commit the dispatcher
                // embedded (`LidarkaCommit`).
                if InternalTools.showsMenu {
                    Text(verbatim: "Commit \(BuildInfo.commit)")
                        .font(Typography.monoFootnote)
                        .foregroundStyle(.token(.fgSecondary))
                        .textSelection(.enabled)
                }
            }
        }
        .padding(.vertical, Spacing.x2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func linkRow(_ title: Text, systemImage: String, url: URL) -> some View {
        Link(destination: url) {
            Label { title } icon: { Image(systemName: systemImage) }
        }
        .groupedListRow()
    }

    private func copyBuild() {
        UIPasteboard.general.string = build
        Announcer.post(String(localized: "Build number copied"))
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }
}

/// Lidarka's own licence: source available, not open source. The text is bundled verbatim from
/// polyformproject.org (`App/Settings/PolyForm-Perimeter-1.0.1.txt`, the same as the repository's LICENSE).
enum LidarkaLicense {
    static let name = "PolyForm Perimeter 1.0.1"
    static let resource = "PolyForm-Perimeter-1.0.1"
}

/// The licence Lidarka's code is published under, in full (S25 «Ліцензія»). Third-party code and its
/// licences: `ThirdPartyLicensesScreen`.
struct LicenseScreen: View {
    static let text: String = {
        guard let url = Bundle.main.url(forResource: LidarkaLicense.resource, withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8)
        else { return "" }
        return text
    }()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.x4) {
                Text("The source code is public under the PolyForm Perimeter licence.")
                    .font(Typography.headline)
                    .foregroundStyle(.token(.fgPrimary))
                Text(verbatim: Self.text)
                    .font(Typography.footnote)
                    .foregroundStyle(.token(.fgSecondary))
                    .textSelection(.enabled)
            }
            .frame(maxWidth: LayoutMetrics.readableWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(Spacing.screenMargin)
        }
        .background(.token(.bgPrimary))
        .navigationTitle(Text(verbatim: LidarkaLicense.name))
        .navigationBarTitleDisplayMode(.inline)
    }
}
