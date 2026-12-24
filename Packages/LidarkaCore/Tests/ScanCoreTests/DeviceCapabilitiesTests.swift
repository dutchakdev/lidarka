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

    @Test func fullTierHasEveryModeOfTheRelease() {
        for mode in ReleaseScope.current.listedModes {
            #expect(Self.iPhoneProWithLiDAR.availability(of: mode) == .available)
        }
        for mode in CaptureMode.allCases {
            #expect(Self.iPhoneProWithLiDAR.availability(of: mode, in: .everything) == .available)
        }
    }

    /// 1.0 has neither rooms nor the Mac app: nothing says a mode works here when it doesn't. AI
    /// cleanup is in while its iPhone gate holds (docs/release/1.0-plan.md, G2).
    @Test func thisReleaseHasNoRoomsAndNoMacApp() {
        #expect(ReleaseScope.current == ReleaseScope(roomMode: false, macApp: false, aiProcessing: true))
        #expect(ReleaseScope.current.listedModes == [.object, .quickLidar, .area, .photos])
        #expect(ReleaseScope.everything.listedModes == CaptureMode.allCases)
        #expect(Self.iPhoneProWithLiDAR.availability(of: .room) == .unavailable(.notInRelease))
        #expect(Self.iPadPro2020.availability(of: .object) == .unavailable(.noObjectCapture))
        #expect(Self.iPadPro2020.availability(of: .area) == .unavailable(.noObjectCapture))
        #expect(Self.iPadPro2020.availability(of: .quickLidar) == .available)
        #expect(CaptureModeMenu.modes(for: Self.iPadPro2020) == [.quickLidar])
        // No device captures for a Mac that isn't there, and none offers rooms.
        for lidar in [false, true] {
            for objectCapture in [false, true] {
                for roomPlan in [false, true] {
                    let device = DeviceCapabilities(
                        hasLiDAR: lidar, supportsObjectCapture: objectCapture, supportsRoomPlan: roomPlan,
                        supportsNativeSplatRendering: false)
                    for mode in CaptureMode.allCases {
                        #expect(device.availability(of: mode) != .captureOnly, "\(device) \(mode)")
                    }
                    #expect(device.availability(of: .room) != .available, "\(device)")
                }
            }
        }
    }

    /// The screenshot run shoots the 1.0 set without AI cleanup from the same build: in the screenshot
    /// mode only, `-LKScreenshotAI no` switches it off; nothing else changes (docs/dev/screenshots.md).
    @Test func theScreenshotModeCanSwitchAICleanupOff() {
        let scope = ReleaseScope(roomMode: false, macApp: false, aiProcessing: true)
        let off = ReleaseScope(roomMode: false, macApp: false, aiProcessing: false)
        #expect(scope.screenshotVariant(["Lidarka", "-LKScreenshotFixture", "light", "-LKScreenshotAI", "no"]) == off)
        #expect(scope.screenshotVariant(["Lidarka", "-LKScreenshotAI", "no", "-LKScreenshotFixture", "dark"]) == off)
        // Without the screenshot mode, with another value or without one: as built.
        #expect(scope.screenshotVariant(["Lidarka", "-LKScreenshotAI", "no"]) == scope)
        #expect(scope.screenshotVariant(["Lidarka", "-LKScreenshotFixture", "light", "-LKScreenshotAI", "yes"]) == scope)
        #expect(scope.screenshotVariant(["Lidarka", "-LKScreenshotFixture", "light", "-LKScreenshotAI"]) == scope)
        #expect(scope.screenshotVariant(["Lidarka"]) == scope)
        // It never switches anything on.
        #expect(off.screenshotVariant(["Lidarka", "-LKScreenshotFixture", "light", "-LKScreenshotAI", "yes"]) == off)
        #expect(ReleaseScope.everything.screenshotVariant(["Lidarka", "-LKScreenshotFixture", "light", "-LKScreenshotAI", "no"])
            == ReleaseScope(roomMode: true, macApp: true, aiProcessing: false))
    }

    @Test func withTheMacAppTheLidarTierCapturesObjectsForTheMac() {
        let device = Self.iPadPro2020
        #expect(device.availability(of: .quickLidar, in: .everything) == .available)
        #expect(device.availability(of: .object, in: .everything) == .captureOnly)
        #expect(device.availability(of: .area, in: .everything) == .captureOnly)
        #expect(device.availability(of: .room, in: .everything) == .available)
    }

    @Test func roomNeedsRoomPlan() {
        var device = Self.iPhoneProWithLiDAR
        device.supportsRoomPlan = false
        #expect(device.availability(of: .room, in: .everything) == .unavailable(.noRoomPlan))
    }

    @Test func limitedTierCapturesNothing() {
        for mode in CaptureMode.allCases where mode != .photos {
            #expect(Self.iPhoneWithoutLiDAR.availability(of: mode) == .unavailable(.noLiDAR))
            #expect(Self.iPhoneWithoutLiDAR.availability(of: mode, in: .everything) == .unavailable(.noLiDAR))
        }
    }
}
