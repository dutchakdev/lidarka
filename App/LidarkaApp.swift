import SwiftUI

@main
struct LidarkaApp: App {
    @State private var library = LibraryModel(root: LibraryLocation.scans)
    @State private var probe = DeviceProbe.current()
    @State private var processing = ProcessingRunner.live(root: LibraryLocation.scans)
    @State private var support: SupportStore

    init() {
        AppSession.begin()
        // The supporter purchase listens to Transaction.updates from launch (docs/dev/support-purchase.md).
        let support = SupportStore()
        support.start()
        _support = State(initialValue: support)
    }

    var body: some Scene {
        WindowGroup {
            RootView(library: library, probe: probe, processing: processing, support: support)
        }
    }
}
