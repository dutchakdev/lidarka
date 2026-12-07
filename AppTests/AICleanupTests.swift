import Foundation
import FusionCore
import MeshCore
import ScanCore
import Synchronization
import Testing
@testable import Lidarka

/// «AI-обробка» in the app (docs/dev/ai-cleanup.md): the run's model with a scripted engine, the
/// version it saves, the action's gate, what the sheet says. The cleanup itself is FusionCore's
/// (Linux) and LidarkaAI's (Vision, on the Mac).
@MainActor
@Suite("AI cleanup: the run", .timeLimit(.minutes(1)))
struct AICleanupModelTests {
    /// A scripted engine: the stages it reports, then its result or error; or it waits for a cancel.
    struct ScriptedEngine: AICleanupEngine {
        enum Ending: Sendable {
            case result(AICleanupResult)
            case failure(AICleanupFailure)
            case otherError
            case waitForCancel
        }

        var stages: [AICleanupStage] = [.preparing, .looking(done: 0, total: 4), .looking(done: 4, total: 4), .cleaning(.object)]
        var ending: Ending
        let started = Flag()

        func run(_ item: LibraryScan, progress: @escaping @Sendable (AICleanupStage) -> Void) async throws -> AICleanupResult {
            started.set()
            for stage in stages { progress(stage) }
            switch ending {
            case .result(let result):
                return result
            case .failure(let failure):
                throw failure
            case .otherError:
                throw CocoaError(.fileReadCorruptFile)
            case .waitForCancel:
                while true {
                    try Task.checkCancellation()
                    try await Task.sleep(for: .milliseconds(10))
                }
            }
        }
    }

    final class Flag: Sendable {
        private let state = Mutex(false)

        func set() { state.withLock { $0 = true } }
        var isSet: Bool { state.withLock { $0 } }
    }

    static func item() throws -> LibraryScan {
        let root = try SampleLibrary.make(samples: [
            SampleLibrary.Sample(name: "Чашка", mode: .quickLidar, status: .ready, daysAgo: 1, frames: 0, model: .onDevice),
        ])
        return try #require(try ScanLibrary(root: root).load().items.first)
    }

    static let cutOut: AICleanupResult = {
        var summary = AICleanupSummary(route: .object, outcome: .cutOut)
        summary.removedShare = 0.7
        let entry = ModelEntry(path: "models/on-device-2.usdz", quality: .onDevice, pipelineVersion: "1.2.0+ai-object", createdAt: Date())
        return AICleanupResult(summary: summary, saved: entry)
    }()

    @Test func aRunKeepsTheScreenOnAndEndsWithWhatItDid() async throws {
        let log = ScreenLog()
        let screen = IdleTimerGuard { log.applied.append($0) }
        let model = AICleanupModel(engine: ScriptedEngine(ending: .result(Self.cutOut)), idleTimer: screen)
        #expect(model.phase == .idle)

        let saved = await model.start(try Self.item())
        #expect(saved)
        #expect(model.phase == .finished(Self.cutOut))
        #expect(!model.isRunning)
        // Held for the run, let go at its end.
        #expect(log.applied == [true, false])
        #expect(!screen.holds(.aiCleanup))
    }

    @Test func aRunThatSavesNothingSaysSo() async throws {
        let nothing = AICleanupResult(summary: AICleanupSummary(route: .space, outcome: .nothingFound), saved: nil)
        let model = AICleanupModel(engine: ScriptedEngine(ending: .result(nothing)), idleTimer: IdleTimerGuard { _ in })
        #expect(await model.start(try Self.item()) == false)
        #expect(model.phase == .finished(nothing))
    }

    @Test func cancelStopsTheRunAndLetsTheScreenDim() async throws {
        let log = ScreenLog()
        let screen = IdleTimerGuard { log.applied.append($0) }
        let engine = ScriptedEngine(ending: .waitForCancel)
        let model = AICleanupModel(engine: engine, idleTimer: screen)
        let item = try Self.item()
        let run = Task { await model.start(item) }
        while !engine.started.isSet { try await Task.sleep(for: .milliseconds(5)) }
        #expect(model.isRunning)
        #expect(screen.holds(.aiCleanup))
        // A second start while one runs does nothing.
        #expect(await model.start(item) == false)

        model.cancel()
        #expect(model.phase == .cancelling)
        #expect(await run.value == false)
        #expect(model.phase == .cancelled)
        #expect(!screen.holds(.aiCleanup))
        #expect(log.applied == [true, false])
        model.reset()
        #expect(model.phase == .idle)
    }

