import Foundation
import FusionCore
import ScanCore
import SwiftUI
import Testing
@testable import Lidarka

/// What the tests watch from the outside.
@MainActor
final class QuickLidarRecorder {
    var closed: [UUID?] = []
    var handOffs: [CaptureMode] = []
}

/// A Quick LiDAR model over a temporary library, a scripted camera and the Simulator's Metal.
@MainActor
struct QuickLidarHarness {
    let root = QuickLidarFixtures.temporaryDirectory("quick-lidar")
    let session = FakeQuickLidarSession()
    let recorder = QuickLidarRecorder()
    let world = CaptureWorld()
    let clock = TestClock()

    /// A clock the tests move by hand.
    @MainActor
    final class TestClock {
        var now: Duration = .zero
    }

    func makeModel(modes: [CaptureMode] = [.object, .quickLidar, .area]) -> QuickLidarModel {
        let recorder = recorder
        let world = world
        let clock = clock
        return QuickLidarModel(
            libraryRoot: root,
            modes: modes,
            device: CaptureHarness.device,
            session: session,
            now: { MainActor.assumeIsolated { world.now } },
            uptime: { MainActor.assumeIsolated { clock.now } },
            freeBytes: { MainActor.assumeIsolated { world.freeBytes } },
            availableMemory: { 1_000_000_000 },
            makePreview: { _ in nil },
            onHandOff: { mode in MainActor.assumeIsolated { recorder.handOffs.append(mode) } },
            onClose: { id in MainActor.assumeIsolated { recorder.closed.append(id) } })
    }

    /// Started, one frame in: `.ready`.
    func ready(modes: [CaptureMode] = [.object, .quickLidar, .area]) async throws -> QuickLidarModel {
        let model = makeModel(modes: modes)
        model.start()
        try await send(model, [QuickLidarFixtures.frame(0)])
        try #require(await eventually { model.step == .ready })
        return model
    }

    /// Recording, with `frames` fused.
    func recording(frames: Int = 30) async throws -> QuickLidarModel {
        let model = try await ready()
        model.record()
        try #require(model.step == .recording)
        // The volume is made on the fusion queue; frames that arrive before it only aim.
        var index = 1
        while model.stats.fusedFrames < frames, index < 400 {
            try await send(model, [QuickLidarFixtures.frame(index)])
            index += 1
        }
        try #require(model.stats.fusedFrames >= frames)
        return model
    }

    func send(_ model: QuickLidarModel, _ frames: [QuickLidarFrame]) async throws {
        for frame in frames {
            session.send(frame)
            await model.settle()
        }
        // The numbers reach the main actor through a task.
        for _ in 0..<5 { await Task.yield() }
    }

    func manifest(_ model: QuickLidarModel) throws -> ScanManifest {
        try #require(model.bundle).readManifest()
    }

    func cleanUp() {
        try? FileManager.default.removeItem(at: root)
    }
}

@MainActor
@Suite("Quick LiDAR: the capture model", .enabled(if: QuickLidarFixtures.hasMetal))
struct QuickLidarModelTests {
    @Test func theFirstFrameMakesItReadyWithoutABundle() async throws {
        let harness = QuickLidarHarness()
        defer { harness.cleanUp() }
        let model = harness.makeModel()
        #expect(model.step == .starting)
        model.start()
        #expect(harness.session.calls == ["start"])
        try await harness.send(model, [QuickLidarFixtures.frame(0)])
        #expect(await eventually { model.step == .ready })
        let distance = try #require(model.stats.distance)
        // The camera is 0.7 m out and 0.35 m up, looking at the box's centre.
        #expect(distance > 0.4 && distance < 0.8)
        #expect(model.distanceHint.isGood)
        #expect(model.bundle == nil)
        #expect(!FileManager.default.fileExists(atPath: harness.root.path))
    }

