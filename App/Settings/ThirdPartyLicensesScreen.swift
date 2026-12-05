import LidarkaUI
import SwiftUI

/// Third-party code inside the app, with its licence text bundled (`<name>-LICENSE.txt`). Mirrors
/// THIRD_PARTY_NOTICES.md; AppTests check that the bundled texts match it.
struct ThirdPartyComponent: Identifiable {
    let name: String
    let version: String
    let license: String
    let source: URL
    /// The bundled resource with the licence text.
    let resource: String
    let usedFor: LocalizedStringResource

    var id: String { name }

    static let all: [ThirdPartyComponent] = [
        ThirdPartyComponent(
            name: "meshoptimizer", version: "1.3", license: "MIT",
            source: URL(string: "https://github.com/zeux/meshoptimizer")!,
            resource: "meshoptimizer-LICENSE", usedFor: ViewerL10n.meshoptimizerUse),
    ]

    var text: String {
        guard let url = Bundle.main.url(forResource: resource, withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8)
        else { return "" }
        return text
    }
}

/// S25 «Ліцензії бібліотек» (sheet 16, «Про застосунок»): Lidarka's own licence and every
/// third-party component with its licence in full.
struct ThirdPartyLicensesScreen: View {
    var body: some View {
        List {
            Section {
                NavigationLink(value: LibraryRoute.license) {
                    LabeledContent {
                        Text(verbatim: LidarkaLicense.name)
                    } label: {
                        Text(verbatim: "Lidarka")
                    }
                }
                .groupedListRow()
            } footer: {
                Text(ViewerL10n.licensesIntro)
                    .font(Typography.footnote)
                    .foregroundStyle(.token(.fgSecondary))
            }

            Section {
                ForEach(ThirdPartyComponent.all) { component in
                    NavigationLink {
                        ComponentLicenseScreen(component: component)
                    } label: {
                        VStack(alignment: .leading, spacing: Spacing.x1) {
                            LabeledContent {
                                Text(verbatim: component.license)
                            } label: {
                                Text(verbatim: "\(component.name) \(component.version)")
                            }
                            Text(component.usedFor)
                                .font(Typography.footnote)
                                .foregroundStyle(.token(.fgSecondary))
                        }
                    }
                    .groupedListRow()
                }
            } header: {
                ListSectionHeader(Text(ViewerL10n.libraries))
            }
        }
        .groupedListStyle()
        .navigationTitle(Text(ViewerL10n.thirdPartyLicenses))
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct ComponentLicenseScreen: View {
    let component: ThirdPartyComponent

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.x4) {
                Text(component.usedFor)
                    .font(Typography.headline)
                    .foregroundStyle(.token(.fgPrimary))
                Link(destination: component.source) {
                    Text(verbatim: component.source.absoluteString)
                        .font(Typography.footnote)
                }
                Text(verbatim: component.text)
                    .font(Typography.footnote.monospaced())
                    .foregroundStyle(.token(.fgSecondary))
                    .textSelection(.enabled)
            }
            .frame(maxWidth: LayoutMetrics.readableWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(Spacing.screenMargin)
        }
        .background(.token(.bgPrimary))
        .navigationTitle(Text(verbatim: "\(component.name) · \(component.license)"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
