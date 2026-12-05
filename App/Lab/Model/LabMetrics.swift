import Foundation

/// Small, pure maths for the lab's report.
enum LabMath {
    /// Rounds to `places` decimals (2 by default): the report's precision for seconds and sizes.
    static func round(_ value: Double, places: Int = 2) -> Double {
        let scale = pow(10, Double(places))
        return (value * scale).rounded() / scale
    }

    /// How long each value lasted on a timeline of `(t, value)` changes: each lasts until the
    /// next change, the last one until `end`. Out-of-order marks are sorted (stably); time
    /// before the first mark and after `end` counts for nothing. A value that occurred keeps its
    /// key even at zero seconds.
    static func durations(of marks: [(t: Double, value: String)], until end: Double) -> [String: Double] {
        let sorted = marks.enumerated()
            .sorted { $0.element.t == $1.element.t ? $0.offset < $1.offset : $0.element.t < $1.element.t }
            .map(\.element)
        var result: [String: Double] = [:]
        for (index, mark) in sorted.enumerated() {
            let next = index + 1 < sorted.count ? sorted[index + 1].t : end
            result[mark.value, default: 0] += max(0, min(next, end) - mark.t)
        }
        return result.mapValues { round($0) }
    }
}

/// One reading of the process's resources, about once a second while the lab works.
struct ResourceSample: Codable, Equatable, Sendable {
    var t: Double
    /// `task_vm_info.phys_footprint`: what jetsam counts against the app.
    var footprintMB: Double?
    /// `os_proc_available_memory()`: what is left before jetsam.
    var availableMB: Double?
    /// `ProcessInfo.ThermalState`: `nominal`, `fair`, `serious`, `critical`.
    var thermal: String
    /// `UIDevice.batteryLevel` in per cent; nil where unknown (the Simulator).
    var batteryPercent: Double?
    /// `capture`, `reconstruction#<id>` or `idle`.
    var phase: String
}

struct ThermalChange: Codable, Equatable, Sendable {
    var t: Double
    var state: String
}

/// What a window of samples says: peaks, the thermal path and the battery drain.
struct ResourceSummary: Codable, Equatable, Sendable {
    var samples: Int
    var seconds: Double
    var peakFootprintMB: Double?
    var peakFootprintT: Double?
    var minAvailableMB: Double?
    /// Seconds in each thermal state, each sample's state lasting until the next sample.
    var thermalSeconds: [String: Double]
    var thermalChanges: [ThermalChange]
    var maxThermal: String?
    var batteryStartPercent: Double?
    var batteryEndPercent: Double?
    /// End minus start: negative when the battery drained.
    var batteryDeltaPercent: Double?

    /// Thermal states from cool to hot; an unknown name sorts below them all.
    static let thermalOrder = ["nominal", "fair", "serious", "critical"]

    /// The summary of the samples in `from...to`; nil when none falls inside.
    init?(samples all: [ResourceSample], from start: Double, to end: Double) {
        let window = all.filter { $0.t >= start && $0.t <= end }.sorted { $0.t < $1.t }
        guard !window.isEmpty else { return nil }
        samples = window.count
        seconds = LabMath.round(max(0, end - start))

        let peak = window.filter { $0.footprintMB != nil }.max { ($0.footprintMB ?? 0) < ($1.footprintMB ?? 0) }
        peakFootprintMB = peak?.footprintMB
        peakFootprintT = peak?.t
        minAvailableMB = window.compactMap(\.availableMB).min()

        var changes: [ThermalChange] = []
        for sample in window where changes.last?.state != sample.thermal {
            changes.append(ThermalChange(t: sample.t, state: sample.thermal))
        }
        thermalChanges = changes
        thermalSeconds = LabMath.durations(of: window.map { (t: $0.t, value: $0.thermal) }, until: end)
        maxThermal = window.map(\.thermal).max { Self.rank($0) < Self.rank($1) }

        let battery = window.compactMap(\.batteryPercent)
        batteryStartPercent = battery.first
        batteryEndPercent = battery.last
        if let first = battery.first, let last = battery.last {
            batteryDeltaPercent = LabMath.round(last - first)
        } else {
            batteryDeltaPercent = nil
        }
    }

    static func rank(_ thermal: String) -> Int {
        thermalOrder.firstIndex(of: thermal) ?? -1
    }
}

/// The model's largest dimension against the ruler (product plan §8: ≤ 1 % or ±2 mm on
/// 10–50 cm objects). Both bounds are reported; the conclusion is the spike's.
struct ScaleCheck: Codable, Equatable, Sendable {
    var rulerMM: Double
    var modelMM: Double
    /// Model minus ruler.
    var errorMM: Double
    var errorPercent: Double
    var withinOnePercent: Bool
    var withinTwoMM: Bool

    /// Nil for a ruler size that is not a positive, finite number.
    init?(rulerMM: Double, modelMM: Double) {
        guard rulerMM.isFinite, rulerMM > 0, modelMM.isFinite, modelMM >= 0 else { return nil }
        self.rulerMM = rulerMM
        self.modelMM = LabMath.round(modelMM, places: 1)
        let error = modelMM - rulerMM
        let percent = error / rulerMM * 100
        errorMM = LabMath.round(error, places: 1)
        errorPercent = LabMath.round(percent)
        withinOnePercent = abs(percent) <= 1
        withinTwoMM = abs(error) <= 2
    }
}

extension LabMath {
    /// A ruler entry as the owner types it: "123", "123.5" or "123,5" millimetres. Nil for
    /// anything else, zero or a negative number.
    static func millimetres(from text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard !trimmed.isEmpty, let value = Double(trimmed), value.isFinite, value > 0 else { return nil }
        return value
    }

    /// "1:05", "12:00", "1:02:03" for a duration in seconds.
    static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "–" }
        let total = Int(max(0, seconds).rounded())
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        let ss = s < 10 ? "0\(s)" : "\(s)"
        if h > 0 {
            let mm = m < 10 ? "0\(m)" : "\(m)"
            return "\(h):\(mm):\(ss)"
        }
        return "\(m):\(ss)"
    }

    /// "12.3 MB" for a byte count (decimal megabytes, as Files shows them).
    static func megabytes(_ bytes: Int64) -> String {
        "\(round(Double(bytes) / 1_000_000, places: 1)) MB"
    }
}
