import SwiftUI

/// Placeholder: the design-system gallery (docs/specs/2026-12-05-design-system.md) replaces it.
struct ComponentGalleryScreen: View {
    var body: some View {
        ContentUnavailableView {
            Label { Text(verbatim: "Components") } icon: { Image(systemName: "square.grid.2x2") }
        } description: {
            Text(verbatim: "The design-system gallery lands with step 1.")
        }
        .navigationTitle(Text(verbatim: "Components"))
    }
}