    @Test func recordingFusesAndStopWritesAReadyScan() async throws {
        let harness = QuickLidarHarness()
        defer { harness.cleanUp() }
        let model = try await harness.recording(frames: 40)
        let bundle = try #require(model.bundle)
        let started = try harness.manifest(model)
        #expect(started.status == .capturing)
        #expect(started.mode == .quickLidar)
        #expect(model.stats.recordedFrames > 10)
        #expect(model.stats.keyframes > 3)
        #expect(model.stats.blocks > 100)
        let extent = try #require(model.stats.extent)
        #expect(extent.x > 0.3 && extent.y > 0.3)
        harness.clock.now += .seconds(32)
        #expect(await eventually { model.elapsedSeconds == 32 })

        // ARKit's classified mesh (internal switch, spike S-AI-3) goes into the raw data at «Стоп».
        let sceneMesh = ClassifiedSceneMesh(anchors: [.init(
            identifier: "A", transform: RigidTransform(columns: (SIMD3(1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, 0, 1)), translation: SIMD3(0, 0.85, 0)),
            vertices: [SIMD3(-1, 0, -1), SIMD3(1, 0, -1), SIMD3(0, 0, 1)], faces: [0, 2, 1], classes: [SurfaceClass.floor.rawValue])],
            time: 8)
        harness.session.sceneMesh = sceneMesh
        model.stop()
        #expect(model.step == .finalizing)
        #expect(harness.session.calls.contains("pause"))
        #expect(harness.session.calls.contains("sceneMesh"))
        #expect(await eventually(timeout: .seconds(90)) { !harness.recorder.closed.isEmpty })

        #expect(harness.recorder.closed == [started.id])
        let manifest = try bundle.readManifest()
        #expect(manifest.status == .ready)
        #expect(manifest.failure == nil)
        let entry = try #require(manifest.models.first)
        #expect(entry.path == "models/on-device.usdz")
        #expect(entry.quality == .onDevice)
        #expect(entry.pipelineVersion == QuickLidarPolicy.pipelineVersion)
        #expect((entry.triangles ?? 0) > 1_000)
        #expect(entry.textureSize == QuickLidarPolicy.atlasSize(.normal))
        #expect(entry.dimensionsMillimetres != nil)
        #expect(manifest.capture?.durationSeconds == 32)
        #expect(FileManager.default.fileExists(atPath: bundle.url(of: entry).path))
        // The fake camera is held level: the thumbnail keeps the sensor's landscape.
        let colour = QuickLidarFixtures.colour
        #expect(CaptureFixtures.pixelSize(of: bundle.thumbnailURL) == CGSize(width: colour.width, height: colour.height))
        // The raw data stays for the reprocess and the export.
        let reader = try LidarCaptureReader(captureDirectory: bundle.captureURL)
        #expect(reader.records.count == model.stats.recordedFrames)
        #expect(reader.keyframeRecords.count == manifest.capture?.frames)
        // Aimed from under a metre away: 1 cm voxels.
        #expect(reader.info.voxelSize == 0.01)
        #expect(reader.info.detail == .normal)
        #expect(QuickLidarModel.lastFinalize != nil)
        #expect(harness.session.calls.last == "stop")
        #expect(try SceneMeshFormat.read(captureDirectory: bundle.captureURL) == sceneMesh)
    }

    @Test func closingBeforeRecordingLeavesNothing() async throws {
        let harness = QuickLidarHarness()
        defer { harness.cleanUp() }
        let model = try await harness.ready()
        #expect(!model.needsCancelConfirmation)
        model.discard()
        #expect(harness.recorder.closed == [nil])
        #expect(model.step == .closed)
        #expect(harness.session.calls.last == "stop")
        #expect(CaptureLeftovers.emptyCaptures(in: harness.root).isEmpty)
    }

    @Test func cancellingARecordingDeletesTheScan() async throws {
        let harness = QuickLidarHarness()
        defer { harness.cleanUp() }
        let model = try await harness.recording(frames: 5)
        let bundle = try #require(model.bundle)
        #expect(model.needsCancelConfirmation)
        model.discard()
        #expect(harness.recorder.closed == [nil])
        #expect(!FileManager.default.fileExists(atPath: bundle.root.path))
    }

    @Test func theSwitcherHandsOffToObjectCapture() async throws {
        let harness = QuickLidarHarness()
        defer { harness.cleanUp() }
        let model = try await harness.ready()
        model.selectMode(.quickLidar)
        model.selectMode(.room)
        #expect(harness.recorder.handOffs.isEmpty)
        model.selectMode(.area)
        #expect(harness.recorder.handOffs == [.area])
        #expect(harness.recorder.closed.isEmpty)
        #expect(model.step == .closed)
        #expect(harness.session.calls.last == "stop")
    }

