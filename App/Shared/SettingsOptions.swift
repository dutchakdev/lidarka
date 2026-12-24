import Foundation
import SwiftUI

/// The values Settings (S23) writes under `AppSettings.Key`. Raw values are the stored strings;
/// the capture flow and export read the same keys.

/// `AppSettings.Key.appearance`.
enum AppearanceSetting: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: Self { self }

    /// `nil` follows the system.
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    var title: LocalizedStringResource {
        switch self {
        case .system: "Automatic"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    var symbol: String {
        switch self {
        case .system: "circle.lefthalf.filled"
        case .light: "sun.max"
        case .dark: "moon"
        }
    }

    init(stored: String) {
        self = AppearanceSetting(rawValue: stored) ?? .system
    }
}

/// `AppSettings.Key.processingQuality`: what «Обробити» does by default after a capture (S11).
/// «Максимум на Mac» joins when the Mac companion exists.
enum QualitySetting: String, CaseIterable, Identifiable {
    /// Reconstruct on this device right after the capture.
    case onDevice = "on-device"
    /// Keep the raw data; process later.
    case later

    static let `default` = QualitySetting.onDevice

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .onDevice: "On this device"
        case .later: "Later"
        }
    }

    init(stored: String) {
        self = QualitySetting(rawValue: stored) ?? .default
    }
}

/// `AppSettings.Key.exportPreset`: the preset the export sheet (S20) opens with.
enum ExportPresetSetting: String, CaseIterable, Identifiable {
    case printing = "print"
    case arWeb = "ar-web"
    case game
    case pointCloud = "point-cloud"
    case raw

    static let `default` = ExportPresetSetting.arWeb

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .printing: "3D printing"
        case .arWeb: "AR and web"
        case .game: "Game, 3D editor"
        case .pointCloud: "Point cloud"
        case .raw: "Raw data"
        }
    }

    init(stored: String) {
        self = ExportPresetSetting(rawValue: stored) ?? .default
    }
}

/// `AppSettings.Key.units`: how lengths are shown (and exported).
enum UnitsSetting: String, CaseIterable, Identifiable {
    case millimetres = "mm"
    case centimetres = "cm"
    case metres = "m"
    case inches = "in"

    var id: Self { self }

    var unit: UnitLength {
        switch self {
        case .millimetres: .millimeters
        case .centimetres: .centimeters
        case .metres: .meters
        case .inches: .inches
        }
    }

    /// Millimetres per one of this unit.
    var millimetres: Double {
        switch self {
        case .millimetres: 1
        case .centimetres: 10
        case .metres: 1_000
        case .inches: 25.4
        }
    }

    /// Decimals shown for a length.
    var fractionDigits: Int {
        switch self {
        case .millimetres: 0
        case .centimetres, .inches: 1
        case .metres: 2
        }
    }

    /// The unit's short symbol in the reader's language («мм», «mm»).
    var symbol: String {
        symbol(in: .current)
    }

    func symbol(in locale: Locale) -> String {
        // `MeasurementFormatter` spells a lone English unit out («meter», «inches»); the unit's own
        // symbol is English («m», «in»).
        guard locale.language.languageCode != .english else { return unit.symbol }
        let formatter = MeasurementFormatter()
        formatter.locale = locale
        formatter.unitStyle = .medium
        return formatter.string(from: unit)
    }

    init(stored: String) {
        self = UnitsSetting(rawValue: stored) ?? UnitsSetting(rawValue: AppSettings.Default.units) ?? .millimetres
    }
}
