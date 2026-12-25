import Foundation
import Testing
@testable import ScanCore

@Suite("Processing: manifest transitions")
struct ProcessingTransitionsTests {
    @Test func waitingScansAreTheProcessingOnes() throws {
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        let queued = try fixture.scan("Queued", status: .processing, daysAgo: 2, frames: 3)
        try fixture.scan("Ready", status: .ready, model: .onDevice)
        try fixture.scan("Captured", status: .captured, frames: 3)
        let waiting = ScanLibrary.waitingForProcessing(try fixture.library.load().items)
        #expect(waiting.map(\.id) == [try queued.readManifest().id])
        #expect(waiting.first?.createdAt == LibraryFixture.now.addingTimeInterval(-2 * 86_400))
    }

    @Test func preparingReadsTheScanAndClearsALeftoverModel() throws {
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        let bundle = try fixture.scan("Head", mode: .area, status: .processing, frames: 4, thumbnail: true)
        let id = try bundle.readManifest().id
        let leftover = bundle.modelsURL.appendingPathComponent("on-device.usdz")
        try Data(count: 50).write(to: leftover)

        let spec = try fixture.library.prepareProcessing(id)
        #expect(spec.name == "Head")
        #expect(spec.frames == 4)
        #expect(spec.outputPath == "models/on-device.usdz")
        #expect(spec.outputURL == bundle.root.appendingPathComponent("models/on-device.usdz"))
        #expect(spec.imagesURL == bundle.imagesURL)
        #expect(spec.checkpointURL == bundle.checkpointURL)
        #expect(spec.thumbnailURL == bundle.thumbnailURL)
        #expect(!spec.usesObjectMasking)
        #expect(!fixture.exists(leftover))
    }

    @Test func aReprocessWritesANewModelPath() throws {
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        let bundle = try fixture.scan("Vase", status: .ready, frames: 2, model: .onDevice)
        let id = try bundle.readManifest().id
        try fixture.library.markForReprocessing(id)
        let spec = try fixture.library.prepareProcessing(id)
        #expect(spec.outputPath == "models/on-device-2.usdz")
        #expect(spec.usesObjectMasking && !spec.isolatesObject)
    }

