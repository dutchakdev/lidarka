import Foundation
import FusionCore
import ScanCore
import SwiftUI
import Testing
import UIKit
@testable import Lidarka

/// S12 in the flow: which devices get Quick LiDAR, the hand-over from Object Capture, and the
/// screen rendering in every step at the largest text sizes.
@MainActor
@Suite("Quick LiDAR screen and mode switching")
struct QuickLidarScreenTests {
    static let lidarOnly = DeviceCapabilities(
        hasLiDAR: true, supportsObjectCapture: false, supportsRoomPlan: true, supportsNativeSplatRendering: false)

    static func environment(
        capabilities: DeviceCapabilities = CaptureScreenTests.capabilities, objectCapture: Bool = true, quickLidar: Bool = true
    ) -> CaptureEnvironment {
        CaptureEnvironment(
            capabilities: capabilities,
            device: CaptureHarness.device,
            isObjectCaptureSupported: objectCapture,
            camera: CameraPermission(status: { .authorized }, request: { true }),
            makeDriver: { FakeCaptureSession() },
            monitorsDevice: false,
            announce: { _, _ in },
            isQuickLidarSupported: quickLidar,
            makeQuickLidarSession: { FakeQuickLidarSession() })
    }

    // MARK: Modes

    #if targetEnvironment(simulator)
    @Test func theSimulatorHasNoQuickLidar() {
        #expect(!QuickLidarAvailability.isSupported)
        #expect(QuickLidarAvailability.makeSession() == nil)
        #expect(!CaptureEnvironment.live().isQuickLidarSupported)
    }
    #endif

    @Test func everyLidarDeviceGetsQuickLidar() {
        #expect(Self.environment().modes == [.object, .quickLidar, .area])
        // iPad Pro 2020 (A12Z): no Object Capture, Quick LiDAR alone.
        let tierB = Self.environment(capabilities: Self.lidarOnly, objectCapture: false)
        #expect(tierB.modes == [.quickLidar])
        #expect(CaptureGate.gate(for: tierB) == .camera)
        let noLidar = DeviceCapabilities(
            hasLiDAR: false, supportsObjectCapture: false, supportsRoomPlan: false, supportsNativeSplatRendering: false)
        #expect(Self.environment(capabilities: noLidar).modes.isEmpty)
    }

    @Test func objectCaptureHandsOverToQuickLidar() throws {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        var handOffs: [CaptureMode] = []
        let model = CaptureModel(
            libraryRoot: harness.root, modes: [.object, .quickLidar, .area], initialMode: .object,
            device: CaptureHarness.device, settings: CaptureSettings(tipsDismissed: true), driver: harness.fake,
            onHandOff: { handOffs.append($0) },
            onClose: { _ in Issue.record("a hand-over is not a close") })
        model.start()
        model.handle(.state(.ready))
        let bundle = try #require(model.bundle)
        model.selectMode(.quickLidar)
        #expect(handOffs == [.quickLidar])
        #expect(model.step == .closed)
        #expect(harness.fake.count("cancel") == 1)
        #expect(!FileManager.default.fileExists(atPath: bundle.root.path))
    }

    @Test func theModeCardKnowsQuickLidar() {
        #expect(CaptureL10n.title(of: .quickLidar).key == "Quick LiDAR")
        #expect(CaptureL10n.summary(of: .quickLidar).key != CaptureL10n.summary(of: .object).key)
    }

    // MARK: Rendering

