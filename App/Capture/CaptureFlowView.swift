import SwiftUI

/// The capture flow (S03 camera permission, S06–S11, S29), presented full-screen from the
/// library's Scan button. Contract with the library and processing:
/// - a capture creates its bundle with `ScanBundle.create(in: libraryRoot, …)` at the start
///   (`status = .capturing`) and writes frames into `bundle.imagesURL`, so a crash loses nothing;
/// - on finish it sets `status = .captured` (process later) or `.processing` (queued for
///   on-device reconstruction, picked up by the processing queue), fills `capture`, writes
///   `thumbnail.jpg`, and calls `onClose(id)`; cancelling deletes the bundle and calls `onClose(nil)`.
///
/// Placeholder until the capture flow lands (docs/specs: capture flow).
struct CaptureFlowView: View {
    let libraryRoot: URL
    let onClose: (_ createdScan: UUID?) -> Void

    init(libraryRoot: URL, onClose: @escaping (_ createdScan: UUID?) -> Void) {
        self.libraryRoot = libraryRoot
        self.onClose = onClose
    }

    var body: some View {
        NavigationStack {
            ContentUnavailableView {
                Label { Text(verbatim: "Capture") } icon: { Image(systemName: "viewfinder") }
            } description: {
                Text(verbatim: "The capture flow lands here.")
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { onClose(nil) } label: { Image(systemName: "xmark") }
                }
            }
        }
    }
}