    @Test func onlyQueuedScansArePrepared() throws {
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        let id = try fixture.scan("Done", status: .ready, model: .onDevice).readManifest().id
        #expect(throws: ProcessingError.notQueued(.ready)) { try fixture.library.prepareProcessing(id) }
        #expect(throws: ScanLibraryError.notFound(UUID(uuidString: "00000000-0000-0000-0000-000000000001")!)) {
            try fixture.library.prepareProcessing(UUID(uuidString: "00000000-0000-0000-0000-000000000001")!)
        }
    }

    @Test func successAddsTheModelAndMakesTheScanReady() throws {
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        let bundle = try fixture.scan("Cup", status: .processing, frames: 3)
        let id = try bundle.readManifest().id
        let spec = try fixture.library.prepareProcessing(id)
        try Data(count: 64).write(to: spec.outputURL)
        let metrics = ProcessedModelMetrics(triangles: 48_000, extentsMetres: [0.1443, 0.14, 0.2461], largestTextureSide: 4_096)
        let now = LibraryFixture.now

        let manifest = try fixture.library.completeProcessing(
            id, modelPath: spec.outputPath, metrics: metrics, systemMajorVersion: 27, now: now)
        #expect(manifest.status == .ready)
        #expect(manifest.failure == nil)
        let model = try #require(manifest.models.last)
        #expect(model == ModelEntry(
            path: "models/on-device.usdz", quality: .onDevice, pipelineVersion: "oc-reduced-ios27", createdAt: now,
            triangles: 48_000, dimensionsMillimetres: Dimensions(x: 144.3, y: 140, z: 246.1), textureSize: 4_096))
        #expect(try fixture.manifest(id) == manifest)
        #expect(try fixture.library.item(id).availableModel == model)
    }

    @Test func anotherEngineNamesItsPipeline() throws {
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        let bundle = try fixture.scan("Chair", status: .processing, frames: 3)
        let id = try bundle.readManifest().id
        let spec = try fixture.library.prepareProcessing(id)
        #expect(spec.captureURL == bundle.captureURL)
        try Data(count: 64).write(to: spec.outputURL)
        let manifest = try fixture.library.completeProcessing(
            id, modelPath: spec.outputPath, metrics: ProcessedModelMetrics(accuracyMillimetres: 6.4), systemMajorVersion: 27,
            pipelineVersion: "lidar-tsdf-1", now: LibraryFixture.now)
        #expect(manifest.models.last?.pipelineVersion == "lidar-tsdf-1")
        // Quick LiDAR measures its model against its LiDAR: the entry keeps it.
        #expect(manifest.models.last?.accuracyMillimetres == 6.4)
    }

    @Test func failureKeepsRawDataAndDropsThePartialModel() throws {
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        let bundle = try fixture.scan("Mug", status: .processing, frames: 3)
        let id = try bundle.readManifest().id
        let spec = try fixture.library.prepareProcessing(id)
        try Data(count: 64).write(to: spec.outputURL)

        let manifest = try fixture.library.failProcessing(
            id, code: .notEnoughImages, message: "stitching failed", partialModelPath: spec.outputPath, now: LibraryFixture.now)
        #expect(manifest.status == .failed)
        #expect(manifest.failure == ScanFailure(code: "not-enough-images", message: "stitching failed", at: LibraryFixture.now))
        #expect(!fixture.exists(spec.outputURL))
        #expect(try fixture.library.item(id).frameCount == 3)
        #expect(try fixture.library.item(id).canReprocess)
    }

    @Test func cancellingGoesBackToCapturedOrToTheModelThatWasThere() throws {
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        let fresh = try fixture.scan("Fresh", status: .processing, frames: 3).readManifest().id
        let partial = try fixture.library.prepareProcessing(fresh)
        try Data(count: 64).write(to: partial.outputURL)
        #expect(try fixture.library.cancelProcessing(fresh, partialModelPath: partial.outputPath).status == .captured)
        #expect(!fixture.exists(partial.outputURL))

        let reprocessed = try fixture.scan("Again", status: .ready, frames: 3, model: .onDevice).readManifest().id
        try fixture.library.markForReprocessing(reprocessed)
        #expect(try fixture.library.cancelProcessing(reprocessed).status == .ready)

        let gone = try fixture.scan("Model gone", status: .ready, frames: 3, model: .onDevice, modelFileOnDisk: false)
            .readManifest().id
        try fixture.library.markForReprocessing(gone)
        #expect(try fixture.library.cancelProcessing(gone).status == .captured)

        #expect(throws: ProcessingError.notQueued(.captured)) { try fixture.library.cancelProcessing(fresh) }
    }

    @Test func aReferencedModelIsNeverDeletedAsPartial() throws {
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        let bundle = try fixture.scan("Kept", status: .ready, frames: 1, model: .onDevice)
        let id = try bundle.readManifest().id
        try fixture.library.markForReprocessing(id)
        try fixture.library.failProcessing(id, code: .reconstructionFailed, message: nil, partialModelPath: "models/on-device.usdz")
        #expect(fixture.exists(bundle.modelsURL.appendingPathComponent("on-device.usdz")))
        try fixture.library.markForReprocessing(id)
        try fixture.library.failProcessing(id, code: .reconstructionFailed, message: nil, partialModelPath: "../../escape")
    }

    @Test func dimensionsNeedThreePositiveExtents() {
        #expect(ProcessedModelMetrics(extentsMetres: [0.1, 0.2]).dimensionsMillimetres == nil)
        #expect(ProcessedModelMetrics(extentsMetres: [0.1, 0, 0.2]).dimensionsMillimetres == nil)
        #expect(ProcessedModelMetrics(extentsMetres: [0.1, .infinity, 0.2]).dimensionsMillimetres == nil)
        #expect(ProcessedModelMetrics(extentsMetres: [1, 2, 3]).dimensionsMillimetres == Dimensions(x: 1_000, y: 2_000, z: 3_000))
    }
}
