import SwiftUI

@main
struct LidarkaApp: App {
    var body: some Scene {
        WindowGroup {
            CapabilitiesView(probe: DeviceProbe.current())
        }
    }
}
