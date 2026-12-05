import ScanCore
import Testing
@testable import Lidarka

@Suite("Device probe")
struct DeviceProbeTests {
    #if targetEnvironment(simulator)
    @MainActor
    @Test func simulatorIsLimited() {
        let probe = DeviceProbe.current()
        #expect(!probe.capabilities.hasLiDAR)
        #expect(probe.capabilities.tier == .limited)
        #expect(!probe.model.isEmpty)
    }
    #endif

    @MainActor
    @Test func systemVersionIsReadable() {
        #expect(!DeviceProbe.current().systemVersion.isEmpty)
    }

    @Test func everyModeHasASymbol() {
        for mode in CaptureMode.allCases {
            #expect(!mode.symbol.isEmpty)
        }
    }
}
