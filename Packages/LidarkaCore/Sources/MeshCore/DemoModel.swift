import Foundation

/// «Спробуй переглядач» (S04/S27 empty state): a model made in code, so the app ships no binary
/// asset. A glazed ceramic vase turned on a lathe, like the design's «Керамічна ваза»: 246 mm
/// tall, 144 mm at the widest, an open top with a 4 mm lip, a closed 6 mm thick bottom.
///
/// Meters, Y up, standing on y = 0 and centred on the Y axis; counter-clockwise triangles seen from
/// outside, smooth normals from the profile, UVs with u around and v up, and a procedural glaze
/// texture (PNG). About 31 000 triangles. The same bytes every time.
public enum DemoModel {
    static let height: Float = 0.246
    static let wall: Float = 0.004
    static let bottom: Float = 0.006
    static let segments = 96
    static let outerRings = 110
    static let innerRings = 50
    static let textureWidth = 512
    static let textureHeight = 256

    /// The outer profile: (height fraction, radius in meters), smoothed by a cubic Hermite spline.
    static let profile: [(t: Float, r: Float)] = [
        (0.00, 0.044), (0.06, 0.054), (0.20, 0.067), (0.36, 0.072), (0.52, 0.066),
        (0.68, 0.047), (0.82, 0.030), (0.92, 0.028), (1.00, 0.033),
    ]

    public static func vase() -> TriangleMesh {
        var builder = LatheBuilder(segments: segments)

        // Outer wall, bottom to top.
        let outer = (0...outerRings).map { ring -> Float in
            ring == outerRings ? height : height * Float(ring) / Float(outerRings)
        }
        builder.surface(heights: outer, radius: outerRadius, outward: true)

        // Inner wall, from the inside bottom to the top.
        let inner = (0...innerRings).map { ring -> Float in
            ring == 0 ? bottom : ring == innerRings ? height : bottom + (height - bottom) * Float(ring) / Float(innerRings)
        }
        builder.surface(heights: inner, radius: { outerRadius($0) - wall }, outward: false)

        // The lip: a flat ring from the outer to the inner wall.
        builder.annulus(y: height, outer: outerRadius(height), inner: outerRadius(height) - wall, v: 1)

        // The bottoms: outside facing down, inside facing up.
        builder.disc(y: 0, radius: outerRadius(0), facingUp: false, v: 0)
        builder.disc(y: bottom, radius: outerRadius(bottom) - wall, facingUp: true, v: 0.3)

        let texture = (try? MeshTexture(encoded: PNGEncoder.encode(glaze()))).map {
            MeshMaterial(name: "glaze", baseColorTexture: $0)
        }
        return TriangleMesh(
            unchecked: builder.positions, indices: builder.indices, normals: builder.normals, uvs: builder.uvs,
            material: texture ?? MeshMaterial(name: "glaze"))
    }

    /// The outer radius at height `y` (meters).
    static func outerRadius(_ y: Float) -> Float {
        let t = min(max(y / height, 0), 1)
        var segment = 0
        while segment < profile.count - 2, t > profile[segment + 1].t { segment += 1 }
        let p0 = profile[segment], p1 = profile[segment + 1]
        let span = p1.t - p0.t
        let s = (t - p0.t) / span
        let m0 = tangent(segment) * span, m1 = tangent(segment + 1) * span
        let s2 = s * s, s3 = s2 * s
        return (2 * s3 - 3 * s2 + 1) * p0.r + (s3 - 2 * s2 + s) * m0 + (-2 * s3 + 3 * s2) * p1.r + (s3 - s2) * m1
    }

    /// dr/dt at a profile point: central differences inside, one-sided at the ends.
    private static func tangent(_ index: Int) -> Float {
        let previous = profile[max(index - 1, 0)], next = profile[min(index + 1, profile.count - 1)]
        return (next.r - previous.r) / (next.t - previous.t)
    }

    /// dr/dy, numerically.
    static func outerSlope(_ y: Float) -> Float {
        let step: Float = 0.0001
        let low = max(y - step, 0), high = min(y + step, height)
        return (outerRadius(high) - outerRadius(low)) / (high - low)
    }

    /// The glaze (`textureWidth` × `textureHeight`, u around, v up): a cream glaze with a soft
    /// darker band at the shoulder and dark specks, ending in a wavy line above the unglazed
    /// terracotta foot. Seamless around (the noise wraps in u).
    public static func glaze() -> RGBAImage {
        var pixels = [UInt8](repeating: 255, count: textureWidth * textureHeight * 4)
        for row in 0..<textureHeight {
            let v = 1 - (Float(row) + 0.5) / Float(textureHeight)
            for column in 0..<textureWidth {
                let u = (Float(column) + 0.5) / Float(textureWidth)
                let grain = noise(column, row) - 0.5
                let edge = 0.055 + 0.008 * sin(2 * .pi * 7 * u) + 0.004 * sin(2 * .pi * 19 * u + 1.3)
                var color: SIMD3<Float>
                if v < edge {
                    color = SIMD3(184, 120, 86) + 14 * grain  // terracotta
                } else {
                    color = SIMD3(234, 228, 216) + 6 * grain + SIMD3(repeating: 10 * (v - 0.5))
                    let band = exp(-pow((v - 0.64) / 0.035, 2))
                    color -= SIMD3(30, 32, 36) * band
                    if noise(column &* 7, row &* 13) > 0.985 { color -= SIMD3(repeating: 70) }  // specks
                    let drip = max(0, 1 - (v - edge) / 0.02)  // the glaze thickens at its edge
                    color -= SIMD3(20, 24, 28) * drip
                }
                let clamped = pointwiseMin(pointwiseMax(color.rounded(.toNearestOrAwayFromZero), .zero), SIMD3(repeating: 255))
                let offset = (row * textureWidth + column) * 4
                pixels[offset] = UInt8(clamped.x)
                pixels[offset + 1] = UInt8(clamped.y)
                pixels[offset + 2] = UInt8(clamped.z)
            }
        }
        return RGBAImage(width: textureWidth, height: textureHeight, pixels: pixels)!  // the size matches by construction
    }

