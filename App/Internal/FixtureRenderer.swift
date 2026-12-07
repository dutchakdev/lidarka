#if DEBUG || LIDARKA_INTERNAL
import Foundation
import MeshCore

/// The objects of the screenshot fixture (`FixtureLibrary`), made in code like `DemoModel`: the
/// model the viewer opens and the picture on the card, the same bytes on every run. Meters, Y up,
/// standing on y = 0. The vase is `DemoModel.vase()` itself.
enum FixtureObject: String, CaseIterable, Sendable {
    case pawn, vase, lamp, room, bowl, mug, gardenTable, candlestick

    /// The model file's mesh: the parts in one mesh (one material, as the app's models have).
    func modelMesh() throws -> TriangleMesh {
        if self == .vase { return DemoModel.vase() }
        return try FixturePart.merged(parts(), name: rawValue)
    }

    /// How the card shows it. The scan still processing is drawn as dots, like the design's
    /// «Обробляється» card (sheet 3).
    var style: FixtureRenderer.Style { self == .pawn ? .dots : .shaded }

    var view: FixtureRenderer.View {
        switch self {
        case .pawn: FixtureRenderer.View(yaw: 25, pitch: 12, height: 0.56, width: 0.6)
        case .vase: FixtureRenderer.View(yaw: 0, pitch: 10, height: 0.58, width: 0.6)
        case .lamp: FixtureRenderer.View(yaw: -28, pitch: 14, height: 0.56, width: 0.66)
        // A Quick LiDAR mesh of the room from above a corner, not a plan: 1.0 has no room mode.
        case .room: FixtureRenderer.View(yaw: -35, pitch: 62, height: 0.6, width: 0.78, shadow: false)
        case .bowl: FixtureRenderer.View(yaw: 0, pitch: 30, height: 0.5, width: 0.64)
        case .mug: FixtureRenderer.View(yaw: -30, pitch: 16, height: 0.52, width: 0.6)
        case .gardenTable: FixtureRenderer.View(yaw: 35, pitch: 24, height: 0.5, width: 0.74)
        case .candlestick: FixtureRenderer.View(yaw: 0, pitch: 10, height: 0.6, width: 0.6)
        }
    }

