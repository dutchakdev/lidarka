import LidarkaUI
import SwiftUI

/// S26 (minimal content for the MVP): scanning tips as short cards. Videos, 3D and links from
/// errors and hints come in v1.0.
struct TipsScreen: View {
    struct Tip: Identifiable {
        let id: Int
        let systemImage: String
        let title: Text
        let body: Text
    }

    static var tips: [Tip] { [
        Tip(id: 1, systemImage: "light.max", title: Text("Even light"),
            body: Text("Soft daylight without harsh shadows works best. Don't scan against a window.")),
        Tip(id: 2, systemImage: "square.on.square", title: Text("A plain surface"),
            body: Text("A matte table with some texture that contrasts with the object. Clear everything else away.")),
        Tip(id: 3, systemImage: "figure.walk.circle", title: Text("Slow, steady laps"),
            body: Text("Walk around at an even pace and keep the object in the frame. “Slow down” means frames are blurring.")),
        Tip(id: 4, systemImage: "arrow.triangle.2.circlepath", title: Text("Turn it over"),
            body: Text("After the first lap lay the object on its side and do another: the model gets its bottom.")),
        Tip(id: 5, systemImage: "sparkles", title: Text("Shiny and see-through things"),
            body: Text("Gloss and glass confuse the camera. Dull them with talc, dry shampoo or masking tape.")),
        Tip(id: 6, systemImage: "circle.grid.cross", title: Text("Small objects"),
            body: Text("Raise them on a stand, such as an upturned mug, and keep the phone 30–50 cm away.")),
    ] }

    var body: some View {
        List {
            ForEach(Self.tips) { tip in
                Section {
                    Label {
                        VStack(alignment: .leading, spacing: Spacing.x1) {
                            tip.title
                                .font(Typography.headline)
                                .foregroundStyle(.token(.fgPrimary))
                            tip.body
                                .font(Typography.subheadline)
                                .foregroundStyle(.token(.fgSecondary))
                        }
                    } icon: {
                        Image(systemName: tip.systemImage)
                            .foregroundStyle(.token(.fgPrimary))
                    }
                    .padding(.vertical, Spacing.x1)
                    .groupedListRow()
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .groupedListStyle()
        .navigationTitle(Text("Scanning tips"))
    }
}
