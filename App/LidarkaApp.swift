import SwiftUI

@main
struct LidarkaApp: App {
    @State private var library = LibraryModel(root: LibraryLocation.scans)
    @State private var probe = DeviceProbe.current()

    var body: some Scene {
        WindowGroup {
            RootView(library: library, probe: probe)
        }
    }
}