    func parts() -> [FixturePart] {
        switch self {
        case .vase:
            let mesh = DemoModel.vase()
            var part = FixturePart(material: .texture(DemoModel.glaze()))
            part.positions = mesh.positions
            part.normals = mesh.normals ?? []
            part.uvs = mesh.uvs ?? []
            part.indices = mesh.indices
            return [part]
        case .pawn:
            let head = FixtureShapes.arc(center: [0, 0.0425], radius: 0.0105, from: -55, to: 90, steps: 14)
            let profile: [SIMD2<Float>] = [
                [0, 0], [0.0165, 0], [0.0165, 0.0045], [0.0148, 0.0062], [0.0128, 0.008], [0.0108, 0.011],
                [0.0085, 0.016], [0.007, 0.023], [0.0064, 0.027], [0.0108, 0.029], [0.0108, 0.031], [0.006, 0.0328],
            ] + head
            return [FixtureShapes.lathe(profile, material: .clay([0.46, 0.46, 0.47], shine: 0))]
        case .lamp:
            let black = FixturePart.Material.clay([0.16, 0.16, 0.17], shine: 0.7)
            let steel = FixturePart.Material.clay([0.55, 0.55, 0.56], shine: 0.8)
            let base = FixtureShapes.lathe(
                [[0, 0], [0.075, 0], [0.075, 0.014], [0.062, 0.024], [0, 0.026]], material: black)
            // Lower arm leaning left, upper arm reaching right, the shade looking down and right.
            let joint0: SIMD3<Float> = [0, 0.03, 0]
            let lower = FixtureShapes.cylinder(radius: 0.006, height: 0.22, material: steel)
                .rotated(z: 20).moved(by: joint0)
            let joint1 = joint0 + FixtureShapes.rotate([0, 0.22, 0], z: 20)
            let upper = FixtureShapes.cylinder(radius: 0.006, height: 0.2, material: steel)
                .rotated(z: -60).moved(by: joint1)
            let joint2 = joint1 + FixtureShapes.rotate([0, 0.2, 0], z: -60)
            let shade = FixtureShapes.lathe(
                [[0, -0.012], [0.056, -0.1], [0.06, -0.1], [0.022, 0], [0, 0]], material: black)
                .rotated(z: 37).moved(by: joint2)
            let ball = FixtureShapes.arc(center: [0, 0], radius: 0.013, from: -90, to: 90, steps: 10)
            let joints = [joint0, joint1, joint2].map {
                FixtureShapes.lathe(ball, segments: 32, material: black).moved(by: $0)
            }
            return [base, lower, upper, shade] + joints
        case .room:
            let floor = FixturePart.Material.clay([1.02, 1.02, 1], shine: 0)
            let wall = FixturePart.Material.clay([1, 1, 1], shine: 0)
            let furniture = FixturePart.Material.clay([0.6, 0.6, 0.6], shine: 0.2)
            let height: Float = 2.4, thick: Float = 0.12
            return [
                FixtureShapes.box(center: [0, 0.02, 0], size: [4.6, 0.04, 3.8], material: floor),
                FixtureShapes.box(center: [0, height / 2, -1.9], size: [4.6 + thick, height, thick], material: wall),
                FixtureShapes.box(center: [-2.3, height / 2, 0], size: [thick, height, 3.8], material: wall),
                FixtureShapes.box(center: [2.3, height / 2, -0.3], size: [thick, height, 3.2 + thick], material: wall),
                // The south wall with a door gap on the right.
                FixtureShapes.box(center: [-0.55, height / 2, 1.9], size: [3.5 + thick, height, thick], material: wall),
                FixtureShapes.box(center: [2.3, height / 2, 1.85], size: [thick, height, 0.22], material: wall),
                FixtureShapes.box(center: [-0.9, 0.42, -1.4], size: [2.1, 0.84, 0.85], material: furniture),
                FixtureShapes.box(center: [-1.95, 0.6, 0.6], size: [0.55, 1.2, 1.6], material: furniture),
                FixtureShapes.cylinder(radius: 0.48, height: 0.74, material: furniture).moved(by: [1.05, 0, 0.15]),
            ]
        case .bowl:
            let profile: [SIMD2<Float>] = [
                [0, 0], [0.036, 0], [0.036, 0.008], [0.045, 0.011], [0.06, 0.022], [0.072, 0.036], [0.079, 0.05],
                [0.082, 0.064], [0.077, 0.064], [0.074, 0.05], [0.066, 0.035], [0.052, 0.022], [0.034, 0.014], [0, 0.012],
            ]
            return [FixtureShapes.lathe(profile, material: .clay([0.86, 0.84, 0.8], shine: 0.45))]
        case .mug:
            let glaze = FixturePart.Material.clay([0.36, 0.36, 0.37], shine: 0.6)
            let body = FixtureShapes.lathe(
                [[0, 0], [0.04, 0], [0.042, 0.003], [0.042, 0.096], [0.0375, 0.096], [0.0375, 0.008], [0, 0.008]],
                material: glaze)
            let handle = FixtureShapes.tube(
                center: [0.038, 0.05, 0], radius: 0.028, from: -90, to: 90, thickness: 0.0065, material: glaze)
            return [body, handle]
        case .gardenTable:
            let wood = FixturePart.Material.clay([0.58, 0.55, 0.5], shine: 0.1)
            var parts = [FixtureShapes.box(center: [0, 0.745, 0], size: [1.8, 0.05, 0.9], material: wood)]
            for x: Float in [-0.78, 0.78] {
                for z: Float in [-0.36, 0.36] {
                    parts.append(FixtureShapes.box(center: [x, 0.36, z], size: [0.07, 0.72, 0.07], material: wood))
                }
                for z: Float in [-0.7, 0.7] {
                    parts.append(FixtureShapes.box(center: [x, 0.215, z], size: [0.06, 0.43, 0.06], material: wood))
                }
            }
            for z: Float in [-0.7, 0.7] {
                parts.append(FixtureShapes.box(center: [0, 0.452, z], size: [1.8, 0.045, 0.32], material: wood))
            }
            return parts
        case .candlestick:
            let profile: [SIMD2<Float>] = [
                [0, 0], [0.048, 0], [0.048, 0.006], [0.044, 0.01], [0.03, 0.014], [0.016, 0.02], [0.011, 0.03],
                [0.01, 0.05], [0.015, 0.058], [0.015, 0.064], [0.01, 0.072], [0.0085, 0.15], [0.013, 0.158],
                [0.013, 0.163], [0.009, 0.17], [0.012, 0.178], [0.024, 0.19], [0.024, 0.198], [0.019, 0.198],
                [0.019, 0.188], [0, 0.188],
            ]
            return [FixtureShapes.lathe(profile, material: .clay([0.7, 0.61, 0.44], shine: 1))]
        }
    }
}

