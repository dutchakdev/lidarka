import ScanCore
import SwiftUI

extension DeviceProbe {
    /// Until the root sets the real probe (previews, tests): no LiDAR.
    static let unknown = DeviceProbe(
        model: "", systemVersion: "",
        capabilities: DeviceCapabilities(
            hasLiDAR: false, supportsObjectCapture: false, supportsRoomPlan: false, supportsNativeSplatRendering: false))

    /// A device with LiDAR can scan; without it the app runs in the limited mode (S27).
    var canScan: Bool { capabilities.tier != .limited }
}

extension EnvironmentValues {
    /// The device's capabilities, probed once by the root.
    @Entry var deviceProbe: DeviceProbe = .unknown
}
