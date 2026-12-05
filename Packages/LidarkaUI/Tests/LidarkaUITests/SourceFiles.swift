import Foundation

/// Paths in the checkout, from this file's compile-time location. The simulator runs on the build
/// Mac's file system, so the tests read the sources and the app's assets directly.
enum SourceFiles {
    /// Packages/LidarkaUI
    static let package = URL(filePath: #filePath)
        .deletingLastPathComponent()  // LidarkaUITests
        .deletingLastPathComponent()  // Tests
        .deletingLastPathComponent()  // LidarkaUI

    static let repository = package
        .deletingLastPathComponent()  // Packages
        .deletingLastPathComponent()

    static let sources = package.appending(path: "Sources/LidarkaUI")
    static let catalog = sources.appending(path: "Resources/Localizable.xcstrings")
    static let strings = sources.appending(path: "Localization/Strings.swift")
    static let accentColor = repository.appending(path: "App/Assets.xcassets/AccentColor.colorset/Contents.json")

    struct Missing: Error, CustomStringConvertible {
        let url: URL
        var description: String { "cannot read \(url.path)" }
    }

    static func swiftFiles(under directory: URL) throws -> [URL] {
        guard let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil) else {
            throw Missing(url: directory)
        }
        return enumerator.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
    }
}
