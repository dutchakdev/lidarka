import Foundation
import LidarkaUI
import ScanCore
import SwiftUI
import Testing
@testable import Lidarka

@Suite("Formatting scan facts")
struct ScanFormatTests {
    /// Locale-neutral comparison: «14,4» and «14.4» read the same.
    static func neutral(_ text: String) -> String {
        text.replacingOccurrences(of: ",", with: ".")
    }

    @Test func texturesReadAsKilopixels() {
        #expect(ScanFormat.texture(4_096) == "4K")
        #expect(ScanFormat.texture(2_048) == "2K")
        #expect(ScanFormat.texture(16_384) == "16K")
        #expect(Self.neutral(ScanFormat.texture(1_536)) == "1.5K")
        #expect(ScanFormat.texture(512).hasPrefix("512"))
        #expect(ScanFormat.texture(512).hasSuffix("px"))
    }

    @Test(arguments: [
        (UnitsSetting.millimetres, "144 × 144 × 246"),
        (.centimetres, "14.4 × 14.4 × 24.6"),
        (.metres, "0.14 × 0.14 × 0.25"),
        (.inches, "5.7 × 5.7 × 9.7"),
    ])
    func dimensionsFollowTheUnits(_ units: UnitsSetting, _ expected: String) {
        let text = ScanFormat.dimensions(Dimensions(x: 144, y: 144, z: 246), units: units)
        #expect(Self.neutral(text) == expected + " " + units.symbol)
        #expect(!units.symbol.isEmpty)
    }

    @Test func datesSayTodayYesterdayOrTheDay() {
        let calendar = Calendar(identifier: .gregorian)
        let now = SampleLibrary.now
        let today = ScanFormat.shortDate(now.addingTimeInterval(-60), now: now, calendar: calendar)
        let yesterday = ScanFormat.shortDate(now.addingTimeInterval(-86_400), now: now, calendar: calendar)
        let lastMonth = ScanFormat.shortDate(now.addingTimeInterval(-30 * 86_400), now: now, calendar: calendar)
        let lastYear = ScanFormat.shortDate(now.addingTimeInterval(-400 * 86_400), now: now, calendar: calendar)
        #expect(Set([today, yesterday, lastMonth, lastYear]).count == 4)
        #expect(lastYear.contains("2025"))
        #expect(!lastMonth.contains("2026"))
    }

    @Test func modelQualitiesHaveTitlesAndMethods() {
        for quality in ModelQuality.allCases {
            #expect(!String(localized: quality.title).isEmpty)
        }
        #expect(CaptureMode.object.accuracyMethod(of: .max) == .lidarAndMac)
    }

    /// Quick LiDAR's number is the model's agreement with its own depth: shown as that, never as an
    /// accuracy. Object Capture on the device has no number at all.
    @Test func onlyQuickLidarShowsANumberAndItReadsAsAMatchWithLiDAR() {
        for quality in [ModelQuality.preview, .onDevice] {
            #expect(CaptureMode.quickLidar.accuracyMethod(of: quality) == .lidarAgreement)
            #expect(CaptureMode.object.accuracyMethod(of: quality) == nil)
            #expect(CaptureMode.area.accuracyMethod(of: quality) == nil)
        }
        func uk(_ key: String.LocalizationValue) -> String {
            var resource = LocalizedStringResource(key)
            resource.locale = Locale(identifier: "uk")
            return String(localized: resource)
        }
        #expect(uk("Matches LiDAR") == "Відповідність LiDAR")
        #expect(uk("How the match with LiDAR is measured") == "Як вимірюємо відповідність LiDAR")
    }

    @MainActor @Test func theViewerChipSaysMatchesLiDARForQuickLidar() throws {
        var facts = ModelFacts()
        facts.triangles = 248_000
        facts.fileBytes = 86_000_000
        facts.accuracyMillimetres = 4
        facts.accuracyMethod = .lidarAgreement
        let detail = try #require(InfoChip.detail(facts, units: .millimetres))
        #expect(!detail.contains("±"))
        var match = try #require(InfoChip.lidarMatch(facts, units: .millimetres))
        match.locale = Locale(identifier: "uk")
        #expect(String(localized: match).hasPrefix("Відповідність LiDAR ±4"))

        // An estimate from the Mac keeps the short «±2 мм» in the line; no method, no number.
        facts.accuracyMethod = .lidarAndMac
        #expect(InfoChip.detail(facts, units: .millimetres)?.contains("±") == true)
        #expect(InfoChip.lidarMatch(facts, units: .millimetres) == nil)
        facts.accuracyMethod = nil
        #expect(InfoChip.detail(facts, units: .millimetres)?.contains("±") == false)
    }
}

@Suite("Settings values")
struct SettingsOptionsTests {
    /// The stored strings are a contract with the capture flow and export: they never change.
    @Test func storedValuesAreStable() {
        #expect(QualitySetting.allCases.map(\.rawValue) == ["on-device", "later"])
        #expect(QualitySetting.default == .onDevice)
        #expect(ExportPresetSetting.allCases.map(\.rawValue) == ["print", "ar-web", "game", "point-cloud", "raw"])
        #expect(ExportPresetSetting.default == .arWeb)
        #expect(UnitsSetting.allCases.map(\.rawValue) == ["mm", "cm", "m", "in"])
        #expect(AppearanceSetting.allCases.map(\.rawValue) == ["system", "light", "dark"])
    }

