import Foundation
import Testing
@testable import ScanCore

@Suite("Capture bundle: status transitions, frames and leftovers")
struct CaptureBundleTests {
    static let device = CaptureDevice(model: "iPhone19,7", systemVersion: "27.3", tier: .full)
    static let start = Date(timeIntervalSince1970: 1_796_473_920)

    let library: URL

    init() throws {
        library = FileManager.default.temporaryDirectory
            .appendingPathComponent("lk-capture-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
    }

    static func newCapture(_ id: UUID = UUID(), mode: CaptureMode = .object) -> ScanManifest {
        ScanManifest.newCapture(id: id, name: "Скан 5 груд., 14:32", mode: mode, device: device, at: start)
    }

    @Test func aNewCaptureIsCapturingWithoutStats() {
        let manifest = Self.newCapture()
        #expect(manifest.status == .capturing)
        #expect(manifest.capture == nil)
        #expect(manifest.failure == nil)
        #expect(manifest.models.isEmpty)
        #expect(manifest.mode == .object)
    }

    @Test func onDeviceQueuesProcessingAndLaterKeepsRawData() throws {
        var processing = Self.newCapture()
        try processing.recordCaptureProgress(CaptureStats(frames: 40, passes: 1, durationSeconds: 30))
        #expect(processing.status == .capturing)
        try processing.finishCapture(as: .onDevice, name: "Ваза", stats: CaptureStats(frames: 186, passes: 3, durationSeconds: 312))
        #expect(processing.status == .processing)
        #expect(processing.name == "Ваза")
        #expect(processing.capture == CaptureStats(frames: 186, passes: 3, durationSeconds: 312))

        var later = Self.newCapture()
        try later.finishCapture(as: .later, name: "Ваза", stats: CaptureStats(frames: 10, passes: 1))
        #expect(later.status == .captured)
    }

    @Test func onlyACapturingBundleCanBeFinishedOrUpdated() throws {
        var manifest = Self.newCapture()
        try manifest.finishCapture(as: .later, name: "a", stats: CaptureStats(frames: 1, passes: 1))
        #expect(throws: CaptureTransitionError.notCapturing(.captured)) {
            try manifest.finishCapture(as: .onDevice, name: "b", stats: CaptureStats(frames: 1, passes: 1))
        }
        #expect(throws: CaptureTransitionError.notCapturing(.captured)) {
            try manifest.recordCaptureProgress(CaptureStats(frames: 2, passes: 1))
        }
        #expect(throws: CaptureTransitionError.notCapturing(.captured)) {
            try manifest.switchCaptureMode(to: .area)
        }
    }

    @Test func theModeSwitchesWhileCapturing() throws {
        var manifest = Self.newCapture()
        try manifest.switchCaptureMode(to: .area)
        #expect(manifest.mode == .area)
    }

    @Test func aFailedSessionIsRecordedWithTheChoice() throws {
        var manifest = Self.newCapture()
        let failure = ScanFailure(code: CaptureFailureCode.interrupted, message: "sensorFailed", at: Self.start)
        try manifest.finishCapture(as: .later, name: "x", stats: CaptureStats(frames: 30, passes: 1), failure: failure)
        #expect(manifest.status == .captured)
        #expect(manifest.failure?.code == "capture-interrupted")
    }

    @Test func quickLidarEndsReadyWithItsModel() throws {
        var manifest = Self.newCapture(mode: .quickLidar)
        let model = ModelEntry(
            path: "models/on-device.usdz", quality: .onDevice, pipelineVersion: "lidar-tsdf-1", createdAt: Self.start,
            triangles: 120_000, dimensionsMillimetres: Dimensions(x: 420, y: 310, z: 260), textureSize: 2048)
        try manifest.finishQuickLidarCapture(name: "Крісло", stats: CaptureStats(frames: 42, passes: 1, durationSeconds: 32), model: model)
        #expect(manifest.status == .ready)
        #expect(manifest.name == "Крісло")
        #expect(manifest.models == [model])
        #expect(manifest.bestModel == model)
        #expect(manifest.capture?.frames == 42)
        #expect(throws: CaptureTransitionError.notCapturing(.ready)) {
            try manifest.finishQuickLidarCapture(name: "x", stats: CaptureStats(frames: 1, passes: 1), model: model)
        }
        var unsafe = Self.newCapture(mode: .quickLidar)
        var bad = model
        bad.path = "../elsewhere.usdz"
        #expect(throws: ScanManifestError.invalidModelPath("../elsewhere.usdz")) {
            try unsafe.finishQuickLidarCapture(name: "x", stats: CaptureStats(frames: 1, passes: 1), model: bad)
        }
        #expect(unsafe.status == .capturing)
    }

    @Test func aQuickLidarFinalizeFailureKeepsTheRawData() throws {
        var manifest = Self.newCapture(mode: .quickLidar)
        let failure = ScanFailure(code: CaptureFailureCode.quickLidarFinalizeFailed, message: "empty mesh", at: Self.start)
        try manifest.finishCapture(as: .later, name: "x", stats: CaptureStats(frames: 12, passes: 1), failure: failure)
        #expect(manifest.status == .captured)
        #expect(manifest.failure?.code == "quick-lidar-finalize-failed")
    }

    @Test func theManifestSurvivesTheRoundTripWhileCapturing() throws {
        var manifest = Self.newCapture()
        try manifest.recordCaptureProgress(CaptureStats(frames: 12, passes: 1, durationSeconds: 9))
        let bundle = try ScanBundle.create(in: library, manifest: manifest)
        defer { try? FileManager.default.removeItem(at: library) }
        #expect(try bundle.readManifest() == manifest)
    }

    @Test func reviewChoiceFromTheSetting() {
        #expect(CaptureReviewChoice(settingValue: nil) == .onDevice)
        #expect(CaptureReviewChoice(settingValue: "on-device") == .onDevice)
        #expect(CaptureReviewChoice(settingValue: "onDevice") == .onDevice)
        #expect(CaptureReviewChoice(settingValue: "later") == .later)
        #expect(CaptureReviewChoice(settingValue: "Later") == .later)
        // No Mac companion yet: the maximum falls back to the device.
        #expect(CaptureReviewChoice(settingValue: "max") == .onDevice)
        #expect(CaptureReviewChoice.onDevice.rawValue == "on-device")
    }

    @Test func framesAreTheImagesSortedByName() throws {
        defer { try? FileManager.default.removeItem(at: library) }
        let images = library.appendingPathComponent("images", isDirectory: true)
        try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
        for name in ["IMG_0002.HEIC", "IMG_0001.HEIC", "IMG_0003.jpg", "notes.txt", ".hidden.heic"] {
            try Data([0]).write(to: images.appendingPathComponent(name))
        }
        try FileManager.default.createDirectory(at: images.appendingPathComponent("sub.heic", isDirectory: true), withIntermediateDirectories: true)
        let files = CaptureFrames.imageFiles(in: images).map(\.lastPathComponent)
        #expect(files == ["IMG_0001.HEIC", "IMG_0002.HEIC", "IMG_0003.jpg"])
        #expect(CaptureFrames.count(in: library.appendingPathComponent("missing")) == 0)
    }

    @Test func theThumbnailComesFromAFewShotsIn() {
        #expect(CaptureFrames.thumbnailIndex(frameCount: 0) == nil)
        #expect(CaptureFrames.thumbnailIndex(frameCount: 1) == 0)
        #expect(CaptureFrames.thumbnailIndex(frameCount: 3) == 2)
        #expect(CaptureFrames.thumbnailIndex(frameCount: 186) == 3)
    }

    @Test func emptyCapturesAreLeftoversAndFramedOnesAreNot() throws {
        defer { try? FileManager.default.removeItem(at: library) }
        let empty = try ScanBundle.create(in: library, manifest: Self.newCapture())
        let framed = try ScanBundle.create(in: library, manifest: Self.newCapture())
        try Data([0]).write(to: framed.imagesURL.appendingPathComponent("IMG_0001.HEIC"))
        var done = Self.newCapture()
        try done.finishCapture(as: .later, name: "x", stats: CaptureStats(frames: 0, passes: 0))
        try ScanBundle.create(in: library, manifest: done)
        let current = Self.newCapture()
        try ScanBundle.create(in: library, manifest: current)
        try FileManager.default.createDirectory(
            at: library.appendingPathComponent("junk.scan", isDirectory: true), withIntermediateDirectories: true)

        let leftovers = CaptureLeftovers.emptyCaptures(in: library, excluding: current.id)
        // By folder: on macOS a listed URL differs from the created one (/private, the trailing slash).
        #expect(leftovers.map(\.root.lastPathComponent) == [empty.root.lastPathComponent])
    }
}