/// A piece of a fixture object: triangles, a normal per vertex and one material.
struct FixturePart {
    enum Material {
        /// A plain colour (sRGB, 0…1) and how much it shines.
        case clay(SIMD3<Float>, shine: Float)
        /// The part's UVs into this image.
        case texture(RGBAImage)
    }

    var positions: [SIMD3<Float>] = []
    var normals: [SIMD3<Float>] = []
    /// Empty unless the material is a texture.
    var uvs: [SIMD2<Float>] = []
    var indices: [UInt32] = []
    var material: Material

    init(material: Material) {
        self.material = material
    }

    mutating func vertex(_ position: SIMD3<Float>, _ normal: SIMD3<Float>) -> UInt32 {
        positions.append(position)
        normals.append(normal)
        return UInt32(positions.count - 1)
    }

    /// A triangle turned so that it faces `facing` (counter-clockwise seen from outside).
    mutating func triangle(_ a: UInt32, _ b: UInt32, _ c: UInt32, facing: SIMD3<Float>) {
        let pa = positions[Int(a)], pb = positions[Int(b)], pc = positions[Int(c)]
        let normal = FixtureShapes.cross(pb - pa, pc - pa)
        guard FixtureShapes.dot(normal, normal) > 0 else { return }  // degenerate (on the axis)
        indices += FixtureShapes.dot(normal, facing) >= 0 ? [a, b, c] : [a, c, b]
    }

    /// Turned around the Z axis by `degrees` (X towards Y).
    func rotated(z degrees: Float) -> FixturePart {
        var part = self
        part.positions = positions.map { FixtureShapes.rotate($0, z: degrees) }
        part.normals = normals.map { FixtureShapes.rotate($0, z: degrees) }
        return part
    }

    func moved(by offset: SIMD3<Float>) -> FixturePart {
        var part = self
        part.positions = positions.map { $0 + offset }
        return part
    }

    /// All parts in one mesh, without their colours.
    static func merged(_ parts: [FixturePart], name: String) throws -> TriangleMesh {
        var positions: [SIMD3<Float>] = [], normals: [SIMD3<Float>] = [], indices: [UInt32] = []
        for part in parts {
            let offset = UInt32(positions.count)
            positions += part.positions
            normals += part.normals
            indices += part.indices.map { $0 + offset }
        }
        return try TriangleMesh(positions: positions, indices: indices, normals: normals, material: MeshMaterial(name: name))
    }
}

/// Simple solids for the fixture objects.
enum FixtureShapes {
    /// A solid of revolution around Y. `profile` is its cross-section in the (radius, height) plane,
    /// listed counter-clockwise (the solid on the left) from a point on the axis to a point on the
    /// axis. Corners sharper than `smoothing` degrees stay sharp; the others are shaded smooth.
    static func lathe(_ profile: [SIMD2<Float>], segments: Int = 72, smoothing: Float = 40, material: FixturePart.Material) -> FixturePart {
        var part = FixturePart(material: material)
        guard profile.count > 1 else { return part }
        let normals2D = (0..<(profile.count - 1)).map { index -> SIMD2<Float> in
            let step = profile[index + 1] - profile[index]
            return normalized(SIMD2(step.y, -step.x))
        }
        let limit = cos(smoothing * .pi / 180)
        let angles = (0..<segments).map { 2 * Float.pi * Float($0) / Float(segments) }
        for index in normals2D.indices {
            var start = normals2D[index], end = normals2D[index]
            if index > 0, dot(normals2D[index - 1], start) > limit {
                start = normalized(normals2D[index - 1] + start)
            }
            if index < normals2D.count - 1, dot(end, normals2D[index + 1]) > limit {
                end = normalized(end + normals2D[index + 1])
            }
            let first = UInt32(part.positions.count)
            for (point, normal) in [(profile[index], start), (profile[index + 1], end)] {
                for angle in angles {
                    let c = cos(angle), s = sin(angle)
                    _ = part.vertex([point.x * c, point.y, point.x * s], [normal.x * c, normal.y, normal.x * s])
                }
            }
            let face = normals2D[index]
            for column in 0..<segments {
                let next = (column + 1) % segments
                let a = first + UInt32(column), b = first + UInt32(next)
                let d = a + UInt32(segments), c = b + UInt32(segments)
                let middle = (angles[column] + Float.pi / Float(segments))
                let facing: SIMD3<Float> = [face.x * cos(middle), face.y, face.x * sin(middle)]
                part.triangle(a, c, b, facing: facing)
                part.triangle(a, d, c, facing: facing)
            }
        }
        return part
    }

