import Foundation
import MeshCore

/// A cleanup's masks side by side, for the developer (`lidarka-cleanup --lab-run`, spike S-AI-2).
/// One tile per keyframe at the mask's size, in its own (sensor) orientation:
///
/// - the mesh's depth in grey (near is light), black where the mesh is not;
/// - instances in colour, the label the keyframe voted with brighter; people in red;
/// - the focus as a yellow cross and its search radius dotted (a square on the edge when it falls
///   outside the picture); the final target (consensus, tap) as a cyan cross;
/// - a green border for a keyframe that voted, red for one skipped, grey for one without an instance;
/// - its index and, when skipped, the reason's letter (`SkipReason.code`) in the top left corner.
public enum ObjectCleanupContactSheet {
    public static let gap = 4

    public static func render(
        views: [ObjectCleanupView], diagnoses: [ObjectCleanup.ViewDiagnosis], mesh: TriangleMesh?,
        options: ObjectCleanup.Options = .init(), columns: Int = 8
    ) -> RGBAImage {
        guard let first = views.first else { return RGBAImage(width: 1, height: 1, fill: SIMD3(24, 24, 28)) }
        let tileWidth = first.mask.width, tileHeight = first.mask.height
        let columns = max(1, min(columns, views.count))
        let rows = (views.count + columns - 1) / columns
        var sheet = RGBAImage(
            width: gap + columns * (tileWidth + gap), height: gap + rows * (tileHeight + gap), fill: SIMD3(24, 24, 28))
        for (index, view) in views.enumerated() {
            let diagnosis = index < diagnoses.count ? diagnoses[index] : ObjectCleanup.ViewDiagnosis()
            let origin = SIMD2(gap + (index % columns) * (tileWidth + gap), gap + (index / columns) * (tileHeight + gap))
            let mask = view.mask.resampled(toWidth: tileWidth, height: tileHeight)
            let intrinsics = view.intrinsics.scaled(toWidth: tileWidth, height: tileHeight)
            let raster = mesh.map { MeshRasterizer.render($0, cameraToWorld: view.cameraToWorld, intrinsics: intrinsics) }
            drawTile(into: &sheet, at: origin, mask: mask, raster: raster, label: diagnosis.label)

            var canvas = Canvas(image: consume sheet, origin: origin, width: tileWidth, height: tileHeight)
            if let target = diagnosis.targetPixel {
                canvas.cross(at: target, size: 4, colour: SIMD3(0, 220, 255))
            }
            if let focus = diagnosis.focusPixel {
                let radius = options.focusSearchPixels(width: tileWidth, height: tileHeight)
                canvas.dottedCircle(at: focus, radius: radius, colour: SIMD3(255, 230, 0))
                if canvas.contains(focus) {
                    canvas.cross(at: focus, size: 6, colour: SIMD3(255, 230, 0))
                } else {
                    canvas.edgeMark(toward: focus, colour: SIMD3(255, 230, 0))
                }
            }
            let border: SIMD3<UInt8> = diagnosis.instances == 0 ? SIMD3(90, 90, 90)
                : diagnosis.skip == nil ? SIMD3(60, 200, 90) : SIMD3(220, 60, 60)
            canvas.border(colour: border, thickness: 2)
            canvas.text("\(index)" + (diagnosis.skip.map { String($0.code) } ?? ""), at: SIMD2(3, 3))
            sheet = canvas.image
        }
        return sheet
    }

    /// The instance colours, label 1… cycling (Okabe–Ito, readable for colour-blind eyes).
    static let palette: [SIMD3<Float>] = [
        SIMD3(230, 159, 0), SIMD3(86, 180, 233), SIMD3(0, 158, 115), SIMD3(240, 228, 66),
        SIMD3(0, 114, 178), SIMD3(213, 94, 0), SIMD3(204, 121, 167), SIMD3(170, 170, 255),
    ]

    static func drawTile(into sheet: inout RGBAImage, at origin: SIMD2<Int>, mask: ObjectMask, raster: MeshRaster?, label: UInt8) {
        var near = Float.infinity, far: Float = 0
        if let raster {
            for value in raster.depth where value > 0 {
                near = min(near, value)
                far = max(far, value)
            }
        }
        let span = max(far - near, 1e-3)
        for y in 0..<mask.height {
            for x in 0..<mask.width {
                let index = y * mask.width + x
                var colour = SIMD3<Float>(repeating: 0)
                if let raster, raster.depth[index] > 0 {
                    colour = SIMD3(repeating: 200 - 150 * (raster.depth[index] - near) / span)
                }
                let instance = mask.instances[index]
                if instance != 0 {
                    let alpha: Float = instance == label ? 0.8 : 0.45
                    colour = colour * (1 - alpha) + palette[Int(instance - 1) % palette.count] * alpha
                }
                if let people = mask.people, people[index] >= 128 {
                    colour = colour * 0.5 + SIMD3(220, 40, 40) * 0.5
                }
                let clamped = pointwiseMin(pointwiseMax(colour, .zero), SIMD3(repeating: 255))
                sheet.setTexel(origin.x + x, origin.y + y, SIMD3(UInt8(clamped.x), UInt8(clamped.y), UInt8(clamped.z)))
            }
        }
    }

