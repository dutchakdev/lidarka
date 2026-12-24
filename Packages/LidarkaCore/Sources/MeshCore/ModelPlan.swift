import Foundation

/// Which way a plan looks at the model.
public enum PlanSide: String, CaseIterable, Sendable, Codable {
    /// From above, the model's front at the bottom of the sheet.
    case top
    case front
    /// From the model's right.
    case side

    /// The sheet's axes in the model's space: `right` and `up` on paper, `towards` the viewer.
    var axes: (right: SIMD3<Float>, up: SIMD3<Float>, towards: SIMD3<Float>) {
        switch self {
        case .top: (SIMD3(1, 0, 0), SIMD3(0, 0, -1), SIMD3(0, 1, 0))
        case .front: (SIMD3(1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, 0, 1))
        case .side: (SIMD3(0, 0, -1), SIMD3(0, 1, 0), SIMD3(1, 0, 0))
        }
    }
}

/// A drawing of a model from one side (S14's «План», for any mesh): the orthographic picture of what
/// lies behind the cut, its outline, the line where the cut meets the model, and the overall size.
/// Meters; the sheet's origin is the bottom-left corner of what is drawn.
public struct ModelPlan: Equatable, Sendable {
    public var side: PlanSide
    /// Overall size of what is drawn, meters.
    public var width: Double
    public var height: Double
    /// Where the model is cut (longest line first); empty without a cut.
    public var section: [PlanLine]
    /// The silhouette.
    public var outline: [PlanLine]
    /// Transparent where there is no model; `width` × `height` edge to edge.
    public var image: RGBAImage

    /// The cut line that goes round a room: closed, empty inside (the walls' inner faces, not a
    /// cabinet's or a car's sides), with at least half of the drawing in it. nil when the cut line has
    /// gaps (a doorway, a part not scanned) or goes round something solid: then there is no area to state.
    public var room: PlanLine? {
        section.filter { $0.enclosesSpace && $0.area >= width * height / 2 }.max { $0.area < $1.area }
    }
}

/// Makes `ModelPlan`s. Turns the model so its walls run along the sheet first (once, in `init`), then
/// draws any side at any cut.
public struct PlanMaker: Sendable {
    /// A level cut through a storey, meters above the floor: over tables and sills, through doors and
    /// windows, as architects draw it.
    public static let storeyCut: Float = 1.2

    public let mesh: TriangleMesh
    /// How far the model was turned about the vertical, radians.
    public let yaw: Float
    public let bounds: BoundingBox

    /// nil for a mesh without triangles or without any size.
    public init?(_ source: TriangleMesh) {
        guard source.triangleCount > 0 else { return nil }
        // Vertices no triangle uses would stretch the sheet.
        let compact = source.compacted()
        // Under a millimetre over a metre, it is straight already.
        let heading = Self.wallYaw(of: compact)
        yaw = abs(heading) > 1e-3 ? heading : 0
        mesh = yaw != 0 ? compact.rotated(by: Rotation(axis: SIMD3(0, 1, 0), angle: -yaw), about: .zero) : compact
        guard let bounds = mesh.bounds, bounds.size.max() > 1e-5 else { return nil }
        self.bounds = bounds
    }

    /// The model's depth along the view, meters: a cut runs from 0 (the far end; the floor in a top
    /// view) to this.
    public func depth(_ side: PlanSide) -> Float {
        switch side {
        case .top: bounds.size.y
        case .front: bounds.size.z
        case .side: bounds.size.x
        }
    }

    /// The cut to start with, as a depth from the far end: a storey is cut at 1.2 m from above;
    /// anything lower than 2 m, and every elevation, is drawn whole (nil). `isMetric` false: the
    /// model's meters mean nothing, so nothing is taken for a storey.
    public func suggestedCut(_ side: PlanSide, isMetric: Bool = true) -> Float? {
        side == .top && isMetric && (2...6).contains(bounds.size.y) ? Self.storeyCut : nil
    }

