import Foundation

/// Writes a plan as DXF for CAD: AutoCAD R12 (AC1009) text, which every CAD and laser-cutter tool
/// reads. One drawing unit is one millimetre (for a model whose size isn't set: a thousandth of the
/// model's own unit, which measures nothing); the origin is the sheet's bottom-left corner.
///
/// Layers: `SECTION` (where the cut meets the model), `OUTLINE` (the silhouette), `DIMENSIONS` (the
/// overall width and height: plain lines and text, so they look the same everywhere).
public enum DXFWriter {
    /// `isMetric` false: the model's size was never set. The lines are the same, the numbers go, and
    /// a note takes their place.
    public static func write(_ plan: ModelPlan, isMetric: Bool = true) -> Data {
        var dxf = Builder()
        dxf.comment(isMetric ? "Lidarka plan, 1 unit = 1 mm" : "Lidarka plan, size not set, units are arbitrary")
        let width = plan.width * 1_000, height = plan.height * 1_000
        let text = max(max(width, height) * 0.02, 0.5)
        let gap = text * 3

        dxf.section("HEADER") { dxf in
            dxf.pair(9, "$ACADVER")
            dxf.pair(1, "AC1009")
            dxf.pair(9, "$EXTMIN")
            dxf.point(-gap, -gap)
            dxf.pair(9, "$EXTMAX")
            dxf.point(width + gap, height + gap)
        }
        dxf.section("TABLES") { dxf in
            dxf.pair(0, "TABLE")
            dxf.pair(2, "LTYPE")
            dxf.pair(70, "1")
            dxf.pair(0, "LTYPE")
            dxf.pair(2, "CONTINUOUS")
            dxf.pair(70, "0")
            dxf.pair(3, "Solid line")
            dxf.pair(72, "65")
            dxf.pair(73, "0")
            dxf.pair(40, "0.0")
            dxf.pair(0, "ENDTAB")
            dxf.pair(0, "TABLE")
            dxf.pair(2, "LAYER")
            dxf.pair(70, "\(Layer.allCases.count)")
            for layer in Layer.allCases {
                dxf.pair(0, "LAYER")
                dxf.pair(2, layer.rawValue)
                dxf.pair(70, "0")
                dxf.pair(62, "\(layer.colour)")
                dxf.pair(6, "CONTINUOUS")
            }
            dxf.pair(0, "ENDTAB")
        }
        dxf.section("ENTITIES") { dxf in
            for line in plan.section { dxf.polyline(line, layer: .section) }
            for line in plan.outline { dxf.polyline(line, layer: .outline) }

            guard isMetric else {
                dxf.text("SIZE NOT SET", at: SIMD2(0, height + text), height: text, angle: 0)
                return
            }
            // The width above, the height on the right (S14).
            let y = height + gap, x = width + gap, tick = text / 2
            dxf.line(SIMD2(0, y), SIMD2(width, y))
            dxf.line(SIMD2(0, y - tick), SIMD2(0, y + tick))
            dxf.line(SIMD2(width, y - tick), SIMD2(width, y + tick))
            dxf.text(number(width), at: SIMD2(width / 2, y + tick), height: text, angle: 0)
            dxf.line(SIMD2(x, 0), SIMD2(x, height))
            dxf.line(SIMD2(x - tick, 0), SIMD2(x + tick, 0))
            dxf.line(SIMD2(x - tick, height), SIMD2(x + tick, height))
            dxf.text(number(height), at: SIMD2(x + tick + text, height / 2), height: text, angle: 90)
        }
        dxf.pair(0, "EOF")
        return Data(dxf.lines.joined(separator: "\r\n").utf8) + Data("\r\n".utf8)
    }

    enum Layer: String, CaseIterable {
        case section = "SECTION"
        case outline = "OUTLINE"
        case dimensions = "DIMENSIONS"

        /// AutoCAD colour index: 7 is black or white by background, 8 grey, 5 blue.
        var colour: Int {
            switch self {
            case .section: 7
            case .outline: 8
            case .dimensions: 5
            }
        }
    }

    /// Millimetres with at most two decimals, always with a point.
    static func number(_ value: Double) -> String {
        let hundredths = (value * 100).rounded()
        guard hundredths.isFinite, abs(hundredths) < 1e15 else { return "0" }
        let whole = Int64(hundredths)
        let magnitude = whole.magnitude
        var text = (whole < 0 ? "-" : "") + String(magnitude / 100)
        let rest = magnitude % 100
        if rest > 0 {
            text += rest % 10 == 0 ? ".\(rest / 10)" : (rest < 10 ? ".0\(rest)" : ".\(rest)")
        }
        return text
    }

    private struct Builder {
        var lines: [String] = []

        mutating func pair(_ code: Int, _ value: String) {
            lines.append(String(code))
            lines.append(value)
        }

        mutating func comment(_ text: String) { pair(999, text) }

        mutating func point(_ x: Double, _ y: Double) {
            pair(10, DXFWriter.number(x))
            pair(20, DXFWriter.number(y))
            pair(30, "0")
        }

        mutating func section(_ name: String, _ body: (inout Builder) -> Void) {
            pair(0, "SECTION")
            pair(2, name)
            body(&self)
            pair(0, "ENDSEC")
        }

        mutating func polyline(_ line: PlanLine, layer: Layer) {
            guard line.points.count > 1 else { return }
            pair(0, "POLYLINE")
            pair(8, layer.rawValue)
            pair(66, "1")
            point(0, 0)
            pair(70, line.isClosed ? "1" : "0")
            for vertex in line.points {
                pair(0, "VERTEX")
                pair(8, layer.rawValue)
                point(vertex.x * 1_000, vertex.y * 1_000)
            }
            pair(0, "SEQEND")
            pair(8, layer.rawValue)
        }

        mutating func line(_ a: SIMD2<Double>, _ b: SIMD2<Double>) {
            pair(0, "LINE")
            pair(8, Layer.dimensions.rawValue)
            point(a.x, a.y)
            pair(11, DXFWriter.number(b.x))
            pair(21, DXFWriter.number(b.y))
            pair(31, "0")
        }

        /// Centred on `at` (its baseline).
        mutating func text(_ text: String, at: SIMD2<Double>, height: Double, angle: Int) {
            pair(0, "TEXT")
            pair(8, Layer.dimensions.rawValue)
            point(at.x, at.y)
            pair(40, DXFWriter.number(height))
            pair(1, text)
            pair(50, "\(angle)")
            pair(72, "1")
            pair(11, DXFWriter.number(at.x))
            pair(21, DXFWriter.number(at.y))
            pair(31, "0")
        }
    }
}
