import Foundation
import ScanCore
import Testing
@testable import Lidarka

/// What 1.0 doesn't have, the app doesn't promise (product plan P7, App Review 2.3.1): with a
/// `ReleaseScope` switch off, no line a person can read names room capture's floor plan, the Mac app
/// or anything «in development». Such lines live only in `App/Shared/ScopedText.swift`, behind their
/// switch; this suite scans every String Catalog and the code that ships for them anywhere else.
///
/// AI cleanup (`ReleaseScope.aiProcessing`) is the same rule for a part that ships: its lines live in
/// `App/AI` (`AIText`, which exists only with the switch on) and its catalog, and nowhere else.
@Suite("Release scope: no promises of what this release doesn't have")
struct ReleaseScopeTextTests {
    typealias Catalog = CaptureStringsTests.Catalog

    static let repository = CaptureStringsTests.Sources.repository
    static let scopedTextFile = "App/Shared/ScopedText.swift"

    /// English and Ukrainian phrasings of the parts `ReleaseScope` switches off.
    static let promisePatterns = [
        #"\bMac apps?\b"#, #"\bfloor plans?\b"#, #"\bin development\b"#, #"\bon (?:your |the )?Mac\b"#, #"\bMac run\b"#,
        #"застосун\w* для Mac"#, #"\bз планом\b"#, #"\bплан\w* (?:поверху|приміщення|кімнати)\b"#, #"\b[ву] розробці\b"#,
        #"\bна (?:твоєму |вашому )?Mac\b"#,
    ]

    static func promises(_ text: String) -> Bool {
        let promise = try! Regex(promisePatterns.joined(separator: "|")).ignoresCase()
        return text.contains(promise)
    }

    /// English and Ukrainian names of AI cleanup and of what it gives supporters.
    static let aiPatterns = [
        #"\bAI cleanup\b"#, #"\bearly access\b"#, #"\bcut(?:s|ting)? (?:the )?object out\b"#, #"\bcut out (?:the )?object\b"#,
        #"\bclean(?:s|ing)? up (?:the |a )?(?:space|room)\b"#, #"AI-обробк"#, #"\bранн\w* доступ"#, #"вирізати предмет"#,
        #"очистити простір"#, #"\bNeural Engine\b"#,
    ]
    static let aiFolder = "App/AI/"
    static let aiCatalog = "App/AI/AI.xcstrings"

    static func namesAICleanup(_ text: String) -> Bool {
        let name = try! Regex(aiPatterns.joined(separator: "|")).ignoresCase()
        return text.contains(name)
    }

    // MARK: The switches

    @Test func thisReleaseShipsNeitherRoomsNorTheMacApp() {
        #expect(!ReleaseScope.current.roomMode)
        #expect(!ReleaseScope.current.macApp)
        #expect(!ReleaseScope.current.listedModes.contains(.room))
    }

    /// 1.0 ships AI cleanup as early access for supporters (go/no-go gate G2, docs/release/1.0-plan.md).
    @Test func thisReleaseShipsAICleanup() {
        #expect(ReleaseScope.current.aiProcessing)
        #expect(AIText() != nil)
    }

    static let withoutAI = ReleaseScope(roomMode: false, macApp: false, aiProcessing: false)

    /// AI cleanup switched off: no line of it can reach a screen, and the lines that read differently
    /// with it read as before.
    @MainActor @Test func switchedOffAICleanupIsNowhere() throws {
        #expect(AIText(scope: Self.withoutAI) == nil)
        #expect(ExperimentalFeature.shipping(in: Self.withoutAI).isEmpty)
        #expect(ScopedText.supportersSee(in: Self.withoutAI).key == SupportL10n.supportersSee.key)
        #expect(ScopedText.onboardingFree(in: Self.withoutAI).key == "Everything works without paying, and Lidarka collects nothing.")
        // The action: hidden for anyone, on any scan.
        for supporter in [false, true] {
            for isOn in [false, true] {
                for mode in CaptureMode.allCases {
                    let scan = AICleanupAvailability.Scan(mode: mode, isImported: false, hasLidarCapture: true, isBusy: false, hasOriginal: true)
                    #expect(AICleanupAvailability(scope: Self.withoutAI, isSupporter: supporter, isOn: isOn, scan: scan) == .hidden)
                }
            }
        }
        // An AI version made with it on reads as edited.
        let version = ModelVersion(
            entry: ModelEntry(path: "m.usdz", quality: .onDevice, pipelineVersion: "1+ai-object", createdAt: Date()), isCurrent: true)
        #expect(!Self.namesAICleanup(VersionsL10n.name(of: version, ai: AIText(scope: Self.withoutAI))))
        // The roadmap says it is being tested, and claims no early access.
        let claim = try Regex("early access|ранн\\w* доступ|in this version|у цій версії").ignoresCase()
        for language in ["en", "uk"] {
            let roadmap = try #require(RoadmapScreen.bundled(language: language, scope: Self.withoutAI))
            for stage in Roadmap.Stage.allCases {
                for item in roadmap.items(stage) {
                    #expect(!item.title.contains(claim), "\(item.title)")
                    #expect(!item.detail.contains(claim), "\(item.detail)")
                }
            }
        }
    }