    /// The direction the model's walls run in, −45°…45° from the axes: the area-weighted mean over
    /// upright faces of their heading, where headings a quarter turn apart count as one. 0 when they
    /// favour none (a vase).
    static func wallYaw(of mesh: TriangleMesh) -> Float {
        var x = 0.0, y = 0.0, total = 0.0
        for index in 0..<mesh.triangleCount {
            let (a, b, c) = mesh.triangle(index)
            let normal = vectorCross(b - a, c - a)
            let area = vectorLength(normal)
            guard area > 0, area.isFinite, abs(normal.y) < 0.3 * area else { continue }
            let heading = Double(atan2(normal.x, normal.z)) * 4
            x += Double(area) * cos(heading)
            y += Double(area) * sin(heading)
            total += Double(area)
        }
        guard total > 0, (x * x + y * y).squareRoot() / total > 0.35 else { return 0 }
        return Float(atan2(y, x) / 4)
    }

    /// Draws one side. `cut` is a depth from the far end (`depth(_:)`), nil draws the whole model.
    /// `texture` is the decoded base-colour texture; without it (or UVs) the picture is shaded grey.
    /// The picture's longer side has `pixels` pixels. nil when the cut leaves nothing.
    public func plan(_ side: PlanSide, cut: Float? = nil, texture: RGBAImage? = nil, pixels: Int = 1_600) -> ModelPlan? {
        let axes = side.axes
        let project = { (p: SIMD3<Float>) in
            SIMD3(vectorDot(p, axes.right), vectorDot(p, axes.up), vectorDot(p, axes.towards))
        }
        let points = mesh.positions.map(project)
        guard let box = BoundingBox(enclosing: points) else { return nil }
        // Drawn whole: the cut plane sits in front of everything.
        let level = cut.map { box.min.z + $0 }
        let limit = level ?? .infinity

        // The sheet holds what is behind the cut, not the whole model.
        guard let sheet = Self.sheet(points, indices: mesh.indices, limit: limit) else { return nil }
        let width = Double(sheet.max.x - sheet.min.x), height = Double(sheet.max.y - sheet.min.y)
        let longest = max(width, height)
        guard longest > 1e-6 else { return nil }
        let scale = Double(max(pixels, 16)) / longest
        // A hundredth of a pixel over is rounding, not another (empty) row.
        let columns = max(1, Int((width * scale - 0.01).rounded(.up))), rows = max(1, Int((height * scale - 0.01).rounded(.up)))

        let image = OrthoRasterizer.draw(
            points, mesh: mesh, texture: texture, origin: sheet.min, scale: Float(scale), columns: columns, rows: rows,
            limit: limit)
        let pixel = 1 / scale
        // A pixel and a half: the staircase of the outline goes, corners stay.
        let outline = PixelOutline.lines(of: image, minimumPixels: max(24, columns * rows / 20_000))
            .map { line in
                PlanLine(points: line.map { SIMD2($0.x * pixel, height - $0.y * pixel) }, isClosed: true)
                    .simplified(tolerance: 1.5 * pixel)
            }
        let section = level.map { level in
            CutLine.weld(
                Self.section(points, indices: mesh.indices, level: level, origin: SIMD2(sheet.min.x, sheet.min.y)),
                tolerance: longest * 0.001)
                .map(\.planLine)
                .filter { $0.length > longest * 0.01 }
                .map { $0.simplified(tolerance: longest * 0.001) }
                .sorted { $0.length > $1.length }
        }
        return ModelPlan(
            side: side, width: width, height: height, section: section ?? [], outline: outline, image: image)
    }

    /// The extent on the sheet of the triangles' parts behind `limit`.
    private static func sheet(_ points: [SIMD3<Float>], indices: [UInt32], limit: Float) -> (min: SIMD2<Float>, max: SIMD2<Float>)? {
        var low = SIMD2<Float>(repeating: .infinity), high = SIMD2<Float>(repeating: -.infinity)
        func include(_ p: SIMD2<Float>) {
            low = SIMD2(Swift.min(low.x, p.x), Swift.min(low.y, p.y))
            high = SIMD2(Swift.max(high.x, p.x), Swift.max(high.y, p.y))
        }
        for base in stride(from: 0, to: indices.count, by: 3) {
            for corner in 0..<3 {
                let a = points[Int(indices[base + corner])], b = points[Int(indices[base + (corner + 1) % 3])]
                if a.z <= limit { include(SIMD2(a.x, a.y)) }
                if (a.z <= limit) != (b.z <= limit) {
                    let t = (limit - a.z) / (b.z - a.z)
                    include(SIMD2(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t))
                }
            }
        }
        return low.x <= high.x && low.y <= high.y ? (low, high) : nil
    }