    /// Drawing inside one tile (clipped to it).
    struct Canvas {
        var image: RGBAImage
        let origin: SIMD2<Int>
        let width: Int
        let height: Int

        func contains(_ p: SIMD2<Float>) -> Bool {
            p.x >= -0.5 && p.y >= -0.5 && p.x < Float(width) - 0.5 && p.y < Float(height) - 0.5
        }

        mutating func set(_ x: Int, _ y: Int, _ colour: SIMD3<UInt8>) {
            guard x >= 0, y >= 0, x < width, y < height else { return }
            image.setTexel(origin.x + x, origin.y + y, colour)
        }

        /// A point far outside (or not finite) as a bounded pixel.
        static func pixel(_ p: SIMD2<Float>) -> SIMD2<Int> {
            let x = p.x.isFinite ? min(max(p.x, -1e6), 1e6) : 0
            let y = p.y.isFinite ? min(max(p.y, -1e6), 1e6) : 0
            return nearestPixel(SIMD2(x, y))
        }

        mutating func cross(at p: SIMD2<Float>, size: Int, colour: SIMD3<UInt8>) {
            let c = Self.pixel(p)
            for d in -size...size {
                for w in 0...1 {
                    set(c.x + d, c.y + w, colour)
                    set(c.x + w, c.y + d, colour)
                }
            }
        }

        mutating func dottedCircle(at p: SIMD2<Float>, radius: Float, colour: SIMD3<UInt8>) {
            guard p.x.isFinite, p.y.isFinite, radius > 0, abs(p.x) < 1e5, abs(p.y) < 1e5 else { return }
            let steps = max(16, Int(radius * 2 * .pi / 3))
            for i in 0..<steps where i % 2 == 0 {
                let angle = Float(i) / Float(steps) * 2 * .pi
                let q = nearestPixel(SIMD2(p.x + radius * cosf(angle), p.y + radius * sinf(angle)))
                set(q.x, q.y, colour)
            }
        }

        /// A 5 × 5 square on the tile's edge, where the line from its centre to `p` leaves it.
        mutating func edgeMark(toward p: SIMD2<Float>, colour: SIMD3<UInt8>) {
            let centre = SIMD2(Float(width - 1) / 2, Float(height - 1) / 2)
            var direction = SIMD2(p.x.isFinite ? p.x : centre.x, p.y.isFinite ? p.y : centre.y) - centre
            let scale = max(abs(direction.x) / max(centre.x - 3, 1), abs(direction.y) / max(centre.y - 3, 1))
            if scale > 0 { direction /= scale }
            let c = nearestPixel(centre + direction)
            for dy in -2...2 {
                for dx in -2...2 { set(c.x + dx, c.y + dy, colour) }
            }
        }

        mutating func border(colour: SIMD3<UInt8>, thickness: Int) {
            for t in 0..<thickness {
                for x in 0..<width {
                    set(x, t, colour)
                    set(x, height - 1 - t, colour)
                }
                for y in 0..<height {
                    set(t, y, colour)
                    set(width - 1 - t, y, colour)
                }
            }
        }

        /// Digits and the reason letters, 3 × 5 glyphs at twice the size, white on black.
        mutating func text(_ string: String, at position: SIMD2<Int>) {
            let glyphs = string.compactMap { Self.glyphs[$0] }
            guard !glyphs.isEmpty else { return }
            let scale = 2, advance = 4 * scale
            for y in (position.y - 1)..<(position.y + 5 * scale + 1) {
                for x in (position.x - 1)..<(position.x + glyphs.count * advance) { set(x, y, .zero) }
            }
            for (i, rows) in glyphs.enumerated() {
                for (row, bits) in rows.enumerated() {
                    for column in 0..<3 where bits & (0b100 >> column) != 0 {
                        for sy in 0..<scale {
                            for sx in 0..<scale {
                                set(position.x + i * advance + column * scale + sx, position.y + row * scale + sy, SIMD3(255, 255, 255))
                            }
                        }
                    }
                }
            }
        }

        static let glyphs: [Character: [UInt8]] = [
            "0": [0b111, 0b101, 0b101, 0b101, 0b111], "1": [0b010, 0b110, 0b010, 0b010, 0b111],
            "2": [0b111, 0b001, 0b111, 0b100, 0b111], "3": [0b111, 0b001, 0b111, 0b001, 0b111],
            "4": [0b101, 0b101, 0b111, 0b001, 0b001], "5": [0b111, 0b100, 0b111, 0b001, 0b111],
            "6": [0b111, 0b100, 0b111, 0b101, 0b111], "7": [0b111, 0b001, 0b001, 0b001, 0b001],
            "8": [0b111, 0b101, 0b111, 0b101, 0b111], "9": [0b111, 0b101, 0b111, 0b001, 0b111],
            "N": [0b110, 0b101, 0b101, 0b101, 0b101], "B": [0b110, 0b101, 0b110, 0b101, 0b110],
            "X": [0b101, 0b101, 0b010, 0b101, 0b101], "F": [0b111, 0b100, 0b110, 0b100, 0b100],
            "U": [0b101, 0b101, 0b101, 0b101, 0b111], "L": [0b100, 0b100, 0b100, 0b100, 0b111],
        ]
    }
}