    @Test(arguments: [DynamicTypeSize.large, .accessibility5])
    func theStepsRender(_ size: DynamicTypeSize) async throws {
        guard QuickLidarFixtures.hasMetal else { return }
        let harness = QuickLidarHarness()
        defer { harness.cleanUp() }

        let starting = harness.makeModel()
        starting.start()
        CaptureScreenTests.render(QuickLidarStageView(model: starting).captureTheme(), size: size)
        starting.discard()

        let ready = try await harness.ready()
        CaptureScreenTests.render(QuickLidarStageView(model: ready).captureTheme(), size: size)
        ready.discard()

        let recording = try await harness.recording(frames: 3)
        recording.thermalStateChanged(.serious)
        recording.batteryChanged(level: 0.08, isCharging: false)
        CaptureScreenTests.render(QuickLidarStageView(model: recording).captureTheme(), size: size)
        CaptureScreenTests.render(QuickLidarFinalizingOverlay(model: recording).captureTheme(), size: size)
        CaptureScreenTests.render(QuickLidarPauseView(model: recording, onCancel: {}).captureTheme(), size: size)
        recording.scenePhaseChanged(.background)
        recording.scenePhaseChanged(.active)
        #expect(recording.pauseScreen == .background)
        CaptureScreenTests.render(QuickLidarStageView(model: recording).captureTheme(), size: size)
        recording.discard()

        let full = try await harness.ready()
        harness.world.freeBytes = 1_000
        full.record()
        CaptureScreenTests.render(QuickLidarStageView(model: full).captureTheme(), size: size)
        full.discard()

        CaptureScreenTests.render(QuickLidarLegend().captureTheme(), size: size)
        CaptureScreenTests.render(QuickLidarExtentChip(extent: SIMD3(4.2, 3.1, 2.6)).captureTheme(), size: size)
        for hint in [DistanceHint.good(1.8), .tooClose(0.2), .tooFar(3.4), .unknown] {
            CaptureScreenTests.render(QuickLidarDistanceChip(hint: hint).captureTheme(), size: size)
        }
        for issue in QuickLidarModel.Issue.allCases {
            CaptureScreenTests.render(QuickLidarIssueChip(issue: issue).captureTheme(), size: size)
        }
    }

    @Test func theChipsReadLikeTheSheet() {
        func uk(_ resource: LocalizedStringResource) -> String {
            var resource = resource
            resource.locale = Locale(identifier: "uk")
            return String(localized: resource)
        }
        #expect(uk(CaptureL10n.distanceGood("1,8")) == "1,8 м · добре")
        #expect(uk(CaptureL10n.sceneExtent("4,2", "3,1", "2,6")) == "4,2 × 3,1 × 2,6 м")
        #expect(uk(CaptureL10n.coverageGood) == "знято")
        #expect(uk(CaptureL10n.coveragePartial) == "частково")
        #expect(uk(CaptureL10n.coverageNone) == "немає")
        #expect(uk(CaptureL10n.detailNormal) == "Звичайна")
        #expect(uk(CaptureL10n.detailHigh) == "Висока")
        #expect(uk(CaptureL10n.limitArea) == "Обмежити")
        #expect(uk(CaptureL10n.modeQuickLidar) == "Швидкий LiDAR")
    }

    #if DEBUG || LIDARKA_INTERNAL
    /// The internal overlay shows the live mesh's buffer and says when it is full.
    @Test func theDiagnosticsSayWhenTheLiveMeshIsFull() {
        typealias Counts = MetalFusionEngine.PreviewCounts
        let line = { (counts: Counts) in QuickLidarDiagnosticsView.triangles(counts, capacity: 400_000) }
        #expect(line(Counts()) == "tri 0 / 400k")
        #expect(line(Counts(good: 200_000, partial: 112_345, wanted: 312_345)) == "tri 312k / 400k")
        #expect(line(Counts(good: 150_000, partial: 250_000, wanted: 612_000)) == "tri 400k / 400k FULL +212k")
        #expect(Counts(good: 150_000, partial: 250_000, wanted: 400_000).isFull == false)
        // Past stride 1, the stride.
        #expect(line(Counts(good: 100_000, partial: 40_000, wanted: 140_000, stride: 2)) == "tri 140k / 400k ·2")
        #expect(line(Counts(good: 150_000, partial: 250_000, wanted: 412_000, stride: 4)) == "tri 400k / 400k ·4 FULL +12k")
    }
    #endif
}