    /// Where the plane `z == level` meets the triangles, joined into lines.
    private static func section(
        _ points: [SIMD3<Float>], indices: [UInt32], level: Float, origin: SIMD2<Float>
    ) -> [CutLine] {
        /// An edge's crossing always starts from the same end, so the triangles on both sides of the
        /// edge (and the copies of it a UV seam makes) give the same bits, and the ends join exactly.
        func crossing(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD2<Float> {
            let ordered = (a.z, a.x, a.y) < (b.z, b.x, b.y)
            let (from, to) = ordered ? (a, b) : (b, a)
            let t = (level - from.z) / (to.z - from.z)
            let p = SIMD2(from.x + (to.x - from.x) * t, from.y + (to.y - from.y) * t) - origin
            return p + SIMD2<Float>.zero  // −0 → +0
        }
        var ends: [(SIMD2<Float>, SIMD2<Float>)] = []
        for base in stride(from: 0, to: indices.count, by: 3) {
            let corners = (0..<3).map { points[Int(indices[base + $0])] }
            var found: [SIMD2<Float>] = []
            for corner in 0..<3 {
                let a = corners[corner], b = corners[(corner + 1) % 3]
                if (a.z > level) != (b.z > level) { found.append(crossing(a, b)) }
            }
            guard found.count == 2, found[0] != found[1] else { continue }
            // The side the triangle faces, the space in front of the surface, goes on the left.
            let normal = vectorCross(corners[1] - corners[0], corners[2] - corners[0])
            let along = found[1] - found[0]
            let isLeft = along.x * normal.y - along.y * normal.x >= 0
            ends.append(isLeft ? (found[0], found[1]) : (found[1], found[0]))
        }
        return LineChain.join(ends).map { line in
            CutLine(
                points: line.keys.map { SIMD2(Double($0.x), Double($0.y)) }, isClosed: line.isClosed, along: line.along)
        }
    }
}

/// Draws triangles straight on (no perspective) with a depth buffer: what an architect's plan or a
/// facade's orthophoto shows.
enum OrthoRasterizer {
    /// `points` are sheet x, sheet y (up) and depth (towards the viewer). Fragments nearer than
    /// `limit` are cut away; both sides of a face show. Row 0 is the top of the sheet.
    static func draw(
        _ points: [SIMD3<Float>], mesh: TriangleMesh, texture: RGBAImage?, origin: SIMD2<Float>, scale: Float,
        columns: Int, rows: Int, limit: Float
    ) -> RGBAImage {
        var pixels = [UInt8](repeating: 0, count: columns * rows * 4)
        var depth = [Float](repeating: -.infinity, count: columns * rows)
        let uvs = texture == nil ? nil : mesh.uvs
        let indices = mesh.indices
        let near = min(limit, points.lazy.map(\.z).max() ?? 0), far = points.lazy.map(\.z).min() ?? 0
        let range = max(near - far, 1e-6)
        // A surface lying in the cut plane itself (a cabinet as tall as the cut) stays whole: rounding
        // would speckle it.
        let limit = limit + range * 1e-5

        for base in stride(from: 0, to: indices.count, by: 3) {
            let ia = Int(indices[base]), ib = Int(indices[base + 1]), ic = Int(indices[base + 2])
            let place = { (p: SIMD3<Float>) in
                SIMD3((p.x - origin.x) * scale, Float(rows) - (p.y - origin.y) * scale, p.z)
            }
            let a = place(points[ia]), b = place(points[ib]), c = place(points[ic])
            let area = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
            guard abs(area) > 1e-9, area.isFinite else { continue }
            // Pixel centres inside the triangle's box.
            let left = max(0, Int((min(a.x, b.x, c.x) - 0.5).rounded(.up)))
            let right = min(columns - 1, Int((max(a.x, b.x, c.x) - 0.5).rounded(.down)))
            let top = max(0, Int((min(a.y, b.y, c.y) - 0.5).rounded(.up)))
            let bottom = min(rows - 1, Int((max(a.y, b.y, c.y) - 0.5).rounded(.down)))
            guard left <= right, top <= bottom else { continue }

            // A model without a texture is flat-shaded: brighter the more it faces the viewer, and the
            // nearer it is (a table stands out from the floor under it).
            let normal = vectorCross(points[ib] - points[ia], points[ic] - points[ia])
            let facing = abs(normal.z) / max(vectorLength(normal), 1e-20)
            let facingGrey = 110 + 120 * facing

            for y in top...bottom {
                let py = Float(y) + 0.5
                for x in left...right {
                    let px = Float(x) + 0.5
                    let wa = ((b.x - px) * (c.y - py) - (b.y - py) * (c.x - px)) / area
                    let wb = ((c.x - px) * (a.y - py) - (c.y - py) * (a.x - px)) / area
                    let wc = 1 - wa - wb
                    guard wa >= -1e-5, wb >= -1e-5, wc >= -1e-5 else { continue }
                    let z = wa * a.z + wb * b.z + wc * c.z
                    let index = y * columns + x
                    guard z <= limit, z > depth[index] else { continue }
                    depth[index] = z
                    if let texture, let uvs {
                        let colour = texture.color(atUV: uvs[ia] * wa + uvs[ib] * wb + uvs[ic] * wc)
                        pixels[index * 4] = colour.x
                        pixels[index * 4 + 1] = colour.y
                        pixels[index * 4 + 2] = colour.z
                    } else {
                        let nearness = min(max((z - far) / range, 0), 1)
                        let grey = UInt8(min(max(facingGrey * (0.6 + 0.4 * nearness), 0), 255))
                        pixels[index * 4] = grey
                        pixels[index * 4 + 1] = grey
                        pixels[index * 4 + 2] = grey
                    }
                    pixels[index * 4 + 3] = 255
                }
            }
        }
        // `columns` and `rows` are positive and `pixels` was made to their size.
        return RGBAImage(width: columns, height: rows, pixels: pixels)!
    }
}

/// The boundary of a picture's opaque pixels, along the pixels' edges.
enum PixelOutline {
    /// Closed loops in pixel units (y down, from the top-left corner), corners only; shapes and holes
    /// of fewer than `minimumPixels` pixels are left out. Pixels that touch by a corner are apart.
    ///
    /// Each loop is followed with the opaque side on the right and let go at once when it is too
    /// small: a noisy scan has a hundred thousand of those.
    static func lines(of image: RGBAImage, minimumPixels: Int) -> [[SIMD2<Double>]] {
        let width = image.width, height = image.height
        func isOpaque(_ x: Int, _ y: Int) -> Bool {
            x >= 0 && y >= 0 && x < width && y < height && image.pixels[(y * width + x) * 4 + 3] > 0
        }
        // Every loop has a pixel's upper edge in it, so only those are marked.
        var isDone = [Bool](repeating: false, count: width * height)
        var lines: [[SIMD2<Double>]] = []
        var corners: [SIMD2<Int>] = []
        // Right, down, left, up.
        let steps: [SIMD2<Int>] = [SIMD2(1, 0), SIMD2(0, 1), SIMD2(-1, 0), SIMD2(0, -1)]
        // The pixels ahead of a corner, on the right and on the left of the way.
        let aheadRight: [SIMD2<Int>] = [SIMD2(0, 0), SIMD2(-1, 0), SIMD2(-1, -1), SIMD2(0, -1)]
        let aheadLeft: [SIMD2<Int>] = [SIMD2(0, -1), SIMD2(0, 0), SIMD2(-1, 0), SIMD2(-1, -1)]
        for y in 0..<height {
            for x in 0..<width where !isDone[y * width + x] && isOpaque(x, y) && !isOpaque(x, y - 1) {
                corners.removeAll(keepingCapacity: true)
                let start = SIMD2(x, y)
                var place = start, direction = 0
                repeat {
                    if direction == 0 { isDone[place.y * width + place.x] = true }
                    place = place &+ steps[direction]
                    let right = place &+ aheadRight[direction], left = place &+ aheadLeft[direction]
                    if !isOpaque(right.x, right.y) {
                        corners.append(place)
                        direction = (direction + 1) % 4
                    } else if isOpaque(left.x, left.y) {
                        corners.append(place)
                        direction = (direction + 3) % 4
                    }
                } while place != start || direction != 0
                let line = corners.map { SIMD2(Double($0.x), Double($0.y)) }
                if PlanLine(points: line, isClosed: true).area >= Double(minimumPixels) { lines.append(line) }
            }
        }
        return lines
    }
}
