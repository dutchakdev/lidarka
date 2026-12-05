import Foundation
import Testing
@testable import Lidarka

@Suite("Lab metrics")
struct LabMetricsTests {
    @Test func durationsLastUntilTheNextChange() {
        let marks: [(t: Double, value: String)] = [(10, "b"), (0, "a"), (25, "a"), (25, "c")]
        // a 0–10, b 10–25, a for no time at 25, c 25–40.
        #expect(LabMath.durations(of: marks, until: 40) == ["a": 10, "b": 15, "c": 15])
        #expect(LabMath.durations(of: [(t: 5, value: "a")], until: 3) == ["a": 0])
        #expect(LabMath.durations(of: [], until: 3).isEmpty)
    }

    @Test func roundsToTheReportsPrecision() {
        #expect(LabMath.round(1.005_1) == 1.01)
        #expect(LabMath.round(12.345, places: 1) == 12.3)
        #expect(LabMath.round(-0.004) == 0)
    }

    @Test func summarizesAWindowOfSamples() throws {
        let samples = [
            LabFixture.sample(0, mb: 100, available: 3_000, battery: 90),
            LabFixture.sample(10, mb: 400, available: 2_500, battery: 90),
            LabFixture.sample(20, mb: 1_200, available: 1_000, thermal: "fair", battery: 89),
            LabFixture.sample(30, mb: 800, available: 1_600, thermal: "serious", battery: 88),
            LabFixture.sample(40, mb: nil, available: nil, thermal: "fair", battery: nil),
            LabFixture.sample(90, mb: 5_000, available: 10),
        ]
        let summary = try #require(ResourceSummary(samples: samples, from: 5, to: 45))
        #expect(summary.samples == 4)
        #expect(summary.seconds == 40)
        #expect(summary.peakFootprintMB == 1_200)
        #expect(summary.peakFootprintT == 20)
        #expect(summary.minAvailableMB == 1_000)
        #expect(summary.thermalChanges == [
            ThermalChange(t: 10, state: "nominal"), ThermalChange(t: 20, state: "fair"),
            ThermalChange(t: 30, state: "serious"), ThermalChange(t: 40, state: "fair"),
        ])
        #expect(summary.thermalSeconds == ["nominal": 10, "fair": 15, "serious": 10])
        #expect(summary.maxThermal == "serious")
        #expect(summary.batteryStartPercent == 90)
        #expect(summary.batteryEndPercent == 88)
        #expect(summary.batteryDeltaPercent == -2)
    }

    @Test func anEmptyWindowHasNoSummary() {
        #expect(ResourceSummary(samples: [LabFixture.sample(50)], from: 0, to: 10) == nil)
        #expect(ResourceSummary(samples: [], from: 0, to: 10) == nil)
    }

    @Test func anUnknownThermalStateRanksBelowNominal() throws {
        let samples = [LabFixture.sample(0, thermal: "unknown(9)"), LabFixture.sample(1, thermal: "nominal")]
        #expect(try #require(ResourceSummary(samples: samples, from: 0, to: 2)).maxThermal == "nominal")
    }

    @Test func scaleErrorAgainstTheRuler() throws {
        let long = try #require(ScaleCheck(rulerMM: 250, modelMM: 248.2))
        #expect(long.errorMM == -1.8)
        #expect(long.errorPercent == -0.72)
        #expect(long.withinOnePercent)
        #expect(long.withinTwoMM)

        let short = try #require(ScaleCheck(rulerMM: 100, modelMM: 103))
        #expect(short.errorMM == 3)
        #expect(short.errorPercent == 3)
        #expect(!short.withinOnePercent)
        #expect(!short.withinTwoMM)

        #expect(ScaleCheck(rulerMM: 0, modelMM: 10) == nil)
        #expect(ScaleCheck(rulerMM: -5, modelMM: 10) == nil)
        #expect(ScaleCheck(rulerMM: .nan, modelMM: 10) == nil)
        #expect(ScaleCheck(rulerMM: 10, modelMM: .infinity) == nil)
    }

    @Test func readsARulerEntry() {
        #expect(LabMath.millimetres(from: "123") == 123)
        #expect(LabMath.millimetres(from: " 123,5 ") == 123.5)
        #expect(LabMath.millimetres(from: "98.25") == 98.25)
        #expect(LabMath.millimetres(from: "") == nil)
        #expect(LabMath.millimetres(from: "0") == nil)
        #expect(LabMath.millimetres(from: "-4") == nil)
        #expect(LabMath.millimetres(from: "12 cm") == nil)
    }

    @Test func formatsDurationsAndSizes() {
        #expect(LabMath.clock(0) == "0:00")
        #expect(LabMath.clock(65.4) == "1:05")
        #expect(LabMath.clock(720) == "12:00")
        #expect(LabMath.clock(3_723) == "1:02:03")
        #expect(LabMath.clock(-3) == "0:00")
        #expect(LabMath.clock(.infinity) == "–")
        #expect(LabMath.megabytes(12_345_678) == "12.3 MB")
    }
}
