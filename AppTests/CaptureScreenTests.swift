import Foundation
import ScanCore
import SwiftUI
import Testing
import UIKit
@testable import Lidarka

/// The screens render in every step and at the largest text sizes; the Simulator shows «Зйомка
/// недоступна» instead of a camera; the gate picks permission or camera; the thumbnail is 512 px.
@MainActor
@Suite("Capture screens")
struct CaptureScreenTests {
    static let capabilities = DeviceCapabilities(
        hasLiDAR: true, supportsObjectCapture: true, supportsRoomPlan: true, supportsNativeSplatRendering: false)

    static func environment(
        supported: Bool = true, access: CameraAccess = .authorized, driver: FakeCaptureSession? = nil
    ) -> CaptureEnvironment {
        CaptureEnvironment(
            capabilities: capabilities,
            device: CaptureHarness.device,
            isObjectCaptureSupported: supported,
            camera: CameraPermission(status: { access }, request: { true }),
            makeDriver: { driver },
            monitorsDevice: false,
            announce: { _, _ in })
    }

    @discardableResult
    static func render<V: View>(_ view: V, size: DynamicTypeSize = .large) -> UIView {
        let host = UIHostingController(rootView: view.environment(\.dynamicTypeSize, size))
        host.view.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        return host.view
    }

    // MARK: Simulator and gate

    #if targetEnvironment(simulator)
    @Test func theSimulatorHasNoObjectCapture() {
        #expect(!ObjectCaptureAvailability.isSupported)
        #expect(ObjectCaptureAvailability.makeDriver() == nil)
        let live = CaptureEnvironment.live()
        #expect(live.modes.isEmpty)
        #expect(CaptureGate.gate(for: live) == .unsupported)
    }

    @Test func theFlowShowsUnavailableOnTheSimulatorWithoutCrashing() {
        let root = FileManager.default.temporaryDirectory.appending(path: "capture-sim-\(UUID().uuidString)")
        var closed: [UUID?] = []
        let view = Self.render(CaptureFlowView(libraryRoot: root) { closed.append($0) })
        #expect(view.bounds.width == 402)
        #expect(closed.isEmpty)
        // Nothing was written: no camera session, no bundle.
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }
    #endif

    @Test func theGateAsksForTheCameraFirst() {
        #expect(CaptureGate.gate(for: Self.environment(supported: false)) == .unsupported)
        #expect(CaptureGate.gate(for: Self.environment(access: .notDetermined)) == .permission(.notDetermined))
        #expect(CaptureGate.gate(for: Self.environment(access: .denied)) == .permission(.denied))
        #expect(CaptureGate.gate(for: Self.environment(access: .authorized)) == .camera)
    }

    @Test func aDeviceWithoutObjectCaptureModesIsUnsupported() {
        var environment = Self.environment()
        environment.capabilities = DeviceCapabilities(
            hasLiDAR: true, supportsObjectCapture: false, supportsRoomPlan: true, supportsNativeSplatRendering: false)
        #expect(environment.modes.isEmpty)
        #expect(CaptureGate.gate(for: environment) == .unsupported)
        #expect(Self.environment().modes == [.object, .area])
    }

    @Test(arguments: [CameraAccess.notDetermined, .denied, .authorized])
    func theGateRendersEachAccess(_ access: CameraAccess) {
        let root = FileManager.default.temporaryDirectory.appending(path: "capture-gate-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let view = CaptureFlowView(
            libraryRoot: root, environment: Self.environment(access: access, driver: FakeCaptureSession())) { _ in }
        Self.render(view)
        Self.render(view, size: .accessibility5)
        UIApplication.shared.isIdleTimerDisabled = false
    }

    @Test func thePermissionAndUnsupportedScreensRender() {
        Self.render(CapturePermissionView(isRequesting: false, onContinue: {}, onClose: {}).captureTheme())
        Self.render(CapturePermissionView(isRequesting: true, onContinue: {}, onClose: {}).captureTheme(), size: .accessibility5)
        Self.render(CaptureUnsupportedView {})
    }

    // MARK: Every step

