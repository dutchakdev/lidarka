import Foundation
import SwiftUI
import Testing
@testable import LidarkaUI

@Suite("Token mapping")
struct TokenMappingTests {
    @MainActor
    @Test(arguments: [ColorToken.bgPrimary, .fgSecondary, .accent, .stateDanger])
    func tokenStyleFollowsTheTheme(_ token: ColorToken) {
        var environment = EnvironmentValues()
        environment.colorScheme = .light
        #expect(TokenStyle(token).resolve(in: environment) == Color(token, theme: .light))
        environment.colorScheme = .dark
        #expect(TokenStyle(token).resolve(in: environment) == Color(token, theme: .dark))
        environment.isCaptureTheme = true
        #expect(environment.tokenTheme == .capture)
        #expect(TokenStyle(token).resolve(in: environment) == Color(token, theme: .capture))
    }

    /// The app's AccentColor asset (tint of system controls) is the `accent` token, light and dark.
    @Test func accentColorAssetMatchesTheToken() throws {
        struct Asset: Decodable {
            struct Entry: Decodable {
                struct Appearance: Decodable {
                    let value: String
                }

                struct Value: Decodable {
                    let components: [String: String]
                }

                let appearances: [Appearance]?
                let color: Value
            }

            let colors: [Entry]
        }

        let asset = try JSONDecoder().decode(Asset.self, from: Data(contentsOf: SourceFiles.accentColor))
        for entry in asset.colors {
            let theme: Theme = entry.appearances?.contains { $0.value == "dark" } == true ? .dark : .light
            let expected = ColorToken.accent.value(in: theme)
            let channels = [("red", expected.red), ("green", expected.green), ("blue", expected.blue)]
            for (name, value) in channels {
                let actual = try #require(entry.color.components[name].flatMap(Double.init))
                #expect(abs(actual - value) < 0.002, "AccentColor \(theme) \(name): \(actual), token \(value)")
            }
        }
        #expect(asset.colors.count == 2)
    }

    /// Spec, acceptance 3: no literal colours or point sizes in the package's sources outside the token
    /// module (Sources/LidarkaUI/Tokens), where token values enter SwiftUI and UIKit.
    @Test func noLiteralColoursOrFontSizes() throws {
        let forbidden = ["Color(red:", "Color(hex", ".font(.system(size:"]
        let tokenModule = SourceFiles.sources.appending(path: "Tokens").resolvingSymlinksInPath().path + "/"
        let files = try SourceFiles.swiftFiles(under: SourceFiles.sources)
            .filter { !$0.resolvingSymlinksInPath().path.hasPrefix(tokenModule) }
        #expect(files.count > 10)
        #expect(files.allSatisfy { $0.lastPathComponent != "TokenColor.swift" })
        for file in files {
            let source = try String(contentsOf: file, encoding: .utf8)
            for pattern in forbidden where source.contains(pattern) {
                Issue.record("\(file.lastPathComponent) uses \(pattern)")
            }
        }
    }
}
