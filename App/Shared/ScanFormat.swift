import Foundation
import LidarkaUI
import ScanCore

/// How scan facts read on screen: dates, sizes, lengths, textures. Locale-aware (uk / en).
enum ScanFormat {
    /// «2,1 ГБ», «86 МБ».
    static func bytes(_ value: Int64) -> String {
        value.formatted(.byteCount(style: .file))
    }

    /// The card's meta line (sheet 3): «Сьогодні 14:32 · 2,1 ГБ», «18 лист · 86 МБ».
    static func cardMeta(_ item: LibraryScan, now: Date = AppClock.now, calendar: Calendar = .current) -> String {
        "\(shortDate(item.manifest.createdAt, now: now, calendar: calendar)) · \(bytes(item.usage.total))"
    }

    /// «Сьогодні 14:32», «Вчора 09:10», «18 лист», «18 лист 2025».
    static func shortDate(_ date: Date, now: Date = AppClock.now, calendar: Calendar = .current) -> String {
        let time = date.formatted(.dateTime.hour().minute())
        if calendar.isDate(date, inSameDayAs: now) {
            return String(localized: "Today \(time)")
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return String(localized: "Yesterday \(time)")
        }
        if calendar.isDate(date, equalTo: now, toGranularity: .year) {
            return date.formatted(.dateTime.day().month(.abbreviated))
        }
        return date.formatted(.dateTime.day().month(.abbreviated).year())
    }

    /// «18 лист. 2026 р., 14:32» (S05 «Дата»).
    static func longDate(_ date: Date) -> String {
        date.formatted(.dateTime.day().month(.abbreviated).year().hour().minute())
    }

    /// «14,4 × 14,4 × 24,6 см»: the bounding box in the chosen units, the symbol once.
    static func dimensions(_ size: Dimensions, units: UnitsSetting) -> String {
        let style = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...units.fractionDigits))
        let values = [size.x, size.y, size.z].map { ($0 / units.millimetres).formatted(style) }
        return values.joined(separator: " × ") + " " + units.symbol
    }

    /// «4K» for a 4096-pixel texture, «1,5K» for 1536; smaller ones in pixels.
    static func texture(_ side: Int) -> String {
        guard side >= 1_024 else { return "\(side.formatted(.number)) px" }
        return (Double(side) / 1_024).formatted(.number.precision(.fractionLength(0...1))) + "K"
    }

    /// «248 316».
    static func count(_ value: Int) -> String {
        value.formatted(.number)
    }
}

extension LibraryScan {
    /// The card's badge (sheets 3, 5). A ready scan shows a badge only for «Максимум · Mac», an
    /// imported model or the demo.
    var badge: StatusBadge.Status? {
        switch manifest.status {
        case .capturing, .captured: .rawOnly
        case .processing: .queued
        case .failed: .failed
        case .ready:
            if manifest.origin?.kind == .demo {
                .demo
            } else if manifest.origin?.kind == .imported {
                .imported
            } else {
                availableModel?.quality == .max ? .maximumOnMac : nil
            }
        }
    }

    /// Frames from the capture's stats, else counted on disk (an interrupted capture has no stats).
    var frames: Int {
        manifest.capture?.frames ?? frameCount
    }
}

extension ModelQuality {
    var title: LocalizedStringResource {
        switch self {
        case .preview: "Preview"
        case .onDevice: "On device"
        case .max: "Maximum"
        }
    }
}

extension CaptureMode {
    /// How a model's `accuracyMillimetres` was obtained (`AccuracyBadge`), or nil: then no number is
    /// shown, since nothing measured it.
    /// - `.max`, the Mac app's full detail: LiDAR and the Mac (`ReleaseScope.macApp`, not in 1.0).
    /// - Quick LiDAR: how closely the model follows the LiDAR depth recorded during the scan, the
    ///   median distance over its depth frames. Agreement with the sensor, not accuracy against a
    ///   tape measure, so it reads «Відповідність LiDAR».
    /// - Object Capture on the device: none.
    func accuracyMethod(of quality: ModelQuality) -> AccuracyBadge.Method? {
        if quality == .max { return .lidarAndMac }
        return self == .quickLidar ? .lidarAgreement : nil
    }

    /// The library's filter chips (sheet 3): Об'єкти · Великі · Ділянки · Приміщення · Із фото.
    var filterTitle: LocalizedStringResource {
        switch self {
        case .object: "Objects"
        case .quickLidar: "Large"
        case .area: "Areas"
        case .room: "Rooms"
        case .photos: "From photos"
        }
    }
}
