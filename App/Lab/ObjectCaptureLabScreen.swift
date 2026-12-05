import SwiftUI

/// Placeholder: the S1 spike (docs/specs/2026-12-05-spike-s1-object-capture.md) replaces it.
struct ObjectCaptureLabScreen: View {
    var body: some View {
        ContentUnavailableView {
            Label { Text(verbatim: "Object Capture lab") } icon: { Image(systemName: "flask") }
        } description: {
            Text(verbatim: "The S1 spike lands here.")
        }
        .navigationTitle(Text(verbatim: "Object Capture lab"))
    }
}