    @Test(arguments: [
        (ScriptedEngine.Ending.failure(.saveFailed), AICleanupFailure.saveFailed),
        (.failure(.unavailable(.noRawData)), .unavailable(.noRawData)),
        (.otherError, .failed),
    ])
    func failuresAreWordedNotThrown(_ ending: ScriptedEngine.Ending, _ expected: AICleanupFailure) async throws {
        let model = AICleanupModel(engine: ScriptedEngine(ending: ending), idleTimer: IdleTimerGuard { _ in })
        #expect(await model.start(try Self.item()) == false)
        #expect(model.phase == .failed(expected))
    }

    @Test func theProgressBarFollowsVision() {
        #expect(AICleanupStage.preparing.fraction == 0)
        #expect(abs((AICleanupStage.looking(done: 24, total: 48).fraction ?? 0) - 0.425) < 1e-9)
        #expect(AICleanupStage.cleaning(.space).fraction == nil)
        #expect(AICleanupStage.looking(done: 0, total: 0).fraction == 0)
    }
}

/// The version AI cleanup saves, and what «Версії моделі» does with it, on a real library on disk.
@MainActor
@Suite("AI cleanup: the new version", .timeLimit(.minutes(1)))
struct AICleanupVersionTests {
    static func library() async throws -> (LibraryModel, LibraryScan) {
        let root = try SampleLibrary.make(samples: [
            SampleLibrary.Sample(name: "Чашка", mode: .quickLidar, status: .ready, daysAgo: 1, frames: 0, model: .onDevice),
        ])
        let model = LibraryModel(root: root, readDeviceStorage: { nil })
        await model.refresh()
        return (model, try #require(model.items.first))
    }

    static func mesh() throws -> TriangleMesh {
        try TriangleMesh(positions: [SIMD3(0, 0, 0), SIMD3(0.1, 0, 0), SIMD3(0, 0.1, 0)], indices: [0, 1, 2])
    }

    @Test func itIsANewCurrentVersionAndTheOriginalStays() async throws {
        let (library, item) = try await Self.library()
        let original = try #require(item.availableModel)
        let saved = try DeviceAICleanupEngine.save(
            try Self.mesh(), of: item, source: original, step: .aiObject, textureSize: nil, library: library.library)
        #expect(saved.pipelineVersion == "1.2.0+ai-object")
        #expect(saved.triangles == 1)
        await library.refresh()
        let after = try #require(library.item(item.id))
        #expect(after.availableModel?.path == saved.path)
        #expect(after.versions.map(\.kind) == [.original, .aiObject])
        #expect(after.versions.map(\.isCurrent) == [false, true])
        #expect(FileManager.default.fileExists(atPath: after.bundle.url(of: original).path))

        // «Повернути оригінал», then «Зробити поточною» on the AI version again.
        try await library.restoreOriginal(of: item.id)
        #expect(library.item(item.id)?.availableModel?.path == original.path)
        try await library.setCurrentModel(of: item.id, path: saved.path)
        #expect(library.item(item.id)?.availableModel?.path == saved.path)

        // «Видалити версію»: the AI one goes and the original is current again; the original can't go.
        let freed = try await library.deleteModel(of: item.id, path: saved.path)
        #expect(freed > 0)
        let left = try #require(library.item(item.id))
        #expect(left.versions.map(\.kind) == [.original])
        #expect(left.availableModel?.path == original.path)
        await #expect(throws: ModelVersionError.original) {
            try await library.deleteModel(of: item.id, path: original.path)
        }
    }

