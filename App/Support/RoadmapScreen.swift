import LidarkaUI
import ScanCore
import SwiftUI

/// «Родмап»: the supporters' roadmap, «Зараз / Далі / Пізніше», no dates (the owner's decisions of
/// 2026-12-06). Pushed from the supporters' section; supporters only. The content is one bundled
/// source, `App/Support/Roadmap.json`, in every language side by side (`Roadmap`, docs/dev/
/// support-purchase.md «Родмап»). The first thing it says: a plan, not a promise, and not what the
/// purchase buys.
struct RoadmapScreen: View {
    @Environment(SupportStore.self) private var store

    var body: some View {
        List {
            Section {
                Text(SupportL10n.roadmapNote)
                    .font(Typography.footnote)
                    .foregroundStyle(.token(.fgSecondary))
                    .groupedListRow()
            }
            if store.entry.showsSupportersSection, let roadmap = Self.bundled() {
                ForEach(Roadmap.Stage.allCases) { stage in
                    Section {
                        ForEach(roadmap.items(stage)) { item in
                            VStack(alignment: .leading, spacing: Spacing.x1) {
                                Text(verbatim: item.title)
                                    .font(Typography.headline)
                                    .foregroundStyle(.token(.fgPrimary))
                                Text(verbatim: item.detail)
                                    .font(Typography.body)
                                    .foregroundStyle(.token(.fgSecondary))
                            }
                            .padding(.vertical, Spacing.x1)
                            .accessibilityElement(children: .combine)
                            .groupedListRow()
                        }
                    } header: {
                        ListSectionHeader(Self.title(stage))
                    }
                }
            } else if !store.entry.showsSupportersSection {
                // A refund while the screen is open: back to what everyone else sees.
                Section {
                    Text(ScopedText.supportersSee())
                        .font(Typography.body)
                        .groupedListRow()
                }
            }
        }
        .groupedListStyle()
        .navigationTitle(Text(SupportL10n.roadmap))
        .navigationBarTitleDisplayMode(.inline)
    }

    static func title(_ stage: Roadmap.Stage) -> Text {
        switch stage {
        case .now: Text(SupportL10n.stageNow)
        case .next: Text(SupportL10n.stageNext)
        case .later: Text(SupportL10n.stageLater)
        }
    }

    /// The bundled roadmap in the app's language (English for any other); nil if the source is
    /// missing or broken, which the tests rule out.
    /// Items tied to a `ReleaseScope` switch (`with` / `without`) follow this release's.
    static func bundled(
        language: String = Bundle.main.preferredLocalizations.first ?? "en", scope: ReleaseScope = .current
    ) -> Roadmap? {
        guard let url = Bundle.main.url(forResource: "Roadmap", withExtension: "json"),
              let data = try? Data(contentsOf: url)
        else { return nil }
        return try? Roadmap(json: data, language: language, scope: scope)
    }
}
