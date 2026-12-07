import Foundation
import MeshCore

/// A cut-out's texture: only what its own triangles show («Вирізати предмет», AI cleanup). A Quick
/// LiDAR scan's atlas holds the whole room; when the object is cut out, its triangles still point
/// into that atlas, and a USDZ, OBJ or GLB written from it would carry every pixel of the room. So the
/// atlas is rebuilt from the kept triangles alone:
///
/// 1. **Kept:** every texel a kept triangle can read: inside its UV triangle, or within `margin` pixels
///    of it (bilinear filtering reads up to one texel away). Copied as it is.
/// 2. **Gutter:** `gutter` pixels around those, filled outwards with the kept colours (each texel the
///    mean of its kept neighbours), so mipmaps blend the object into itself, not into the fill.
/// 3. **Everything else:** one flat colour (`fill`). No pixel of the source outside step 1 survives.
/// 4. **Crop:** when the kept part and its gutter cover at most `maxCropShare` of the atlas and every
///    UV is inside it (no wrapping), the atlas is cut to their bounding box and the UVs follow.
///
/// Pure and portable: the app decodes the texture (ImageIO), calls this, encodes the result.
public enum CutOutTexture {
    public struct Options: Sendable {
        /// Pixels around a kept triangle whose texels stay.
        public var margin: Float
        /// Pixels the kept colours are spread outwards.
        public var gutter: Int
        public var fill: SIMD3<UInt8>
        /// Crop when the used part (with its gutter) is at most this share of the atlas's area.
        public var maxCropShare: Float

        public init(margin: Float = 1.5, gutter: Int = 4, fill: SIMD3<UInt8> = SIMD3(160, 160, 156), maxCropShare: Float = 0.8) {
            self.margin = margin
            self.gutter = gutter
            self.fill = fill
            self.maxCropShare = maxCropShare
        }
    }

    public struct Result: Sendable {
        public var atlas: RGBAImage
        /// One per vertex, onto `atlas` (moved when it was cropped).
        public var uvs: [SIMD2<Float>]
        /// The part of the source atlas kept, in its pixels (the whole atlas when not cropped).
        public var crop: (x: Int, y: Int, width: Int, height: Int)
        /// Source texels copied as they were, spread into the gutter, and set to `fill`.
        public var cropped: Bool
        public var keptTexels: Int
        public var gutterTexels: Int
        public var blankedTexels: Int
    }