    @Test func versionsAreNamedForPeople() throws {
        let ai = try #require(AIText(scope: .everything))
        func version(_ pipeline: String) -> ModelVersion {
            ModelVersion(entry: ModelEntry(path: "m.usdz", quality: .onDevice, pipelineVersion: pipeline, createdAt: Date()), isCurrent: false)
        }
        #expect(VersionsL10n.name(of: version("1.2.0"), ai: ai) == String(localized: VersionsL10n.original))
        #expect(VersionsL10n.name(of: version("1.2.0+edit"), ai: ai) == String(localized: VersionsL10n.edited))
        #expect(VersionsL10n.name(of: version("1.2.0+ai-object"), ai: ai) == String(localized: ai.versionObject))
        #expect(VersionsL10n.name(of: version("1.2.0+ai-space+edit"), ai: ai)
            == String(localized: VersionsL10n.editedAfter(String(localized: ai.versionSpace))))
        // A release without AI cleanup names no AI version: it reads as edited.
        #expect(VersionsL10n.name(of: version("1.2.0+ai-object"), ai: nil) == String(localized: VersionsL10n.edited))
    }
}

/// Who sees the action and what the sheet says.
@MainActor
@Suite("AI cleanup: the action and its words")
struct AICleanupActionTests {
    @Test func theActionFollowsTheScanAndThePerson() throws {
        let root = try SampleLibrary.make(samples: [
            SampleLibrary.Sample(name: "Чашка", mode: .quickLidar, status: .ready, daysAgo: 1, frames: 0, model: .onDevice),
            SampleLibrary.Sample(name: "Ваза", mode: .object, status: .ready, daysAgo: 2, frames: 12, model: .onDevice),
        ])
        let items = try ScanLibrary(root: root).load().items
        let cup = try #require(items.first { $0.manifest.name == "Чашка" })
        let vase = try #require(items.first { $0.manifest.name == "Ваза" })
        let on = ReleaseScope.everything
        // Someone who hasn't supported: early access, on any scan.
        #expect(AICleanupAvailability(cup, isSupporter: false, isOn: true, scope: on) == .earlyAccess)
        #expect(AICleanupAvailability(vase, isSupporter: false, isOn: true, scope: on) == .earlyAccess)
        // A supporter: the honest reason (no LiDAR raw data here; Object Capture has none).
        #expect(AICleanupAvailability(cup, isSupporter: true, isOn: true, scope: on) == .unavailable(.noRawData))
        #expect(AICleanupAvailability(vase, isSupporter: true, isOn: true, scope: on) == .unavailable(.notQuickLidar))
        // The supporter's switch off: gone.
        #expect(AICleanupAvailability(cup, isSupporter: true, isOn: false, scope: on) == .hidden)
        #expect(!DeviceAICleanupEngine.hasLidarCapture(cup))

        // With Quick LiDAR's session file the scan can run.
        let lidar = cup.bundle.captureURL.appending(path: LidarCaptureFormat.folder, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: lidar, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: lidar.appending(path: LidarCaptureFormat.sessionFile))
        let withCapture = try #require(try ScanLibrary(root: root).load().items.first { $0.manifest.name == "Чашка" })
        #expect(DeviceAICleanupEngine.hasLidarCapture(withCapture))
        #expect(AICleanupAvailability(withCapture, isSupporter: true, isOn: true, scope: on) == .ready)
    }

    @Test func aCleanedSpaceListsOnlyWhatChanged() throws {
        let text = try #require(AIText(scope: .everything))
        var summary = AICleanupSummary(route: .space, outcome: .cleaned)
        summary.peopleRemoved = true
        summary.holesFilled = 2
        #expect(AICleanupSheet.changes(summary, text: text).map(\.key) == [text.peopleRemoved.key, text.holesFilled(2).key])
        #expect(AICleanupSheet.title(of: AICleanupResult(summary: summary, saved: nil), text: text).key == text.cleanedTitle.key)
    }

    @Test func theViewerSubtitleNamesAnAIVersion() throws {
        let ai = try #require(AIText(scope: .everything))
        let root = try SampleLibrary.make(samples: [
            SampleLibrary.Sample(name: "Чашка", mode: .quickLidar, status: .ready, daysAgo: 1, frames: 0, model: .onDevice),
        ])
        var item = try #require(try ScanLibrary(root: root).load().items.first)
        let original = try #require(item.availableModel)
        item.availableModel?.pipelineVersion = original.pipelineVersion + ModelStep.aiObject.rawValue
        let subtitle = try #require(ViewerL10n.subtitle(for: item, ai: ai))
        #expect(subtitle.hasSuffix(String(localized: ai.subtitleObject)))
        // Without AI cleanup in the release it reads as a changed model.
        #expect(ViewerL10n.subtitle(for: item, ai: nil)?.hasSuffix(String(localized: ViewerL10n.edited)) == true)
    }
}