    /// Points of a circle in the (radius, height) plane, from `start` to `end` degrees (0 = outwards).
    static func arc(center: SIMD2<Float>, radius: Float, from start: Float, to end: Float, steps: Int) -> [SIMD2<Float>] {
        (0...steps).map { step in
            let angle = (start + (end - start) * Float(step) / Float(steps)) * .pi / 180
            let point = center + radius * SIMD2(cos(angle), sin(angle))
            return SIMD2(max(point.x, 0), point.y)
        }
    }

    /// A closed cylinder standing on the origin.
    static func cylinder(radius: Float, height: Float, material: FixturePart.Material) -> FixturePart {
        lathe([[0, 0], [radius, 0], [radius, height], [0, height]], segments: 40, material: material)
    }

    /// A box with flat faces.
    static func box(center: SIMD3<Float>, size: SIMD3<Float>, material: FixturePart.Material) -> FixturePart {
        var part = FixturePart(material: material)
        let half = size / 2
        let axes: [SIMD3<Float>] = [[1, 0, 0], [0, 1, 0], [0, 0, 1]]
        for axis in 0..<3 {
            let u = axes[(axis + 1) % 3], v = axes[(axis + 2) % 3]
            for sign: Float in [-1, 1] {
                let normal = axes[axis] * sign
                let middle = center + normal * half
                let du = u * half, dv = v * half
                let corners = [middle - du - dv, middle + du - dv, middle + du + dv, middle - du + dv]
                let first = UInt32(part.positions.count)
                for corner in corners { _ = part.vertex(corner, normal) }
                part.triangle(first, first + 1, first + 2, facing: normal)
                part.triangle(first, first + 2, first + 3, facing: normal)
            }
        }
        return part
    }

    /// A round tube along an arc in the XY plane (a mug's handle): centre, radius, from/to degrees
    /// (0 = +X), and the tube's own radius. The ends are open (they sit inside the body).
    static func tube(
        center: SIMD3<Float>, radius: Float, from start: Float, to end: Float, thickness: Float,
        steps: Int = 32, sides: Int = 24, material: FixturePart.Material
    ) -> FixturePart {
        var part = FixturePart(material: material)
        for step in 0...steps {
            let t = (start + (end - start) * Float(step) / Float(steps)) * .pi / 180
            let out: SIMD3<Float> = [cos(t), sin(t), 0]
            for side in 0..<sides {
                let phi = 2 * Float.pi * Float(side) / Float(sides)
                let normal = out * cos(phi) + SIMD3(0, 0, sin(phi))
                _ = part.vertex(center + out * radius + normal * thickness, normal)
            }
        }
        for step in 0..<steps {
            for side in 0..<sides {
                let a = UInt32(step * sides + side), b = UInt32(step * sides + (side + 1) % sides)
                let d = a + UInt32(sides), c = b + UInt32(sides)
                let facing = part.normals[Int(a)]
                part.triangle(a, c, b, facing: facing)
                part.triangle(a, d, c, facing: facing)
            }
        }
        return part
    }

    static func rotate(_ point: SIMD3<Float>, z degrees: Float) -> SIMD3<Float> {
        let angle = degrees * .pi / 180
        let c = cos(angle), s = sin(angle)
        return [point.x * c - point.y * s, point.x * s + point.y * c, point.z]
    }