    /// The model in each step the screen switches on.
    static func models(_ harness: CaptureHarness) -> [(String, CaptureModel)] {
        var models: [(String, CaptureModel)] = []
        let starting = harness.makeModel()
        starting.start()
        models.append(("starting", starting))
        models.append(("aiming", harness.aiming()))
        let area = harness.aiming(mode: .area)
        models.append(("aiming area", area))

        let detecting = harness.aiming()
        detecting.shutter()
        detecting.handle(.state(.detecting))
        models.append(("detecting", detecting))

        let capturing = harness.capturing()
        capturing.handle(.shots(84))
        capturing.handle(.feedback([.movingTooFast], notFlippable: false))
        capturing.thermalStateChanged(.serious)
        models.append(("capturing", capturing))

        let manual = harness.capturing()
        manual.setAutoCapture(false)
        manual.batteryChanged(level: 0.08, isCharging: false)
        models.append(("capturing manual", manual))

        let paused = harness.capturing()
        paused.pauseByUser()
        models.append(("paused", paused))

        let between = harness.capturing()
        between.handle(.shots(92))
        between.handle(.passCompleted(true))
        models.append(("between passes", between))

        let notFlippable = harness.capturing()
        notFlippable.handle(.feedback([], notFlippable: true))
        notFlippable.endPass()
        models.append(("between passes, not flippable", notFlippable))

        let hinted = harness.capturing()
        hinted.handle(.shots(170))
        hinted.handle(.feedback([.objectNotDetected, .tooClose], notFlippable: false))
        harness.world.now += CaptureGuidanceTracker.stallAfter
        hinted.refreshGuidance()
        models.append(("capturing, near the limit, stalled with a hint", hinted))

        let boxHint = harness.aiming()
        boxHint.shutter()
        boxHint.handle(.state(.detecting))
        boxHint.handle(.feedback([.lowLight], notFlippable: false))
        harness.world.now += CaptureGuidanceTracker.persistAfter
        boxHint.refreshGuidance()
        models.append(("detecting with a hint", boxHint))

        let areaFull = harness.capturing(mode: .area)
        areaFull.handle(.shots(200))
        models.append(("capturing area at the limit", areaFull))

        let review = harness.capturing()
        review.handle(.shots(186))
        review.goToReview()
        models.append(("review", review))

        let failed = harness.capturing()
        failed.handle(.state(.failed(.sensorFailed)))
        models.append(("failed", failed))

        let call = harness.capturing()
        call.callChanged(isActive: true)
        models.append(("call", call))

        let hot = harness.capturing()
        hot.thermalStateChanged(.critical)
        models.append(("overheated", hot))

        let busy = harness.capturing()
        busy.cameraInterrupted(byOtherApp: true, bySystemPressure: false)
        models.append(("camera busy", busy))

        let full = harness.capturing()
        full.handle(.shots(12))
        full.freeSpaceChanged(100_000_000)
        models.append(("storage full", full))
        return models
    }

    @Test func everyStepRendersAtDefaultAndLargestTextSizes() {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        for (name, model) in Self.models(harness) {
            let view = CaptureStageView(model: model, onTipsDismissedForever: {}).captureTheme()
            #expect(Self.render(view).bounds.height == 874, "\(name)")
            Self.render(view, size: .xxxLarge)
            Self.render(view, size: .accessibility5)
            model.tearDown()
        }
    }

    @Test func noRoomAndSavingRender() {
        let harness = CaptureHarness()
        defer { harness.cleanUp() }
        harness.world.freeBytes = 1
        let model = harness.makeModel()
        model.start()
        #expect(model.step == .noRoom(freeBytes: 1))
        Self.render(CaptureStageView(model: model, onTipsDismissedForever: {}).captureTheme())
        Self.render(CaptureSavingView().captureTheme(), size: .accessibility5)
    }

    @Test func theTipsSheetRenders() {
        Self.render(CaptureTipsSheet(onDone: {}, onDontShowAgain: {}))
        Self.render(CaptureTipsSheet(onDone: {}, onDontShowAgain: {}), size: .accessibility5)
        #expect(CaptureTipsSheet.tips.count == 4)
        #expect(Set(CaptureTipsSheet.tips.map(\.id)) == [1, 2, 3, 4])
        Self.render(CaptureTipsSheet(tips: CaptureTipsSheet.quickLidarTips, onDone: {}), size: .accessibility5)
        #expect(CaptureTipsSheet.quickLidarTips.map(\.id) == [1, 2, 3, 4])
    }

    @Test func everyIssueAndHintHasASymbol() {
        for issue in CaptureIssue.allCases {
            #expect(!issue.symbol.isEmpty)
            #expect(UIImage(systemName: issue.symbol) != nil, "\(issue): \(issue.symbol)")
        }
        for hint in [CaptureHint.adjustBox, .layOnSide, .areaOverlap] {
            #expect(UIImage(systemName: hint.symbol) != nil, "\(hint): \(hint.symbol)")
        }
        let stalled = CaptureGuidance(issue: nil, isStalled: true)
        #expect(UIImage(systemName: stalled.symbol) != nil, "stalled: \(stalled.symbol)")
        for tip in CaptureTipsSheet.tips + CaptureTipsSheet.quickLidarTips {
            #expect(UIImage(systemName: tip.symbol) != nil, "tip \(tip.id): \(tip.symbol)")
        }
    }

    // MARK: Thumbnail

    @Test func theThumbnailIs512PixelsOnItsLongSide() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "capture-thumb-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let frame = folder.appending(path: "IMG_0001.jpg")
        try CaptureFixtures.jpeg(width: 1440, height: 1920).write(to: frame)
        let thumbnail = folder.appending(path: "thumbnail.jpg")

        #expect(CaptureThumbnail.make(from: frame, to: thumbnail))
        #expect(CaptureFixtures.pixelSize(of: thumbnail) == CGSize(width: 384, height: 512))
    }

    @Test func anUnreadableFrameLeavesNoThumbnail() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "capture-thumb-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let frame = folder.appending(path: "IMG_0001.jpg")
        try Data("not an image".utf8).write(to: frame)
        let thumbnail = folder.appending(path: "thumbnail.jpg")
        #expect(!CaptureThumbnail.make(from: frame, to: thumbnail))
        #expect(!FileManager.default.fileExists(atPath: thumbnail.path))
    }
}