    /// The atlas `uvs` (OBJ convention: v up) and `indices` read from `atlas`, with nothing else in it.
    public static func apply(uvs: [SIMD2<Float>], indices: [UInt32], atlas: RGBAImage, options: Options = Options()) -> Result {
        let width = atlas.width, height = atlas.height
        let count = width * height
        // 0: blank, 1: kept, 2: gutter.
        var state = [UInt8](repeating: 0, count: count)
        let wraps = uvs.contains { $0.x < -1e-4 || $0.x > 1 + 1e-4 || $0.y < -1e-4 || $0.y > 1 + 1e-4 }
        let w = Float(width), h = Float(height)
        let margin = max(0, options.margin)

        func mark(_ x: Int, _ y: Int) {
            let xi = wraps ? ((x % width) + width) % width : x
            let yi = wraps ? ((y % height) + height) % height : y
            guard xi >= 0, xi < width, yi >= 0, yi < height else { return }
            state[yi * width + xi] = 1
        }

        for t in 0..<(indices.count / 3) {
            let ia = Int(indices[3 * t]), ib = Int(indices[3 * t + 1]), ic = Int(indices[3 * t + 2])
            guard ia < uvs.count, ib < uvs.count, ic < uvs.count else { continue }
            // Pixel space: x right, y down, texel (i, j) centred at (i + 0.5, j + 0.5).
            let a = SIMD2(uvs[ia].x * w, (1 - uvs[ia].y) * h)
            let b = SIMD2(uvs[ib].x * w, (1 - uvs[ib].y) * h)
            let c = SIMD2(uvs[ic].x * w, (1 - uvs[ic].y) * h)
            guard a.x.isFinite, a.y.isFinite, b.x.isFinite, b.y.isFinite, c.x.isFinite, c.y.isFinite else { continue }
            let low = pointwiseMin(a, pointwiseMin(b, c)) - margin - 1
            let high = pointwiseMax(a, pointwiseMax(b, c)) + margin
            var x0 = Int(low.x.rounded(.down)), y0 = Int(low.y.rounded(.down))
            var x1 = Int(high.x.rounded(.up)), y1 = Int(high.y.rounded(.up))
            if !wraps {
                x0 = max(0, x0); y0 = max(0, y0)
                x1 = min(width - 1, x1); y1 = min(height - 1, y1)
            }
            guard x0 <= x1, y0 <= y1 else { continue }
            if (x1 - x0 + 1) * (y1 - y0 + 1) > 4 * count {
                // A triangle spread over the atlas many times: everything it reads is everything.
                for i in state.indices { state[i] = 1 }
                continue
            }
            let area = cross(b - a, c - a)
            for y in y0...y1 {
                for x in x0...x1 {
                    let p = SIMD2(Float(x) + 0.5, Float(y) + 0.5)
                    if contains(p, a, b, c, area: area) || distance(p, a, b, c) <= margin {
                        mark(x, y)
                    }
                }
            }
        }

        var output = RGBAImage(width: width, height: height, fill: options.fill)
        var kept = 0
        for i in 0..<count where state[i] == 1 {
            kept += 1
            let s = i * 4
            output.pixels[s] = atlas.pixels[s]
            output.pixels[s + 1] = atlas.pixels[s + 1]
            output.pixels[s + 2] = atlas.pixels[s + 2]
        }

        // The gutter: rings outwards, each texel the mean of its 8 neighbours set so far.
        var frontier = [Int]()
        for i in 0..<count where state[i] == 1 {
            let x = i % width, y = i / width
            if (x > 0 && state[i - 1] == 0) || (x < width - 1 && state[i + 1] == 0)
                || (y > 0 && state[i - width] == 0) || (y < height - 1 && state[i + width] == 0) {
                frontier.append(i)
            }
        }
        var gutter = 0
        for _ in 0..<max(0, options.gutter) {
            var ring = Set<Int>()
            for i in frontier {
                let x = i % width, y = i / width
                for dy in -1...1 {
                    for dx in -1...1 where dx != 0 || dy != 0 {
                        let nx = x + dx, ny = y + dy
                        guard nx >= 0, nx < width, ny >= 0, ny < height else { continue }
                        let n = ny * width + nx
                        if state[n] == 0 { ring.insert(n) }
                    }
                }
            }
            guard !ring.isEmpty else { break }
            var colours: [(Int, SIMD3<UInt8>)] = []
            colours.reserveCapacity(ring.count)
            for i in ring {
                let x = i % width, y = i / width
                var sum = SIMD3<UInt32>.zero, n: UInt32 = 0
                for dy in -1...1 {
                    for dx in -1...1 where dx != 0 || dy != 0 {
                        let nx = x + dx, ny = y + dy
                        guard nx >= 0, nx < width, ny >= 0, ny < height, state[ny * width + nx] != 0 else { continue }
                        let colour = output.texel(nx, ny)
                        sum &+= SIMD3(UInt32(colour.x), UInt32(colour.y), UInt32(colour.z))
                        n += 1
                    }
                }
                guard n > 0 else { continue }
                colours.append((i, SIMD3(UInt8(sum.x / n), UInt8(sum.y / n), UInt8(sum.z / n))))
            }
            for (i, colour) in colours {
                output.setTexel(i % width, i / width, colour)
                state[i] = 2
            }
            gutter += colours.count
            frontier = colours.map(\.0)
        }

        // The crop: the bounding box of what is set.
        var minX = width, minY = height, maxX = -1, maxY = -1
        for i in 0..<count where state[i] != 0 {
            let x = i % width, y = i / width
            minX = min(minX, x); maxX = max(maxX, x)
            minY = min(minY, y); maxY = max(maxY, y)
        }
        let blanked = count - kept - gutter
        guard maxX >= minX, maxY >= minY, !wraps else {
            return Result(
                atlas: output, uvs: uvs, crop: (0, 0, width, height), cropped: false, keptTexels: kept, gutterTexels: gutter,
                blankedTexels: blanked)
        }
        let cropWidth = maxX - minX + 1, cropHeight = maxY - minY + 1
        guard Float(cropWidth * cropHeight) <= options.maxCropShare * Float(count) else {
            return Result(
                atlas: output, uvs: uvs, crop: (0, 0, width, height), cropped: false, keptTexels: kept, gutterTexels: gutter,
                blankedTexels: blanked)
        }
        var pixels = [UInt8](repeating: 0, count: cropWidth * cropHeight * 4)
        for y in 0..<cropHeight {
            let source = ((minY + y) * width + minX) * 4
            pixels.replaceSubrange((y * cropWidth * 4)..<((y + 1) * cropWidth * 4), with: output.pixels[source..<(source + cropWidth * 4)])
        }
        let cropped = RGBAImage(width: cropWidth, height: cropHeight, pixels: pixels)!
        let moved = uvs.map { uv in
            SIMD2((uv.x * w - Float(minX)) / Float(cropWidth), 1 - ((1 - uv.y) * h - Float(minY)) / Float(cropHeight))
        }
        let outside = cropWidth * cropHeight - (kept + gutter)
        return Result(
            atlas: cropped, uvs: moved, crop: (minX, minY, cropWidth, cropHeight), cropped: true, keptTexels: kept,
            gutterTexels: gutter, blankedTexels: outside)
    }

    /// Twice the signed area of (a, b, c).
    static func cross(_ u: SIMD2<Float>, _ v: SIMD2<Float>) -> Float { u.x * v.y - u.y * v.x }

    static func contains(_ p: SIMD2<Float>, _ a: SIMD2<Float>, _ b: SIMD2<Float>, _ c: SIMD2<Float>, area: Float) -> Bool {
        guard abs(area) > 1e-12 else { return false }
        let s = area > 0 ? Float(1) : -1
        return s * cross(b - a, p - a) >= 0 && s * cross(c - b, p - b) >= 0 && s * cross(a - c, p - c) >= 0
    }

    /// The distance from `p` to the triangle's edges.
    static func distance(_ p: SIMD2<Float>, _ a: SIMD2<Float>, _ b: SIMD2<Float>, _ c: SIMD2<Float>) -> Float {
        min(segment(p, a, b), min(segment(p, b, c), segment(p, c, a)))
    }

    static func segment(_ p: SIMD2<Float>, _ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float {
        let ab = b - a
        let lengthSquared = (ab * ab).sum()
        let t = lengthSquared > 0 ? min(1, max(0, ((p - a) * ab).sum() / lengthSquared)) : 0
        let d = p - (a + ab * t)
        return (d * d).sum().squareRoot()
    }
}
