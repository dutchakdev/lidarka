import Foundation
import Testing
@testable import ScanCore

@Suite("Model versions: the current one, back to the original, deleting a version")
struct ModelVersionsTests {
    static let original = ModelEntry(path: "models/on-device.usdz", quality: .onDevice, pipelineVersion: "quick-lidar-3", createdAt: LibraryFixture.now)

    static func entry(_ path: String, _ pipeline: String, quality: ModelQuality = .onDevice) -> ModelEntry {
        ModelEntry(path: path, quality: quality, pipelineVersion: pipeline, createdAt: LibraryFixture.now)
    }

    /// A scan with its original, and the versions given saved through `addModel` (each 100 bytes).
    static func scan(_ fixture: LibraryFixture, adding pipelines: [String]) throws -> UUID {
        let bundle = try fixture.scan("Chair", mode: .quickLidar, frames: 2, model: .onDevice)
        let id = try bundle.readManifest().id
        for pipeline in pipelines {
            let file = try ScanLibraryAddTests.temporaryFile("v.usdz", bytes: 100)
            try fixture.library.addModel(to: id, moving: file, entry: entry("", pipeline))
        }
        return id
    }

    // MARK: Kinds

    @Test func eachVersionSaysWhatMadeIt() {
        #expect(ModelVersion(entry: Self.original, isCurrent: true).kind == .original)
        #expect(ModelVersion(entry: Self.entry("a", "quick-lidar-3+edit"), isCurrent: false).kind == .edited)
        let object = ModelVersion(entry: Self.entry("b", "quick-lidar-3+ai-object"), isCurrent: false)
        #expect(object.kind == .aiObject && !object.isEdited)
        let space = ModelVersion(entry: Self.entry("c", "quick-lidar-3+ai-space"), isCurrent: false)
        #expect(space.kind == .aiSpace)
        let editedCutOut = ModelVersion(entry: Self.entry("d", "quick-lidar-3+ai-object+edit"), isCurrent: false)
        #expect(editedCutOut.kind == .aiObject && editedCutOut.isEdited)
        // A step a newer build adds reads as a change, never as the original.
        #expect(ModelVersion(entry: Self.entry("e", "quick-lidar-3+future"), isCurrent: false).kind == .edited)
        #expect(!ModelVersion(entry: Self.original, isCurrent: true).canDelete)
        #expect(object.canDelete)
    }

    @Test func stepsAppendToThePipeline() {
        #expect(Self.original.pipelineVersion(after: .aiObject) == "quick-lidar-3+ai-object")
        #expect(Self.original.pipelineVersion(after: .aiSpace) == "quick-lidar-3+ai-space")
        #expect(Self.entry("a", "q+ai-object").pipelineVersion(after: .edit) == "q+ai-object+edit")
        // The editor saves a chain of edits as one.
        #expect(Self.entry("a", "q+edit").pipelineVersion(after: .edit) == "q+edit")
        #expect(Self.original.isOriginal && !Self.entry("a", "q+edit").isOriginal)
    }

    // MARK: The current model

    @Test func aChosenModelIsCurrentWhileItsFileIsThere() {
        let edit = Self.entry("models/on-device-2.usdz", "q+edit")
        let max = Self.entry("models/max.usdz", "2", quality: .max)
        var manifest = ScanManifestTests.sample(models: [Self.original, edit, max])
        let all: (ModelEntry) -> Bool = { _ in true }
        // Nothing chosen: the newest of the best quality.
        #expect(manifest.currentModel(exists: all) == max)
        manifest.currentModelPath = Self.original.path
        #expect(manifest.currentModel(exists: all) == Self.original)
        // Its file is gone: back to the rule.
        #expect(manifest.currentModel { $0.path != Self.original.path } == max)
        // A path in no entry changes nothing.
        manifest.currentModelPath = "models/gone.usdz"
        #expect(manifest.currentModel(exists: all) == max)
    }

    @Test func theOriginalIsTheNewestOriginalOnDisk() {
        let reprocessed = Self.entry("models/on-device-3.usdz", "quick-lidar-4")
        let manifest = ScanManifestTests.sample(models: [Self.original, Self.entry("models/on-device-2.usdz", "q+ai-object"), reprocessed])
        #expect(manifest.originalModel { _ in true } == reprocessed)
        #expect(manifest.originalModel { $0 != reprocessed } == Self.original)
        #expect(manifest.originalModel { _ in false } == nil)
    }

