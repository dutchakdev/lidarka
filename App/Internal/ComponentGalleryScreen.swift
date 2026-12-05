import LidarkaUI
import SwiftUI

/// The design-system gallery (docs/dev/design-system.md): every token and component, light / dark /
/// capture, Dynamic Type up to AX5. Internal tool, English chrome.
struct ComponentGalleryScreen: View {
    var body: some View {
        ComponentGallery()
            .navigationTitle(Text(verbatim: "Components"))
            .navigationBarTitleDisplayMode(.inline)
    }
}
