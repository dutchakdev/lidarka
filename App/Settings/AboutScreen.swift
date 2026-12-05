import LidarkaUI
import SwiftUI
import UIKit

/// S25 · About (sheet 16): the icon, the version (prominent) and the 12-digit build number (small,
/// copied on tap; design review fix 7), the privacy promise, the licence. The rows for the source
/// code, contributors, problem reports and sponsoring appear once their addresses exist.
struct AboutScreen: View {
    /// Public addresses; `nil` hides the row.
    struct Links {
        var sourceCode: URL?
        var contributors: URL?
        var reportProblem: URL?
        var sponsor: URL?

        /// None of them exists yet (the repository is not public).
        static let current = Links()
    }

    var links: Links = .current
    var version: String = Bundle.main.marketingVersion
    var build: String = Bundle.main.buildNumber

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
                        Text(verbatim: "Apache-2.0")
                    } label: {
                        Label { Text("License") } icon: { Image(systemName: "doc.text") }
                    }
                }
                .groupedListRow()
                if let url = links.sourceCode {
                    linkRow(Text("Open source on GitHub"), systemImage: "chevron.left.forwardslash.chevron.right", url: url)
                }
                // Sheet 16: after «Відкритий код на GitHub», before «Контриб'ютори».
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

            if let url = links.sponsor {
                Section {
                    Link(destination: url) {
                        Label {
                            VStack(alignment: .leading, spacing: Spacing.x1) {
                                Text("Support the project").font(Typography.headline)
                                Text("GitHub Sponsors · website. No in-app purchases.")
                                    .font(Typography.footnote)
                                    .foregroundStyle(.token(.fgSecondary))
                            }
                        } icon: {
                            Image(systemName: "heart")
                        }
                    }
                    .groupedListRow()
                }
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

/// The licence Lidarka is published under, in full (S25 «Ліцензія»). Third-party code and its
/// licences: `ThirdPartyLicensesScreen`.
struct LicenseScreen: View {
    private static let text: String = {
        guard let url = Bundle.main.url(forResource: "Apache-2.0", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8)
        else { return "" }
        return text
    }()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.x4) {
                Text("Lidarka is free and open source, under the Apache License 2.0.")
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
        .navigationTitle(Text(verbatim: "Apache-2.0"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
