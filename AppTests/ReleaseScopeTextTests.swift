import Foundation
import ScanCore
import Testing
@testable import Lidarka

/// What 1.0 doesn't have, the app doesn't promise (product plan P7, App Review 2.3.1): with a
/// `ReleaseScope` switch off, no line a person can read names room capture's floor plan, the Mac app
/// or anything «in development». Such lines live only in `App/Shared/ScopedText.swift`, behind their
/// switch; this suite scans every String Catalog and the code that ships for them anywhere else.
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

    // MARK: The switches

    @Test func thisReleaseShipsNeitherRoomsNorTheMacApp() {
        #expect(!ReleaseScope.current.roomMode)
        #expect(!ReleaseScope.current.macApp)
        #expect(!ReleaseScope.current.listedModes.contains(.room))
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
    @Test(arguments: [
        "App/Localizable.xcstrings", "App/Capture/Capture.xcstrings", "App/Viewer/Viewer.xcstrings",
        "App/Support/Support.xcstrings", "App/Export/Export.xcstrings", "App/InfoPlist.xcstrings",
        "Packages/LidarkaUI/Sources/LidarkaUI/Resources/Localizable.xcstrings",
    ])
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
        #expect(found == [
            "App/Capture/Capture.xcstrings", "App/Export/Export.xcstrings", "App/InfoPlist.xcstrings",
            "App/Localizable.xcstrings", "App/Support/Support.xcstrings", "App/Viewer/Viewer.xcstrings",
            "Packages/LidarkaUI/Sources/LidarkaUI/Resources/Localizable.xcstrings",
        ])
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
