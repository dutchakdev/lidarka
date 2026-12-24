import Foundation
import MeshCore
import ScanCore
import Testing
@testable import Lidarka

/// What App Review meets (docs/release/app-store.md): a reviewer's device often has no LiDAR, so
/// the app must say plainly why it can't scan there and still reach the viewer, editing, export and
/// AR through the bundled demo; the privacy manifest must match the APIs the code calls, and the
/// app must make no network requests of its own.
@Suite("App Review: without LiDAR, the demo, privacy", .timeLimit(.minutes(1)))
struct AppReviewTests {
    static let repository = CaptureStringsTests.Sources.repository

    static func uk(_ resource: LocalizedStringResource) -> String { text(resource, "uk") }

    static func text(_ resource: LocalizedStringResource, _ language: String) -> String {
        var resource = resource
        resource.locale = Locale(identifier: language)
        return String(localized: resource)
    }

    // MARK: A device without LiDAR

    static let noLiDAR = DeviceCapabilities(
        hasLiDAR: false, supportsObjectCapture: false, supportsRoomPlan: false, supportsNativeSplatRendering: true)

    @Test func withoutLiDARNoModeScansAndEachSaysWhy() {
        #expect(Self.noLiDAR.tier == .limited)
        for mode in ReleaseScope.current.listedModes {
            let availability = Self.noLiDAR.availability(of: mode)
            // Photos need no LiDAR, only a device iOS reconstructs on: this one isn't.
            #expect(availability == .unavailable(mode == .photos ? .noPhotogrammetry : .noLiDAR), "\(mode)")
            #expect(availability.explanation != nil, "\(mode)")
        }
        // What the device can do instead, in plain words, in both languages.
        #expect(Self.text(DeviceTier.limited.summary, "en") == "No LiDAR: import, view, edit and export models, and AR.")
        #expect(Self.uk(DeviceTier.limited.summary) == "Без LiDAR: імпорт, перегляд, редагування й експорт моделей, AR.")
        #expect(Self.uk("Scanning needs an iPhone Pro or iPad Pro with LiDAR") == "Для сканування потрібен iPhone Pro або iPad Pro з LiDAR")
        #expect(Self.uk("You can still import, view, edit and export models and see them in AR.")
            == "Імпорт, перегляд, редагування, експорт і AR працюють і тут.")
    }

    /// The empty library offers the demo on every device; without LiDAR, import first.
    @Test func everyEmptyLibraryOffersTheDemo() {
        #expect(LibraryEmptyAction.offered(canScan: false, photos: false) == [.importModel, .tryTheViewer])
        #expect(LibraryEmptyAction.offered(canScan: true, photos: true) == [.fromPhotos, .tryTheViewer])
        #expect(Self.uk(ViewerL10n.tryTheViewer) == "Спробуй переглядач")
    }

    // MARK: The demo

    /// The demo is made in code (MeshCore's procedural vase): no captured content ships, and the
    /// scan it becomes is small (about 2 MB), textured, opens again and exports in every format.
    /// The thumbnail is QuickLook's best effort (the simulator often has none), so it isn't required.
    @Test func theDemoIsSmallOpensAndExports() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "review-demo-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = ScanLibrary(root: folder)
        let device = CaptureDevice(model: "iPhone18,3", systemVersion: "26.2", tier: .limited)
        let id = try await ModelImporter.addDemo(name: "Ceramic vase", library: library, device: device)
        let item = try library.item(id)
        #expect(item.manifest.origin?.kind == .demo)
        #expect(item.manifest.status == .ready)
        #expect(item.usage.raw == 0)
        #expect(item.usage.models > 0 && item.usage.total <= 3 * 1_024 * 1_024, "\(item.usage.total) bytes")

        let model = try #require(item.availableModel)
        #expect(model.textureSize == 512)
        let work = folder.appending(path: "work", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let loaded = try ModelFileLoader.load(item.bundle.root.appending(path: model.path), workDirectory: work)
        guard case .mesh(let mesh) = loaded.geometry else {
            Issue.record("the demo reads back as a point cloud")
            return
        }
        #expect(mesh.triangleCount > 20_000)

        for format in ExportFormat.allCases {
            let files = try MeshExporter.export(mesh, format: format, options: ExportOptions(), title: "Ceramic vase")
            #expect(!files.isEmpty && files.allSatisfy { !$0.data.isEmpty }, "\(format)")
        }
    }

    // MARK: Privacy

    /// `App/PrivacyInfo.xcprivacy`: no tracking, no collected data, and a required-reason API
    /// category declared exactly when the code that ships calls one of its APIs.
    @Test func thePrivacyManifestMatchesTheCode() throws {
        let data = try Data(contentsOf: Self.repository.appending(path: "App/PrivacyInfo.xcprivacy"))
        let plist = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        #expect(plist["NSPrivacyTracking"] as? Bool == false)
        #expect((plist["NSPrivacyTrackingDomains"] as? [Any])?.isEmpty == true)
        #expect((plist["NSPrivacyCollectedDataTypes"] as? [Any])?.isEmpty == true)
        let accessed = try #require(plist["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        var declared: [String: [String]] = [:]
        for entry in accessed {
            let type = try #require(entry["NSPrivacyAccessedAPIType"] as? String)
            declared[type] = try #require(entry["NSPrivacyAccessedAPITypeReasons"] as? [String])
        }

        let code = try Self.shippedCode()
        for (category, patterns) in Self.requiredReasonAPIs {
            let regexes = try patterns.map { try Regex($0) }
            let hits = code.filter { file in regexes.contains { file.text.contains($0) } }.map(\.path)
            if hits.isEmpty {
                #expect(declared[category] == nil, "\(category) is declared, but no code calls its APIs")
            } else {
                #expect(declared[category]?.isEmpty == false, "\(category) is called (\(hits.prefix(3).joined(separator: ", "))) but not declared")
            }
        }
        #expect(declared["NSPrivacyAccessedAPICategoryUserDefaults"] == ["CA92.1"])
        #expect(declared["NSPrivacyAccessedAPICategoryDiskSpace"] == ["E174.1", "85F4.1", "7D9E.1"])
    }

    /// «Data Not Collected»: apart from StoreKit, the app has no network code. Links open in Safari,
    /// mail goes through the person's own mail app, files through the share sheet.
    @Test func theAppMakesNoNetworkRequestsOfItsOwn() throws {
        let network = [
            #"\bURLSession\b"#, #"\bURLRequest\b"#, #"\bNWConnection\b"#, #"\bNWPathMonitor\b"#, #"\bNWListener\b"#,
            #"^\s*import\s+Network\b"#, #"\bWKWebView\b"#, #"\bSFSafariViewController\b"#, #"\bCFStream"#,
            #"\bASWebAuthenticationSession\b"#, #"\bMultipeerConnectivity\b"#,
        ]
        let regexes = try network.map { (pattern: $0, regex: try Regex($0).anchorsMatchLineEndings()) }
        for file in try Self.shippedCode() {
            for (pattern, regex) in regexes {
                #expect(!file.text.contains(regex), "\(file.path): \(pattern)")
            }
        }
    }

    /// Apple's required-reason API categories and the calls that need them
    /// ("Describing use of required reason API").
    static let requiredReasonAPIs: [(String, [String])] = [
        ("NSPrivacyAccessedAPICategoryUserDefaults", [#"\bUserDefaults\b"#, #"@AppStorage\b"#]),
        ("NSPrivacyAccessedAPICategoryFileTimestamp", [
            #"\bcreationDate(Key)?\b"#, #"\bcontentModificationDate(Key)?\b"#, #"\bmodificationDate\b"#,
            #"\bfileModificationDate\b"#, #"\bcontentAccessDate(Key)?\b"#, #"\battributesOfItem\b"#,
            #"\bNSFile(Creation|Modification)Date\b"#, #"\b[fl]?stat\("#, #"\bfstatat\("#, #"\bgetattrlist"#,
        ]),
        ("NSPrivacyAccessedAPICategorySystemBootTime", [#"\bsystemUptime\b"#, #"\bmach_absolute_time\b"#, #"\bkern\.boottime\b"#]),
        ("NSPrivacyAccessedAPICategoryDiskSpace", [
            #"\bvolumeAvailableCapacity"#, #"\bvolumeTotalCapacity"#, #"\bsystemFreeSize\b"#, #"\bsystemSize\b"#,
            #"\b[f]?statv?fs\("#,
        ]),
        ("NSPrivacyAccessedAPICategoryActiveKeyboards", [#"\bactiveInputModes\b"#]),
    ]

    /// The code that goes into the app, comments left out: the app's own sources and the packages'
    /// (meshoptimizer's C++ included). Not tests, not previews' Debug-only samples.
    static func shippedCode() throws -> [(path: String, text: String)] {
        let roots = ["App", "Packages/LidarkaCore/Sources", "Packages/LidarkaUI/Sources", "Packages/LidarkaAI/Sources"]
        let extensions: Set<String> = ["swift", "c", "cpp", "h", "m", "mm"]
        var prefix = repository.path(percentEncoded: false)
        if !prefix.hasSuffix("/") { prefix += "/" }
        var files: [(path: String, text: String)] = []
        for root in roots {
            let enumerator = FileManager.default.enumerator(at: repository.appending(path: root), includingPropertiesForKeys: nil)
            while let url = enumerator?.nextObject() as? URL {
                guard extensions.contains(url.pathExtension) else { continue }
                let path = url.path(percentEncoded: false)
                let text = try String(contentsOf: url, encoding: .utf8)
                    .components(separatedBy: "\n")
                    .map { line in
                        let trimmed = line.trimmingCharacters(in: .whitespaces)
                        if trimmed.hasPrefix("//") || trimmed.hasPrefix("*") || trimmed.hasPrefix("/*") { return "" }
                        guard let comment = line.range(of: " // ") else { return line }
                        return String(line[..<comment.lowerBound])
                    }
                    .joined(separator: "\n")
                files.append((path: path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : path, text: text))
            }
        }
        #expect(files.count > 150)
        return files
    }

    // MARK: Words

    /// 1.0's wording (docs/release/app-store.md): every *core* feature is free, the code is on
    /// GitHub under PolyForm Perimeter (not «open source»), and no line says everything is free.
    @Test(arguments: [
        "App/Localizable.xcstrings", "App/Capture/Capture.xcstrings", "App/Viewer/Viewer.xcstrings",
        "App/Support/Support.xcstrings", "App/InfoPlist.xcstrings", "App/AI/AI.xcstrings",
        "App/Details/Versions.xcstrings", "App/Export/Export.xcstrings",
        "Packages/LidarkaUI/Sources/LidarkaUI/Resources/Localizable.xcstrings",
    ])
    func noLineOverPromises(_ path: String) throws {
        let catalog = try ReleaseScopeTextTests.catalog(path)
        let overPromise = try Regex(
            [
                #"open[- ]source"#, #"\bapache\b"#, #"відкрит\w* код"#, #"\ball features\b"#, #"\bevery feature\b"#,
                #"\beverything (works|in Lidarka works)\b"#, #"\bусе (працює|в Lidarka працює)\b"#, #"\bусі функції\b"#,
            ].joined(separator: "|")
        ).ignoresCase()
        for (key, entry) in catalog.strings {
            var texts = [key]
            for localization in (entry.localizations ?? [:]).values {
                if let unit = localization.stringUnit { texts.append(unit.value) }
                for variant in (localization.variations?.plural ?? [:]).values { texts.append(variant.stringUnit.value) }
            }
            for text in texts {
                #expect(!text.contains(overPromise), "\(path): «\(text)»")
            }
        }
    }
}