    /// Switched on, its lines are there and translated, and the roadmap says it is in this version.
    @MainActor @Test func switchedOnAICleanupIsThere() throws {
        let ai = try #require(AIText(scope: .everything))
        let catalog = try Self.catalog(Self.aiCatalog)
        for resource in ai.all {
            #expect(catalog.localization(resource.key, "uk")?.stringUnit?.state == "translated", "\(resource.key)")
        }
        #expect(ScopedText.supportersSee(in: .everything).key == ai.supportersSee.key)
        #expect(ExperimentalFeature.shipping(in: .everything).map(\.feature) == [.aiRefinement])
        let roadmap = try #require(RoadmapScreen.bundled(language: "en", scope: .everything))
        #expect(roadmap.items(.now).contains { $0.title == "AI cleanup, early access" })
    }

    /// Switched off, the scoped lines are absent and their stand-ins promise nothing.
    @Test func switchedOffTheScopedLinesAreGone() {
        #expect(ScopedText.onboardingRooms()?.key == nil)
        #expect(ScopedText.macRow()?.title.key == nil)
        #expect(!Self.promises(String(localized: ScopedText.lidarTierSummary())))
        #expect(!Self.promises(String(localized: ScopedText.accuracyExplanation())))
        // `captureOnly` (its title and explanation) needs the Mac app.
        for capabilities in Self.everyDevice {
            for mode in CaptureMode.allCases {
                #expect(capabilities.availability(of: mode) != .captureOnly, "\(capabilities) \(mode)")
            }
        }
    }

    /// Switched on, every line comes back as it was, translated.
    @Test func switchedOnTheLinesComeBack() throws {
        let catalog = try Self.catalog("App/Localizable.xcstrings")
        let rooms = try #require(ScopedText.onboardingRooms(in: .everything))
        let mac = try #require(ScopedText.macRow(in: .everything))
        let keys = [
            rooms.key, mac.title.key, mac.explanation.key, ScopedText.captureOnlyTitle.key, ScopedText.captureOnlyExplanation.key,
            ScopedText.lidarTierSummary(in: .everything).key, ScopedText.accuracyExplanation(in: .everything).key,
            ScopedText.lidarTierSummary().key, ScopedText.accuracyExplanation().key,
        ]
        for key in keys {
            let unit = catalog.localization(key, "uk")?.stringUnit
            #expect(unit?.state == "translated", "\(key)")
            #expect(unit?.value.isEmpty == false, "\(key)")
        }
        #expect(ReleaseScope.everything.listedModes == CaptureMode.allCases)
    }

    // MARK: The catalogs

    /// A catalog line that names a switched-off part must be one of `ScopedText`'s, and one it
    /// returns only with that part's switch on.
    static let catalogs = [
        "App/Localizable.xcstrings", "App/Capture/Capture.xcstrings", "App/Viewer/Viewer.xcstrings",
        "App/Support/Support.xcstrings", "App/InfoPlist.xcstrings", "App/AI/AI.xcstrings", "App/Details/Versions.xcstrings",
        "Packages/LidarkaUI/Sources/LidarkaUI/Resources/Localizable.xcstrings",
    ]

    /// The texts of a catalog line: its key, its translations and their plural forms.
    static func texts(_ key: String, _ entry: Catalog.Entry) -> [String] {
        var texts = [key]
        for localization in (entry.localizations ?? [:]).values {
            if let unit = localization.stringUnit { texts.append(unit.value) }
            for variant in (localization.variations?.plural ?? [:]).values { texts.append(variant.stringUnit.value) }
        }
        return texts
    }