    static func dot(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float { a.x * b.x + a.y * b.y + a.z * b.z }
    static func dot(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float { a.x * b.x + a.y * b.y }

    static func cross(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> {
        [a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x]
    }

    static func normalized(_ v: SIMD2<Float>) -> SIMD2<Float> {
        let length = (v.x * v.x + v.y * v.y).squareRoot()
        return length > 0 ? v / length : v
    }

    static func normalized(_ v: SIMD3<Float>) -> SIMD3<Float> {
        let length = dot(v, v).squareRoot()
        return length > 0 ? v / length : v
    }
}

/// Draws a fixture object as a scan's thumbnail: a small z-buffer rasteriser (supersampled,
/// smooth normals, a key, a fill and a rim light) on a light studio backdrop with a soft ground
/// shadow, framed for the card's 4:3 crop of the square image. Plain Swift, so it gives the same
/// pixels on every Mac and Simulator; the inner loops use scalars and raw buffers so a Debug build
/// draws a card in well under a second.
enum FixtureRenderer {
    struct View: Sendable {
        /// Degrees around Y (0: the camera on +Z) and above the horizon (90: from the top).
        var yaw: Float = 0
        var pitch: Float = 12
        var orthographic = false
        /// The share of the image's height and width the object may take.
        var height: Float = 0.56
        var width: Float = 0.66
        var shadow = true
    }

    enum Style: Sendable {
        case shaded
        /// A halftone of the shaded object: what is still being reconstructed.
        case dots
    }

    /// The thumbnail's side in pixels (`ImageCoding.thumbnailJPEG`'s size).
    static let size = 720
    private static let supersampling = 2
    /// The image's vertical centre of the object: the card crops the square to 4:3.
    private static let centerY: Float = 0.47

    static func render(_ object: FixtureObject) -> RGBAImage {
        render(object.parts(), view: object.view, style: object.style)
    }

    static func render(_ parts: [FixturePart], view: View, style: Style) -> RGBAImage {
        let side = size * supersampling
        let samples = side * side
        let depth = UnsafeMutablePointer<Float>.allocate(capacity: samples)
        let red = UnsafeMutablePointer<Float>.allocate(capacity: samples)
        let green = UnsafeMutablePointer<Float>.allocate(capacity: samples)
        let blue = UnsafeMutablePointer<Float>.allocate(capacity: samples)
        defer {
            depth.deallocate()
            red.deallocate()
            green.deallocate()
            blue.deallocate()
        }
        depth.initialize(repeating: .infinity, count: samples)
        red.initialize(repeating: 0, count: samples)
        green.initialize(repeating: 0, count: samples)
        blue.initialize(repeating: 0, count: samples)

        let camera = Camera(parts: parts, view: view, side: side)
        for part in parts {
            rasterize(part, camera: camera, side: side, depth: depth, red: red, green: green, blue: blue)
        }

        var pixels = [UInt8](repeating: 255, count: size * size * 4)
        let shadow = view.shadow ? camera.shadow(parts: parts) : nil
        pixels.withUnsafeMutableBufferPointer { out in
            for y in 0..<size {
                for x in 0..<size {
                    var (r, g, b) = backdrop(x: x, y: y, shadow: shadow)
                    if style == .shaded {
                        var sr: Float = 0, sg: Float = 0, sb: Float = 0
                        for sy in 0..<supersampling {
                            for sx in 0..<supersampling {
                                let index = (y * supersampling + sy) * side + x * supersampling + sx
                                if depth[index] < .infinity {
                                    sr += red[index]; sg += green[index]; sb += blue[index]
                                } else {
                                    sr += r; sg += g; sb += b
                                }
                            }
                        }
                        let count = Float(supersampling * supersampling)
                        (r, g, b) = (sr / count, sg / count, sb / count)
                    }
                    store(r, g, b, at: (y * size + x) * 4, in: out)
                }
            }
            if style == .dots {
                drawDots(depth: depth, red: red, green: green, blue: blue, side: side, into: out)
            }
        }
        return RGBAImage(width: size, height: size, pixels: pixels)!  // the size matches by construction
    }

    // MARK: - Camera

    /// Projects world points to supersampled pixels, the object fitted to the view's share.
    private struct Camera {
        let target: SIMD3<Float>
        let right: SIMD3<Float>
        let up: SIMD3<Float>
        let back: SIMD3<Float>
        let distance: Float
        let focal: Float
        let orthographic: Bool
        let pitch: Float
        var scale: Float = 1
        var center: SIMD2<Float> = .zero
        let side: Float

        init(parts: [FixturePart], view: View, side: Int) {
            let bounds = BoundingBox(enclosing: parts.flatMap(\.positions)) ?? BoundingBox(min: .zero, max: .zero)
            target = bounds.center
            let yaw = view.yaw * .pi / 180
            pitch = view.pitch * .pi / 180
            back = [cos(pitch) * sin(yaw), sin(pitch), cos(pitch) * cos(yaw)]
            up = [-sin(pitch) * sin(yaw), cos(pitch), -sin(pitch) * cos(yaw)]
            right = FixtureShapes.cross(up, back)
            let radius = max(FixtureShapes.dot(bounds.size, bounds.size).squareRoot() / 2, 0.001)
            distance = radius * 4
            focal = 1 / tan(14 * Float.pi / 180)
            orthographic = view.orthographic
            self.side = Float(side)

            var low = SIMD2<Float>(repeating: .infinity), high = SIMD2<Float>(repeating: -.infinity)
            for part in parts {
                for position in part.positions {
                    let point = raw(position)
                    low = pointwiseMin(low, SIMD2(point.x, point.y))
                    high = pointwiseMax(high, SIMD2(point.x, point.y))
                }
            }
            let extent = pointwiseMax(high - low, SIMD2(repeating: 1e-6))
            scale = min(view.width * self.side / extent.x, view.height * self.side / extent.y)
            center = (low + high) / 2
        }

        /// Camera-plane coordinates (x right, y up) and the depth (larger is farther).
        func raw(_ position: SIMD3<Float>) -> SIMD3<Float> {
            let q = position - target
            let x = FixtureShapes.dot(q, right), y = FixtureShapes.dot(q, up)
            let depth = distance - FixtureShapes.dot(q, back)
            return orthographic ? [x, y, depth] : [x * focal / depth, y * focal / depth, depth]
        }

        /// Supersampled pixel coordinates (y down) and the depth.
        func project(_ position: SIMD3<Float>) -> SIMD3<Float> {
            let point = raw(position)
            return [
                side / 2 + (point.x - center.x) * scale,
                side * FixtureRenderer.centerY - (point.y - center.y) * scale,
                point.z,
            ]
        }

        /// A normal in camera space (z towards the viewer).
        func turn(_ normal: SIMD3<Float>) -> SIMD3<Float> {
            [FixtureShapes.dot(normal, right), FixtureShapes.dot(normal, up), FixtureShapes.dot(normal, back)]
        }

        /// The ground shadow, in output pixels: centre and half axes of an ellipse under the
        /// object's footprint (its lowest tenth).
        func shadow(parts: [FixturePart]) -> Shadow? {
            let positions = parts.flatMap(\.positions)
            guard let bounds = BoundingBox(enclosing: positions) else { return nil }
            let ground = project([target.x, bounds.min.y, target.z])
            let cutoff = bounds.min.y + bounds.size.y * 0.1
            var reach: Float = 0
            for position in positions where position.y <= cutoff {
                reach = max(reach, abs(project([position.x, bounds.min.y, position.z]).x - ground.x))
            }
            let factor = Float(FixtureRenderer.supersampling)
            let width = max(reach * 1.25, side * 0.12) / factor
            return Shadow(x: ground.x / factor, y: ground.y / factor, width: width, height: width * max(sin(pitch) * 0.9, 0.17))
        }
    }

    private struct Shadow {
        var x: Float
        var y: Float
        var width: Float
        var height: Float
    }

    // MARK: - Drawing

    private static func rasterize(
        _ part: FixturePart, camera: Camera, side: Int,
        depth: UnsafeMutablePointer<Float>, red: UnsafeMutablePointer<Float>,
        green: UnsafeMutablePointer<Float>, blue: UnsafeMutablePointer<Float>
    ) {
        guard part.normals.count == part.positions.count else { return }
        let projected = part.positions.map(camera.project)
        let turned = part.normals.map(camera.turn)
        let px = projected.map(\.x), py = projected.map(\.y), pz = projected.map(\.z)
        let nx = turned.map(\.x), ny = turned.map(\.y), nz = turned.map(\.z)

        var base: (Float, Float, Float) = (0.8, 0.8, 0.8)
        var shine: Float = 0
        var texture: RGBAImage?
        switch part.material {
        case .clay(let color, let amount):
            base = (color.x, color.y, color.z)
            shine = amount
        case .texture(let image):
            texture = image
            shine = 0.5
        }
        let textured = texture != nil && part.uvs.count == part.positions.count
        let us = textured ? part.uvs.map(\.x) : [], vs = textured ? part.uvs.map(\.y) : []
        let texels = texture?.pixels ?? []
        let textureWidth = texture?.width ?? 1, textureHeight = texture?.height ?? 1

        texels.withUnsafeBufferPointer { texels in
            for triangle in stride(from: 0, to: part.indices.count - 2, by: 3) {
                let i0 = Int(part.indices[triangle]), i1 = Int(part.indices[triangle + 1]), i2 = Int(part.indices[triangle + 2])
                let x0 = px[i0], y0 = py[i0], x1 = px[i1], y1 = py[i1], x2 = px[i2], y2 = py[i2]
                let area = (x1 - x0) * (y2 - y0) - (y1 - y0) * (x2 - x0)
                // Counter-clockwise seen from outside is clockwise on screen (y down): a back face
                // has a positive area.
                guard area < 0 else { continue }
                let minX = max(Int(min(x0, x1, x2).rounded(.down)), 0)
                let maxX = min(Int(max(x0, x1, x2).rounded(.up)), side - 1)
                let minY = max(Int(min(y0, y1, y2).rounded(.down)), 0)
                let maxY = min(Int(max(y0, y1, y2).rounded(.up)), side - 1)
                guard minX <= maxX, minY <= maxY else { continue }
                let inverse = 1 / area
                for y in minY...maxY {
                    let sy = Float(y) + 0.5
                    for x in minX...maxX {
                        let sx = Float(x) + 0.5
                        let w0 = ((x2 - x1) * (sy - y1) - (y2 - y1) * (sx - x1)) * inverse
                        let w1 = ((x0 - x2) * (sy - y2) - (y0 - y2) * (sx - x2)) * inverse
                        let w2 = 1 - w0 - w1
                        if w0 < 0 || w1 < 0 || w2 < 0 { continue }
                        let z = w0 * pz[i0] + w1 * pz[i1] + w2 * pz[i2]
                        let index = y * side + x
                        if z >= depth[index] { continue }
                        depth[index] = z

                        var mx = w0 * nx[i0] + w1 * nx[i1] + w2 * nx[i2]
                        var my = w0 * ny[i0] + w1 * ny[i1] + w2 * ny[i2]
                        var mz = w0 * nz[i0] + w1 * nz[i1] + w2 * nz[i2]
                        let length = (mx * mx + my * my + mz * mz).squareRoot()
                        if length > 0 { mx /= length; my /= length; mz /= length }

                        var (r, g, b) = base
                        if textured {
                            let u = w0 * us[i0] + w1 * us[i1] + w2 * us[i2]
                            let v = w0 * vs[i0] + w1 * vs[i1] + w2 * vs[i2]
                            (r, g, b) = sample(texels, width: textureWidth, height: textureHeight, u: u, v: v)
                        }
                        let light = shade(mx, my, mz, shine: shine)
                        red[index] = r * light.diffuse + light.specular
                        green[index] = g * light.diffuse + light.specular
                        blue[index] = b * light.diffuse + light.specular
                    }
                }
            }
        }
    }

    /// Key light from the upper right, fill from the left, a sky term and a rim at the silhouette.
    private static func shade(_ x: Float, _ y: Float, _ z: Float, shine: Float) -> (diffuse: Float, specular: Float) {
        let key = max(0, x * 0.56 + y * 0.62 + z * 0.55)
        let fill = max(0, x * -0.72 + y * 0.2 + z * 0.66)
        let sky = 0.26 + 0.08 * y
        let rim = pow(1 - max(0, z), 3) * 0.1
        // Blinn: the half vector of the key light and the view (0, 0, 1).
        let hx: Float = 0.56, hy: Float = 0.62, hz: Float = 1.55
        let hLength = (hx * hx + hy * hy + hz * hz).squareRoot()
        let highlight = pow(max(0, (x * hx + y * hy + z * hz) / hLength), 60) * 0.22 * shine
        return (sky + 0.6 * key + 0.2 * fill, rim + highlight)
    }

    /// Bilinear, OBJ convention ((0, 0) bottom left), wrapping like `RGBAImage.color(atUV:)`.
    private static func sample(_ texels: UnsafeBufferPointer<UInt8>, width: Int, height: Int, u: Float, v: Float) -> (Float, Float, Float) {
        guard texels.count >= width * height * 4 else { return (0.8, 0.8, 0.8) }
        let fu = u - u.rounded(.down), fv = v - v.rounded(.down)
        let x = fu * Float(width) - 0.5, y = (1 - fv) * Float(height) - 0.5
        let left = x.rounded(.down), top = y.rounded(.down)
        let ax = x - left, ay = y - top
        let x0 = (Int(left) % width + width) % width, x1 = (x0 + 1) % width
        let y0 = (Int(top) % height + height) % height, y1 = (y0 + 1) % height
        func channel(_ c: Int) -> Float {
            let p00 = Float(texels[(y0 * width + x0) * 4 + c]), p10 = Float(texels[(y0 * width + x1) * 4 + c])
            let p01 = Float(texels[(y1 * width + x0) * 4 + c]), p11 = Float(texels[(y1 * width + x1) * 4 + c])
            return ((p00 * (1 - ax) + p10 * ax) * (1 - ay) + (p01 * (1 - ax) + p11 * ax) * ay) / 255
        }
        return (channel(0), channel(1), channel(2))
    }

    /// A light studio backdrop, a little darker at the bottom, with the ground shadow.
    private static func backdrop(x: Int, y: Int, shadow: Shadow?) -> (Float, Float, Float) {
        let v = (Float(y) + 0.5) / Float(size), u = (Float(x) + 0.5) / Float(size)
        let du = u - 0.5, dv = v - 0.45
        let glow = 1 - 0.05 * min(1, (du * du + dv * dv) * 2.4)
        var r = (0.935 - 0.06 * v) * glow, g = (0.93 - 0.06 * v) * glow, b = (0.915 - 0.065 * v) * glow
        if let shadow {
            let sx = (Float(x) + 0.5 - shadow.x) / shadow.width, sy = (Float(y) + 0.5 - shadow.y) / shadow.height
            let darken = 1 - 0.3 * exp(-(sx * sx + sy * sy) * 2.6)
            r *= darken; g *= darken; b *= darken
        }
        return (r, g, b)
    }

    /// The halftone: a round dot per cell the object covers, in its shaded colour.
    private static func drawDots(
        depth: UnsafeMutablePointer<Float>, red: UnsafeMutablePointer<Float>, green: UnsafeMutablePointer<Float>,
        blue: UnsafeMutablePointer<Float>, side: Int, into out: UnsafeMutableBufferPointer<UInt8>
    ) {
        let cell = 17, radius: Float = 6.4
        for row in 0..<(size / cell) {
            for column in 0..<(size / cell) {
                let cx = Float(column * cell) + Float(cell) / 2, cy = Float(row * cell) + Float(cell) / 2
                let index = Int(cy) * supersampling * side + Int(cx) * supersampling
                guard depth[index] < .infinity else { continue }
                let (dr, dg, db) = (red[index] * 0.7, green[index] * 0.7, blue[index] * 0.7)
                for y in max(Int(cy - radius - 1), 0)...min(Int(cy + radius + 1), size - 1) {
                    for x in max(Int(cx - radius - 1), 0)...min(Int(cx + radius + 1), size - 1) {
                        let ddx = Float(x) + 0.5 - cx, ddy = Float(y) + 0.5 - cy
                        let cover = min(max(radius + 0.5 - (ddx * ddx + ddy * ddy).squareRoot(), 0), 1)
                        guard cover > 0 else { continue }
                        let offset = (y * size + x) * 4
                        let r = Float(out[offset]) / 255, g = Float(out[offset + 1]) / 255, b = Float(out[offset + 2]) / 255
                        store(r + (dr - r) * cover, g + (dg - g) * cover, b + (db - b) * cover, at: offset, in: out)
                    }
                }
            }
        }
    }

    private static func store(_ r: Float, _ g: Float, _ b: Float, at offset: Int, in out: UnsafeMutableBufferPointer<UInt8>) {
        out[offset] = UInt8(min(max(r * 255, 0), 255).rounded())
        out[offset + 1] = UInt8(min(max(g * 255, 0), 255).rounded())
        out[offset + 2] = UInt8(min(max(b * 255, 0), 255).rounded())
        out[offset + 3] = 255
    }
}
#endif