    @Test func theDetailIsChosenBeforeRecording() async throws {
        let harness = QuickLidarHarness()
        defer { harness.cleanUp() }
        let model = try await harness.ready()
        model.setDetail(.high)
        #expect(model.detail == .high)
        model.record()
        #expect(!model.canChangeDetail)
        model.setDetail(.normal)
        #expect(model.detail == .high)
        try await harness.send(model, [QuickLidarFixtures.frame(1), QuickLidarFixtures.frame(2)])
        model.discard()
    }

    @Test func theLimitNeedsASurfaceAndToggles() async throws {
        let harness = QuickLidarHarness()
        defer { harness.cleanUp() }
        let model = try await harness.ready()
        try await harness.send(model, [QuickLidarFixtures.skyFrame(time: 0.4)])
        #expect(await eventually { model.stats.focus == nil })
        model.toggleLimit()
        #expect(model.limit == nil)
        #expect(model.issue == .aimAtSurface)
        harness.clock.now += .seconds(4)
        // Back on the box: the jump from the sky reads as fast motion until the average settles.
        var index = 3
        repeat {
            try await harness.send(model, [QuickLidarFixtures.frame(index)])
            index += 1
        } while model.issue != nil && index < 60
        #expect(model.stats.focus != nil)
        #expect(model.issue == nil)
        model.toggleLimit()
        let limit = try #require(model.limit)
        #expect(abs((limit.max.x - limit.min.x) - QuickLidarPolicy.limitBoxSize) < 1e-4)
        model.toggleLimit()
        #expect(model.limit == nil)
    }

    @Test func heatSlowsDownThenPauses() async throws {
        let harness = QuickLidarHarness()
        defer { harness.cleanUp() }
        let model = try await harness.recording(frames: 3)
        model.thermalStateChanged(.serious)
        #expect(model.showsThermalBanner)
        #expect(model.pauseScreen == nil)
        model.thermalStateChanged(.critical)
        #expect(model.pauseScreen == .overheated)
        #expect(harness.session.calls.last == "pause")
        model.thermalStateChanged(.fair)
        #expect(model.pauseScreen == nil)
        #expect(harness.session.calls.last == "resume")
        model.discard()
    }

    @Test func aCallPausesUntilContinued() async throws {
        let harness = QuickLidarHarness()
        defer { harness.cleanUp() }
        let model = try await harness.recording(frames: 3)
        model.scenePhaseChanged(.inactive)
        model.callChanged(isActive: true)
        model.scenePhaseChanged(.background)
        model.scenePhaseChanged(.active)
        #expect(model.pauseScreen == .call)
        model.continueRecording()
        #expect(model.pauseScreen == nil)
        #expect(harness.session.calls.last == "resume")
        model.discard()
    }

    @Test func noRoomRefusesToRecord() async throws {
        let harness = QuickLidarHarness()
        defer { harness.cleanUp() }
        let model = try await harness.ready()
        harness.world.freeBytes = 100_000_000
        model.record()
        #expect(model.step == .failed(.noRoom(freeBytes: 100_000_000)))
        #expect(model.bundle == nil)
        model.discard()
        #expect(harness.recorder.closed == [nil])
    }

    @Test func nothingFusedDeletesTheScan() async throws {
        let harness = QuickLidarHarness()
        defer { harness.cleanUp() }
        let model = try await harness.ready()
        model.record()
        let bundle = try #require(model.bundle)
        try await harness.send(model, (1...5).map { QuickLidarFixtures.frame($0, tracking: .limited) })
        #expect(model.issue == .trackingLost)
        #expect(model.stats.fusedFrames == 0)
        model.stop()
        #expect(await eventually { if case .failed = model.step { true } else { false } })
        guard case .failed(.camera) = model.step else {
            Issue.record("expected the camera failure, got \(model.step)")
            return
        }
        #expect(!FileManager.default.fileExists(atPath: bundle.root.path))
        model.discard()
        #expect(harness.recorder.closed == [nil])
    }

    @Test func aCameraFailureWhileRecordingKeepsWhatWasCaptured() async throws {
        let harness = QuickLidarHarness()
        defer { harness.cleanUp() }
        let model = try await harness.recording(frames: 20)
        let id = try harness.manifest(model).id
        harness.session.send(.failed("sensor"))
        #expect(model.step == .finalizing)
        #expect(await eventually(timeout: .seconds(90)) { !harness.recorder.closed.isEmpty })
        #expect(harness.recorder.closed == [id])
        // Without the internal switch nothing more is recorded.
        #expect(!SceneMeshFormat.exists(captureDirectory: try #require(model.bundle).captureURL))
    }
}