    @Test func unknownStoredValuesFallBackToDefaults() {
        #expect(QualitySetting(stored: "mac") == .onDevice)
        #expect(ExportPresetSetting(stored: "") == .arWeb)
        #expect(UnitsSetting(stored: "furlong") == .millimetres)
        #expect(AppearanceSetting(stored: "sepia") == .system)
        #expect(UnitsSetting(stored: AppSettings.Default.units) == .millimetres)
        #expect(AppearanceSetting(stored: AppSettings.Default.appearance) == .system)
    }

    @Test func appearanceMapsToColorSchemes() {
        #expect(AppearanceSetting.system.colorScheme == nil)
        #expect(AppearanceSetting.light.colorScheme == .light)
        #expect(AppearanceSetting.dark.colorScheme == .dark)
    }

    @Test func limitedDevicesCannotScan() {
        #expect(!DeviceProbe.unknown.canScan)
        #expect(!SampleLibrary.limitedProbe.canScan)
        #expect(SampleLibrary.fullProbe.canScan)
        let lidarOnly = DeviceProbe(
            model: "iPad8,9", systemVersion: "26.0",
            capabilities: DeviceCapabilities(
                hasLiDAR: true, supportsObjectCapture: false, supportsRoomPlan: true, supportsNativeSplatRendering: false))
        #expect(lidarOnly.canScan)
    }

    /// Without the Mac app (1.0), the iPad Pro 2020 says plainly it doesn't do objects; with it, the
    /// row is «partial»: captured here, processed on the Mac.
    @Test func capabilityRowsAreHonestAboutTheMac() {
        let ipad2020 = DeviceCapabilities(
            hasLiDAR: true, supportsObjectCapture: false, supportsRoomPlan: true, supportsNativeSplatRendering: false)
        #expect(ipad2020.availability(of: .object).rowStatus == .unavailable)
        #expect(ipad2020.availability(of: .object).explanation != nil)
        #expect(ipad2020.availability(of: .object, in: .everything).rowStatus == .partial)
        #expect(ipad2020.availability(of: .object, in: .everything).explanation != nil)
        #expect(ipad2020.availability(of: .quickLidar).rowStatus == .available)
        #expect(ipad2020.availability(of: .quickLidar).explanation == nil)
        let phone = SampleLibrary.limitedProbe.capabilities
        #expect(CaptureMode.allCases.allSatisfy { phone.availability(of: $0).rowStatus == .unavailable })
    }
}

/// The app's String Catalog: source `en`, every key in `uk` (plurals with every Ukrainian form),
/// placeholders kept, and the built app really resolving Ukrainian.
@Suite("App strings: en source, uk translation")
struct AppStringsTests {
    static let catalogURL = URL(filePath: #filePath)
        .deletingLastPathComponent()  // AppTests
        .deletingLastPathComponent()
        .appending(path: "App/Localizable.xcstrings")

    static func catalog() throws -> [String: Any] {
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: catalogURL))
        return try #require(object as? [String: Any])
    }

    static func placeholders(_ text: String) -> [String] {
        text.matches(of: /%(?:\d+\$)?(lld|ld|d|@|f)/).map { String($0.output.1) }.sorted()
    }

    @Test func everyKeyIsTranslatedToUkrainian() throws {
        let catalog = try Self.catalog()
        #expect(catalog["sourceLanguage"] as? String == "en")
        let strings = try #require(catalog["strings"] as? [String: [String: Any]])
        #expect(strings.count > 100)
        for (key, entry) in strings {
            let localizations = entry["localizations"] as? [String: Any]
            let uk = localizations?["uk"] as? [String: Any]
            if let unit = uk?["stringUnit"] as? [String: String] {
                #expect(unit["state"] == "translated", "\(key)")
                #expect(unit["value"]?.isEmpty == false, "\(key)")
                #expect(Self.placeholders(unit["value"] ?? "") == Self.placeholders(key), "\(key)")
            } else {
                let variations = uk?["variations"] as? [String: Any]
                let plural = try #require(variations?["plural"] as? [String: [String: [String: String]]], "\(key): no uk")
                #expect(Set(plural.keys) == ["one", "few", "many", "other"], "\(key)")
                for (form, unit) in plural {
                    let value = unit["stringUnit"]?["value"] ?? ""
                    #expect(Self.placeholders(value) == Self.placeholders(key), "\(key) [\(form)]")
                }
            }
        }
    }

    @Test(arguments: [
        ("Scans", "Скани"),
        ("Make your first scan", "Зроби перший скан"),
        ("Scanning needs an iPhone Pro or iPad Pro with LiDAR", "Для сканування потрібен iPhone Pro або iPad Pro з LiDAR"),
        ("Device capabilities", "Можливості пристрою"),
    ])
    func theAppResolvesUkrainian(_ key: String, _ expected: String) {
        var resource = LocalizedStringResource(String.LocalizationValue(key))
        resource.locale = Locale(identifier: "uk")
        #expect(String(localized: resource) == expected)
    }

    @Test func pluralsResolvePerUkrainianForm() {
        func delete(_ count: Int) -> String {
            var resource = LocalizedStringResource("Delete · \(count) scans")
            resource.locale = Locale(identifier: "uk")
            return String(localized: resource)
        }
        #expect(delete(1) == "Видалити · 1 скан")
        #expect(delete(3) == "Видалити · 3 скани")
        #expect(delete(14) == "Видалити · 14 сканів")
    }
}