    @Test func theChoiceRoundTripsAndOlderManifestsReadWithoutIt() throws {
        var manifest = ScanManifestTests.sample(models: [Self.original])
        #expect(!String(decoding: try manifest.encoded(), as: UTF8.self).contains("currentModel"))
        manifest.currentModelPath = Self.original.path
        let json = String(decoding: try manifest.encoded(), as: UTF8.self)
        #expect(json.contains(#""currentModel" : "models/on-device.usdz""#))
        #expect(try ScanManifest.decode(from: manifest.encoded()) == manifest)
        manifest.currentModelPath = "../escape.usdz"
        #expect(throws: ScanManifestError.invalidModelPath("../escape.usdz")) { try manifest.encoded() }
    }

    // MARK: The library

    @Test func aNewVersionBecomesCurrentAndTheOriginalStays() throws {
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        let id = try Self.scan(fixture, adding: ["1.0.0+ai-object"])
        let item = try fixture.library.item(id)
        #expect(item.availableModel?.pipelineVersion == "1.0.0+ai-object")
        #expect(item.versions.map(\.kind) == [.original, .aiObject])
        #expect(item.versions.map(\.isCurrent) == [false, true])
        #expect(fixture.exists(item.bundle.root.appendingPathComponent("models/on-device.usdz")))
    }

    @Test func restoringTheOriginalKeepsEveryVersion() throws {
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        let id = try Self.scan(fixture, adding: ["1.0.0+ai-space", "1.0.0+ai-space+edit"])
        let original = try fixture.library.restoreOriginal(id)
        #expect(original.path == "models/on-device.usdz")
        let item = try fixture.library.item(id)
        #expect(item.availableModel == original)
        #expect(item.versions.count == 3)
        #expect(item.versions.first?.isCurrent == true)
        // And any version can be chosen again.
        try fixture.library.setCurrentModel(id, path: "models/on-device-2.usdz")
        #expect(try fixture.library.item(id).availableModel?.pipelineVersion == "1.0.0+ai-space")
        #expect(throws: ModelVersionError.notFound("models/nope.usdz")) {
            try fixture.library.setCurrentModel(id, path: "models/nope.usdz")
        }
    }

    @Test func deletingAVersionFreesItsFileAndNeverTheOriginal() throws {
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        let id = try Self.scan(fixture, adding: ["1.0.0+edit", "1.0.0+ai-object"])
        let bundle = fixture.library.bundle(for: id)

        // Not the current one: the choice stays.
        try fixture.library.setCurrentModel(id, path: "models/on-device-3.usdz")
        #expect(try fixture.library.deleteModel(id, path: "models/on-device-2.usdz") == 100)
        #expect(!fixture.exists(bundle.root.appendingPathComponent("models/on-device-2.usdz")))
        var item = try fixture.library.item(id)
        #expect(item.versions.map(\.entry.path) == ["models/on-device.usdz", "models/on-device-3.usdz"])
        #expect(item.availableModel?.path == "models/on-device-3.usdz")

        // The current one: the newest of the best quality is current again.
        try fixture.library.deleteModel(id, path: "models/on-device-3.usdz")
        item = try fixture.library.item(id)
        #expect(item.manifest.currentModelPath == nil)
        #expect(item.availableModel?.path == "models/on-device.usdz")
        #expect(item.versions.count == 1)

        #expect(throws: ModelVersionError.original) { try fixture.library.deleteModel(id, path: "models/on-device.usdz") }
        #expect(throws: ModelVersionError.notFound("models/x.usdz")) { try fixture.library.deleteModel(id, path: "models/x.usdz") }
        #expect(fixture.exists(bundle.root.appendingPathComponent("models/on-device.usdz")))
    }

    @Test func versionsDontChangeWhileTheScanIsBusy() throws {
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        let id = try Self.scan(fixture, adding: ["1.0.0+edit"])
        var manifest = try fixture.manifest(id)
        manifest.status = .processing
        try fixture.library.bundle(for: id).write(manifest)
        #expect(throws: ScanLibraryError.busy(.processing)) { try fixture.library.deleteModel(id, path: "models/on-device-2.usdz") }
        #expect(throws: ScanLibraryError.busy(.processing)) { try fixture.library.restoreOriginal(id) }
    }

    /// A reprocess shows its new model, whatever was chosen before.
    @Test func aNewReconstructionClearsTheChoice() throws {
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        let id = try Self.scan(fixture, adding: ["1.0.0+ai-object"])
        try fixture.library.restoreOriginal(id)
        try fixture.library.markForReprocessing(id)
        let job = try fixture.library.prepareProcessing(id)
        try Data(count: 50).write(to: job.outputURL)
        try fixture.library.completeProcessing(
            id, modelPath: job.outputPath, metrics: ProcessedModelMetrics(), systemMajorVersion: 26)
        let item = try fixture.library.item(id)
        #expect(item.manifest.currentModelPath == nil)
        #expect(item.availableModel?.path == job.outputPath)
        // The reprocess is the newest original now.
        #expect(item.manifest.originalModel { _ in true }?.path == job.outputPath)
    }
}

