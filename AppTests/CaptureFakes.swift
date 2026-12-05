import Foundation
import ImageIO
import ScanCore
import SwiftUI
import Testing
import UIKit
@testable import Lidarka

/// `ObjectCaptureSession` stand-in: records the calls, answers like the session would, and can push
/// events through the stream the model listens to.
@MainActor
final class FakeCaptureSession: CaptureSessionDriving {
    var maximumShots = 200
    var isAutoCaptureEnabled = true
    /// `startDetecting()`'s answer: false means no surface under the reticle.
    var detects = true
    private(set) var calls: [String] = []
    private(set) var imagesDirectory: URL?
    private(set) var checkpointDirectory: URL?
    private var continuation: AsyncStream<CaptureSessionEvent>.Continuation?

    func count(_ call: String) -> Int {
        calls.filter { $0 == call }.count
    }

    var lastPauseCall: String? {
        calls.last { $0 == "pause" || $0 == "resume" }
    }

    /// Delivers an event the way the real session does: through the stream.
    func send(_ event: CaptureSessionEvent) {
        continuation?.yield(event)
    }

    func start(imagesDirectory: URL, checkpointDirectory: URL) -> AsyncStream<CaptureSessionEvent> {
        calls.append("start")
        self.imagesDirectory = imagesDirectory
        self.checkpointDirectory = checkpointDirectory
        let (stream, continuation) = AsyncStream.makeStream(of: CaptureSessionEvent.self)
        self.continuation = continuation
        return stream
    }

    func startDetecting() -> Bool {
        calls.append("startDetecting")
        return detects
    }

    func resetDetection() { calls.append("resetDetection") }
    func startCapturing() { calls.append("startCapturing") }
    func beginNewScanPass() { calls.append("beginNewScanPass") }
    func beginNewScanPassAfterFlip() { calls.append("beginNewScanPassAfterFlip") }
    func requestImageCapture() { calls.append("requestImageCapture") }
    func pause() { calls.append("pause") }
    func resume() { calls.append("resume") }
    func finish() { calls.append("finish") }
    func cancel() { calls.append("cancel") }

    func cameraView(hidesReticle: Bool) -> AnyView {
        AnyView(Color.black)
    }

    func pointCloudView() -> AnyView? {
        AnyView(Color.gray)
    }
}

/// What the flow hands back: `onClose` and the VoiceOver announcements.
@MainActor
final class CaptureRecorder {
    var closed: [UUID?] = []
    var announcements: [(text: String, isImportant: Bool)] = []
}

/// A mutable clock and free-space reading for the model.
@MainActor
final class CaptureWorld {
    var now = Date(timeIntervalSince1970: 1_796_473_920)
    var freeBytes: Int64? = 50_000_000_000
}

/// A library folder per test, a fake session and a model wired to them.
@MainActor
struct CaptureHarness {
    let root: URL
    let fake = FakeCaptureSession()
    let recorder = CaptureRecorder()
    let world = CaptureWorld()

    static let device = CaptureDevice(model: "iPhone19,7", systemVersion: "26.2", tier: .full)

    init() {
        root = FileManager.default.temporaryDirectory
            .appending(path: "capture-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    func makeModel(
        mode: CaptureMode = .object,
        modes: [CaptureMode] = [.object, .area],
        settings: CaptureSettings = CaptureSettings(tipsDismissed: true)
    ) -> CaptureModel {
        let recorder = recorder
        let world = world
        return CaptureModel(
            libraryRoot: root,
            modes: modes,
            initialMode: mode,
            device: Self.device,
            settings: settings,
            driver: fake,
            now: { MainActor.assumeIsolated { world.now } },
            freeBytes: { MainActor.assumeIsolated { world.freeBytes } },
            announce: { text, isImportant in recorder.announcements.append((text, isImportant)) },
            onClose: { id in MainActor.assumeIsolated { recorder.closed.append(id) } })
    }

    /// A started model at S06 (the session reported `.ready`).
    func aiming(mode: CaptureMode = .object, settings: CaptureSettings = CaptureSettings(tipsDismissed: true)) -> CaptureModel {
        let model = makeModel(mode: mode, settings: settings)
        model.start()
        model.handle(.state(.ready))
        return model
    }

    /// A model shooting the first pass (S09).
    func capturing(mode: CaptureMode = .object) -> CaptureModel {
        let model = aiming(mode: mode)
        if mode == .object {
            model.shutter()
            model.handle(.state(.detecting))
            model.startCapture()
        } else {
            model.shutter()
        }
        model.handle(.state(.capturing))
        return model
    }

    func manifest(of model: CaptureModel) throws -> ScanManifest {
        try #require(model.bundle).readManifest()
    }

    func cleanUp() {
        try? FileManager.default.removeItem(at: root)
    }
}

enum CaptureFixtures {
    /// A grey JPEG, as large as a frame needs to be for the thumbnail to scale it down.
    static func jpeg(width: Int = 1024, height: Int = 768) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: width, height: height)
        return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.6) { context in
            UIColor.gray.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }

    /// Frames as Object Capture would leave them in `capture/images/`.
    static func writeFrames(_ count: Int, into folder: URL) throws {
        let data = jpeg()
        for index in 1...count {
            try data.write(to: folder.appending(path: String(format: "IMG_%04d.jpg", index)))
        }
    }

    static func pixelSize(of url: URL) -> CGSize? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        return CGSize(width: width, height: height)
    }
}

/// Polls until `condition` holds (the model finishes asynchronously), up to `timeout`.
@MainActor
func waitUntil(timeout: Duration = .seconds(5), _ condition: () -> Bool) async -> Bool {
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: timeout)
    while !condition() {
        if clock.now >= deadline { return false }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return true
}