    /// A catalog line that names AI cleanup is one of `AIText`'s, in its own catalog, which only a
    /// release with it can reach.
    @Test(arguments: catalogs)
    func catalogLinesThatNameAICleanupAreItsOwn(_ path: String) throws {
        let catalog = try Self.catalog(path)
        let own = Set((AIText(scope: .everything)?.all ?? []).map(\.key))
        for (key, entry) in catalog.strings where Self.texts(key, entry).contains(where: Self.namesAICleanup) {
            #expect(path == Self.aiCatalog && own.contains(key), "\(path): «\(key)» names AI cleanup; move it into App/AI/AIText.swift and its catalog")
        }
        if path == Self.aiCatalog {
            #expect(Set(catalog.strings.keys) == own, "every line of AI.xcstrings is AIText's")
        }
    }

    @Test(arguments: catalogs)
    func catalogLinesThatPromiseAreScoped(_ path: String) throws {
        let catalog = try Self.catalog(path)
        let scoped = try Self.scopedLiterals()
        let reachable: Set<String> = [ScopedText.lidarTierSummary().key, ScopedText.accuracyExplanation().key]
        for (key, entry) in catalog.strings {
            var texts = [key]
            for localization in (entry.localizations ?? [:]).values {
                if let unit = localization.stringUnit { texts.append(unit.value) }
                for variant in (localization.variations?.plural ?? [:]).values { texts.append(variant.stringUnit.value) }
            }
            guard texts.contains(where: Self.promises) else { continue }
            #expect(scoped.contains(key), "\(path): «\(key)» names what this release doesn't have; move it into \(Self.scopedTextFile) behind its switch")
            #expect(!reachable.contains(key), "\(path): «\(key)» shows with the switches off")
        }
    }

    /// The catalogs this suite reads are all the app has.
    @Test func everyCatalogIsScanned() throws {
        let found = Self.files(under: ["App", "Packages/LidarkaUI/Sources"], extension: "xcstrings").map(\.path).sorted()
        #expect(found == Self.catalogs.sorted())
    }

    // MARK: The code

    /// No string literal in the code that ships names a switched-off part, outside `ScopedText`.
    /// Not scanned: comments, `#Preview` blocks, and what a person never reaches in an App Store
    /// build: `App/Internal` (compiled out without `LIDARKA_INTERNAL`), `App/Lab` and the component
    /// gallery (opened only from the internal tools' menu), `App/Preview` (Debug only).
    @Test func codeLinesThatPromiseAreScoped() throws {
        let skipped = ["App/Internal/", "App/Lab/", "App/Preview/", "Packages/LidarkaUI/Sources/LidarkaUI/Gallery/"]
        let sources = Self.files(under: ["App", "Packages/LidarkaUI/Sources"], extension: "swift")
            .filter { file in !skipped.contains { file.path.hasPrefix($0) } }
        #expect(sources.count > 100)
        #expect(sources.contains { $0.path == Self.scopedTextFile })
        var scopedHits = 0
        for file in sources {
            for (line, literal) in try Self.literals(in: file.url) where Self.promises(literal) {
                if file.path == Self.scopedTextFile {
                    scopedHits += 1
                } else {
                    Issue.record("\(file.path):\(line): «\(literal)» names what this release doesn't have; move it into \(Self.scopedTextFile)")
                }
            }
        }
        // The scanner sees ScopedText's own lines: it would see them anywhere else too.
        #expect(scopedHits >= 7)
    }

    /// No string literal in the code that ships names AI cleanup outside `App/AI`.
    @Test func codeLinesThatNameAICleanupAreInItsFolder() throws {
        let skipped = ["App/Internal/", "App/Lab/", "App/Preview/", "Packages/LidarkaUI/Sources/LidarkaUI/Gallery/"]
        let sources = Self.files(under: ["App", "Packages/LidarkaUI/Sources"], extension: "swift")
            .filter { file in !skipped.contains { file.path.hasPrefix($0) } }
        var own = 0
        for file in sources {
            for (line, literal) in try Self.literals(in: file.url) where Self.namesAICleanup(literal) {
                if file.path.hasPrefix(Self.aiFolder) {
                    own += 1
                } else {
                    Issue.record("\(file.path):\(line): «\(literal)» names AI cleanup; move it into App/AI/AIText.swift")
                }
            }
        }
        // The scanner sees AIText's own lines: it would see them anywhere else too.
        #expect(own >= 10)
        #expect(Self.namesAICleanup("Clean up the space…") && Self.namesAICleanup("Ранній доступ для підтримувачів"))
        #expect(!Self.namesAICleanup("AI tools to clean up and complete models"))
    }