@Suite("AI cleanup: when the viewer offers it")
struct AICleanupAvailabilityTests {
    static let quickLidar = AICleanupAvailability.Scan(mode: .quickLidar, isImported: false, hasLidarCapture: true, isBusy: false, hasOriginal: true)

    @Test func aSupporterWithAQuickLidarScanCanRunIt() {
        #expect(AICleanupAvailability(scope: .everything, isSupporter: true, isOn: true, scan: Self.quickLidar) == .ready)
    }

    /// The release switch hides it from everyone; the supporter's own switch hides it from them.
    @Test func switchedOffNothingShows() {
        let off = ReleaseScope(roomMode: false, macApp: false, aiProcessing: false)
        for supporter in [false, true] {
            for on in [false, true] {
                let availability = AICleanupAvailability(scope: off, isSupporter: supporter, isOn: on, scan: Self.quickLidar)
                #expect(availability == .hidden)
                #expect(!availability.showsAction)
            }
        }
        #expect(AICleanupAvailability(scope: .everything, isSupporter: true, isOn: false, scan: Self.quickLidar) == .hidden)
    }

    /// Everyone else sees what it is and where support is, whatever the scan.
    @Test func othersSeeEarlyAccess() {
        let demo = AICleanupAvailability.Scan(mode: .object, isImported: true, hasLidarCapture: false, isBusy: false, hasOriginal: true)
        for scan in [Self.quickLidar, demo] {
            #expect(AICleanupAvailability(scope: .everything, isSupporter: false, isOn: true, scan: scan) == .earlyAccess)
            #expect(AICleanupAvailability(scope: .everything, isSupporter: false, isOn: false, scan: scan).showsAction)
        }
    }

    @Test func aScanItCantRunOnSaysWhy() {
        func reason(_ change: (inout AICleanupAvailability.Scan) -> Void) -> AICleanupAvailability {
            var scan = Self.quickLidar
            change(&scan)
            return AICleanupAvailability(scope: .everything, isSupporter: true, isOn: true, scan: scan)
        }
        #expect(reason { $0.mode = .object } == .unavailable(.notQuickLidar))
        #expect(reason { $0.isImported = true } == .unavailable(.notQuickLidar))
        #expect(reason { $0.hasLidarCapture = false } == .unavailable(.noRawData))
        #expect(reason { $0.isBusy = true } == .unavailable(.busy))
        #expect(reason { $0.hasOriginal = false } == .unavailable(.noOriginal))
    }

    @Test func readsALibraryScan() throws {
        let fixture = try LibraryFixture()
        defer { fixture.cleanUp() }
        let bundle = try fixture.scan("Room", mode: .quickLidar, frames: 2, model: .onDevice)
        let item = try fixture.library.item(try bundle.readManifest().id)
        let scan = AICleanupAvailability.Scan(item, hasLidarCapture: true)
        #expect(scan == Self.quickLidar)
        // Without raw data the capture's folder can't be there.
        #expect(!AICleanupAvailability.Scan(item, hasLidarCapture: false).hasLidarCapture)
    }

    /// On for a supporter until they turn it off.
    @Test func theSupportersSwitchStartsOn() {
        #expect(PremiumFeature.aiRefinement.isOnByDefault)
        #expect(PremiumFeature.aiRefinement.isOn(stored: nil))
        #expect(!PremiumFeature.aiRefinement.isOn(stored: false))
        #expect(PremiumFeature.aiRefinement.settingKey == "experimental.aiRefinement")
    }
}