    /// A deterministic value in [0, 1) per pixel; columns wrap so the texture tiles around.
    private static func noise(_ column: Int, _ row: Int) -> Float {
        var hash = UInt32(truncatingIfNeeded: (column % textureWidth + textureWidth) % textureWidth) &* 0x9E37_79B1
        hash ^= UInt32(truncatingIfNeeded: row) &* 0x85EB_CA77
        hash ^= hash >> 15
        hash &*= 0xC2B2_AE3D
        hash ^= hash >> 13
        return Float(hash % 10_000) / 10_000
    }
}

/// Builds surfaces of revolution around the Y axis. Rings repeat their first column at u = 1 (the
/// UV seam), with positions taken from one table so the copies are bit-identical.
private struct LatheBuilder {
    let segments: Int
    let cosines: [Float]
    let sines: [Float]
    var positions: [SIMD3<Float>] = []
    var normals: [SIMD3<Float>] = []
    var uvs: [SIMD2<Float>] = []
    var indices: [UInt32] = []

    init(segments: Int) {
        self.segments = segments
        cosines = (0..<segments).map { cos(2 * Float.pi * Float($0) / Float(segments)) }
        sines = (0..<segments).map { sin(2 * Float.pi * Float($0) / Float(segments)) }
    }

    /// Radial direction of column `j` (x = cos φ, z = −sin φ: φ grows counter-clockwise seen from above).
    func radial(_ column: Int) -> SIMD3<Float> {
        SIMD3(cosines[column % segments], 0, -sines[column % segments])
    }

    func point(_ radius: Float, _ y: Float, _ column: Int) -> SIMD3<Float> {
        let direction = radial(column)
        return SIMD3(radius * direction.x, y, radius * direction.z)
    }

    mutating func vertex(_ position: SIMD3<Float>, _ normal: SIMD3<Float>, _ uv: SIMD2<Float>) -> UInt32 {
        positions.append(position)
        normals.append(normal)
        uvs.append(uv)
        return UInt32(positions.count - 1)
    }

    /// A triangle turned so that it faces `facing`.
    mutating func triangle(_ a: UInt32, _ b: UInt32, _ c: UInt32, facing: SIMD3<Float>) {
        let pa = positions[Int(a)], pb = positions[Int(b)], pc = positions[Int(c)]
        if vectorDot(vectorCross(pb - pa, pc - pa), facing) >= 0 {
            indices += [a, b, c]
        } else {
            indices += [a, c, b]
        }
    }

    /// A wall through `heights` (ascending), radius from `radius`; normals from the profile's slope,
    /// pointing away from the axis (`outward`) or towards it.
    mutating func surface(heights: [Float], radius: (Float) -> Float, outward: Bool) {
        let columns = segments + 1
        let first = UInt32(positions.count)
        for y in heights {
            let r = radius(y)
            let slope = DemoModel.outerSlope(y)  // the inner wall follows the outer one
            for column in 0...segments {
                let direction = radial(column)
                var normal = SIMD3(direction.x, -slope, direction.z)
                normal /= vectorLength(normal)
                if !outward { normal = -normal }
                _ = vertex(point(r, y, column), normal,
                           SIMD2(Float(column) / Float(segments), y / DemoModel.height))
            }
        }
        for ring in 0..<(heights.count - 1) {
            for column in 0..<segments {
                let a = first + UInt32(ring * columns + column)
                let b = a + 1, d = a + UInt32(columns), c = d + 1
                let facing = normals[Int(a)]
                triangle(a, b, d, facing: facing)
                triangle(b, c, d, facing: facing)
            }
        }
    }

    /// A flat ring facing up, between two radii.
    mutating func annulus(y: Float, outer: Float, inner: Float, v: Float) {
        let up = SIMD3<Float>(0, 1, 0)
        let first = UInt32(positions.count)
        for column in 0...segments {
            let u = Float(column) / Float(segments)
            _ = vertex(point(outer, y, column), up, SIMD2(u, v))
            _ = vertex(point(inner, y, column), up, SIMD2(u, v))
        }
        for column in 0..<UInt32(segments) {
            let a = first + 2 * column, d = a + 1, b = a + 2, c = a + 3
            triangle(a, b, d, facing: up)
            triangle(b, c, d, facing: up)
        }
    }

    /// A flat disc around the axis, as a fan from its centre.
    mutating func disc(y: Float, radius: Float, facingUp: Bool, v: Float) {
        let facing = SIMD3<Float>(0, facingUp ? 1 : -1, 0)
        let centre = vertex(SIMD3(0, y, 0), facing, SIMD2(0.5, v))
        let first = UInt32(positions.count)
        for column in 0...segments {
            _ = vertex(point(radius, y, column), facing, SIMD2(Float(column) / Float(segments), v))
        }
        for column in 0..<UInt32(segments) {
            triangle(centre, first + column, first + column + 1, facing: facing)
        }
    }
}