    /// The scanner reads literals, skips comments and previews.
    @Test func theScannerReadsLiteralsOnly() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "scope-\(UUID().uuidString).swift")
        defer { try? FileManager.default.removeItem(at: url) }
        try """
        /// The Mac app is in development.
        let a = Text("Scan a room") // with a floor plan
        let b = Text("Rooms with a \\"floor plan\\"")
        #Preview {
            Text(verbatim: "Максимум на Mac")
        }
        let c = "Обробка на Mac"
        """.write(to: url, atomically: true, encoding: .utf8)
        let found = try Self.literals(in: url).map(\.text)
        #expect(found == ["Scan a room", #"Rooms with a \"floor plan\""#, "Обробка на Mac"])
        #expect(found.filter(Self.promises).count == 2)
        #expect(!Self.promises("the floor plane"))
        #expect(Self.promises("Capture here, process on Mac"))
    }

    // MARK: Helpers

    static let everyDevice: [DeviceCapabilities] = [false, true].flatMap { lidar in
        [false, true].flatMap { objectCapture in
            [false, true].map { roomPlan in
                DeviceCapabilities(
                    hasLiDAR: lidar, supportsObjectCapture: objectCapture, supportsRoomPlan: roomPlan,
                    supportsNativeSplatRendering: false)
            }
        }
    }

    static func catalog(_ path: String) throws -> Catalog {
        try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: repository.appending(path: path)))
    }

    /// Every string literal of `ScopedText.swift`.
    static func scopedLiterals() throws -> Set<String> {
        Set(try literals(in: repository.appending(path: scopedTextFile)).map(\.text))
    }

    /// Files with this extension under the folders, with their paths from the repository's root.
    static func files(under folders: [String], extension wanted: String) -> [(path: String, url: URL)] {
        var prefix = repository.path(percentEncoded: false)
        if !prefix.hasSuffix("/") { prefix += "/" }
        var found: [(path: String, url: URL)] = []
        for folder in folders {
            let enumerator = FileManager.default.enumerator(
                at: repository.appending(path: folder), includingPropertiesForKeys: nil)
            while let url = enumerator?.nextObject() as? URL {
                guard url.pathExtension == wanted else { continue }
                let full = url.path(percentEncoded: false)
                found.append((path: full.hasPrefix(prefix) ? String(full.dropFirst(prefix.count)) : full, url: url))
            }
        }
        return found
    }

    /// The string literals of a Swift file with their line numbers, outside comments and `#Preview`
    /// blocks. Enough for this code base: one-line literals, `//` comments.
    static func literals(in url: URL) throws -> [(line: Int, text: String)] {
        let source = try String(contentsOf: url, encoding: .utf8)
        var found: [(line: Int, text: String)] = []
        var previewDepth: Int?
        for (index, line) in source.components(separatedBy: "\n").enumerated() {
            let code = Array(line)
            var strings: [String] = []
            var opened = 0, closed = 0
            var i = 0
            var start: Int?
            while i < code.count {
                let c = code[i]
                if let from = start {
                    if c == "\\" {
                        i += 2
                        continue
                    }
                    if c == "\"" {
                        strings.append(String(code[from..<i]))
                        start = nil
                    }
                } else {
                    if c == "/", i + 1 < code.count, code[i + 1] == "/" { break }
                    if c == "\"" { start = i + 1 }
                    if c == "{" { opened += 1 }
                    if c == "}" { closed += 1 }
                }
                i += 1
            }
            if previewDepth == nil, line.trimmingCharacters(in: .whitespaces).hasPrefix("#Preview") {
                previewDepth = 0
            }
            if let depth = previewDepth {
                let next = depth + opened - closed
                previewDepth = next <= 0 && opened + closed + depth > 0 ? nil : next
                continue
            }
            found += strings.map { (line: index + 1, text: $0) }
        }
        return found
    }
}
