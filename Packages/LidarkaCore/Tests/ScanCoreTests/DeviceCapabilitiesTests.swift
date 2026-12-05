import Testing
@testable import ScanCore

@Suite("Device tiers and mode availability")
struct DeviceCapabilitiesTests {
    static let iPhoneProWithLiDAR = DeviceCapabilities(
        hasLiDAR: true, supportsObjectCapture: true, supportsRoomPlan: true, supportsNativeSplatRendering: true)
    static let iPadPro2020 = DeviceCapabilities(
        hasLiDAR: true, supportsObjectCapture: false, supportsRoomPlan: true, supportsNativeSplatRendering: false)
    static let iPhoneWithoutLiDAR = DeviceCapabilities(
        hasLiDAR: false, supportsObjectCapture: false, supportsRoomPlan: false, supportsNativeSplatRendering: true)

    @Test("tier follows LiDAR and Object Capture", arguments: [
        (iPhoneProWithLiDAR, DeviceTier.full),
        (iPadPro2020, .lidar),
        (iPhoneWithoutLiDAR, .limited),
    ])
    func tier(capabilities: DeviceCapabilities, expected: DeviceTier) {
        #expect(capabilities.tier == expected)
    }

    @Test func fullTierHasEveryMode() {
        for mode in CaptureMode.allCases {
            #expect(Self.iPhoneProWithLiDAR.availability(of: mode) == .available)
        }
    }

    @Test func lidarTierCapturesObjectsForTheMac() {
        let device = Self.iPadPro2020
        #expect(device.availability(of: .quickLidar) == .available)
        #expect(device.availability(of: .object) == .captureOnly)
        #expect(device.availability(of: .area) == .captureOnly)
        #expect(device.availability(of: .room) == .available)
    }

    @Test func roomNeedsRoomPlan() {
        var device = Self.iPhoneProWithLiDAR
        device.supportsRoomPlan = false
        #expect(device.availability(of: .room) == .unavailable(.noRoomPlan))
    }

    @Test func limitedTierCapturesNothing() {
        for mode in CaptureMode.allCases {
            #expect(Self.iPhoneWithoutLiDAR.availability(of: mode) == .unavailable(.noLiDAR))
        }
    }
}