/// The AI cleanup catalog (`App/AI/AI.xcstrings`, table `AI`) and the versions catalog
/// (`App/Details/Versions.xcstrings`, table `Versions`): en source, every key translated, the code's
/// keys and the catalog's the same.
@Suite("AI cleanup and versions strings: en source, uk translation")
struct AICleanupStringsTests {
    typealias Catalog = CaptureStringsTests.Catalog

    struct Table: Sendable, CustomStringConvertible {
        let catalog: String
        let source: String
        let name: String
        let resources: @Sendable () -> [LocalizedStringResource]

        var description: String { name }
    }

    static let tables = [
        Table(catalog: "App/AI/AI.xcstrings", source: "App/AI/AIText.swift", name: AIText.table) {
            AIText(scope: .everything)?.all ?? []
        },
        Table(catalog: "App/Details/Versions.xcstrings", source: "App/Details/VersionsL10n.swift", name: VersionsL10n.table) {
            VersionsL10n.all
        },
    ]

    static func catalog(_ table: Table) throws -> Catalog {
        try JSONDecoder().decode(
            Catalog.self, from: Data(contentsOf: CaptureStringsTests.Sources.repository.appending(path: table.catalog)))
    }

    static func resolve(_ resource: LocalizedStringResource, _ language: String) -> String {
        var resource = resource
        resource.locale = Locale(identifier: language)
        return String(localized: resource)
    }

    @Test(arguments: tables)
    func everyKeyIsTranslated(_ table: Table) throws {
        let catalog = try Self.catalog(table)
        #expect(catalog.sourceLanguage == "en")
        #expect(catalog.strings.count == table.resources().count)
        for key in catalog.strings.keys.sorted() {
            let unit = try #require(catalog.localization(key, "uk")?.stringUnit, "\(key): no uk string")
            #expect(unit.state == "translated", "\(key)")
            #expect(!unit.value.isEmpty, "\(key)")
            #expect(CaptureStringsTests.placeholders(in: unit.value) == CaptureStringsTests.placeholders(in: key), "\(key)")
        }
    }

    @Test(arguments: tables)
    func codeAndCatalogHoldTheSameKeys(_ table: Table) throws {
        let catalogKeys = Set(try Self.catalog(table).strings.keys)
        let resources = table.resources()
        let codeKeys = resources.map(\.key)
        #expect(!codeKeys.isEmpty)
        #expect(Set(codeKeys).count == codeKeys.count, "a string is listed twice in \(table.source)")
        #expect(Set(codeKeys) == catalogKeys)
        #expect(resources.allSatisfy { $0.table == table.name })
        let source = try String(contentsOf: CaptureStringsTests.Sources.repository.appending(path: table.source), encoding: .utf8)
        #expect(source.components(separatedBy: "LocalizedStringResource(").count - 1 == resources.count)
    }

    @Test(arguments: tables)
    func theBundleResolvesUkrainian(_ table: Table) {
        for resource in table.resources() {
            let uk = Self.resolve(resource, "uk")
            #expect(!uk.isEmpty)
            #expect(uk != Self.resolve(resource, "en"), "\(resource.key) resolves to English in uk")
        }
    }

    /// The owner's words for the action (docs/dev/ai-cleanup.md): what it does, and that it stays on
    /// the device.
    @Test func theActionsWords() throws {
        let ai = try #require(AIText(scope: .everything))
        #expect(Self.resolve(ai.title, "en") == "AI cleanup")
        #expect(Self.resolve(ai.title, "uk") == "AI-обробка")
        #expect(Self.resolve(ai.earlyAccess, "uk") == "Ранній доступ для підтримувачів")
        #expect(Self.resolve(ai.cutOutTitle, "uk") == "Предмет вирізано")
        #expect(Self.resolve(ai.cleanedTitle, "uk") == "Простір очищено")
        #expect(Self.resolve(ai.onDevice, "en").contains("Nothing is uploaded"))
        #expect(Self.resolve(ai.onDevice, "uk").contains("Нічого не завантажується"))
        #expect(Self.resolve(VersionsL10n.restoreOriginal, "uk") == "Повернути оригінал")
    }
}
