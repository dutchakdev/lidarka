import Foundation

/// Finds the floor under a scanned object (S17 «Прибрати підлогу»): the height of the dominant
/// up-facing plane at the bottom of a Y-up mesh in meters.
///
/// 1. Up-facing triangles (face normal within 15° of +Y, from the positions) whose centroid is in
///    the lowest 30 % of the bounds go into an area-weighted histogram of heights (bins of
///    height / 500, clamped to 0.5…5 mm).
/// 2. The densest run of three bins wins; the floor height is the area-weighted mean centroid
///    height of its triangles (so the answer is not quantised to the bins).
/// 3. It counts as a floor only when it looks like one:
///    - its area is at least 2 % of the whole surface;
///    - it spans at least 90 % of the mesh's width along X and along Z (a floor reaches past the
///      object; the inside bottom of a cup or a vase does not reach the outer wall);
///    - almost nothing is under it: triangles whose centroid is more than max(2 mm, 3 bins) below
///      add up to at most 10 % of its area (the outside bottom of a cup is under its inside
///      bottom; a floor has only noise under it).
///
/// Otherwise the answer is nil (an Object Capture model without ground, a sphere, a vase).
public enum FloorDetector {
    static let maxTilt: Float = 15 * .pi / 180
    static let searchedShare: Float = 0.3
    static let minimumAreaShare: Float = 0.02
    static let minimumSpan: Float = 0.9
    static let maximumAreaBelow: Float = 0.1

    public static func floorHeight(in mesh: TriangleMesh) -> Float? {
        guard let bounds = mesh.bounds, mesh.triangleCount > 0 else { return nil }
        let height = bounds.size.y
        guard height > 0, height.isFinite else { return nil }
        let binWidth = min(max(height / 500, 0.0005), 0.005)
        let ceiling = bounds.min.y + searchedShare * height
        let binCount = Int((ceiling - bounds.min.y) / binWidth) + 1
        let minimumUp = cos(maxTilt)

        struct Face {
            var area: Float
            var centroid: SIMD3<Float>
            var isUp: Bool
        }
        var faces: [Face] = []
        faces.reserveCapacity(mesh.triangleCount)
        var totalArea: Float = 0
        var histogram = [Float](repeating: 0, count: binCount)
        for triangle in 0..<mesh.triangleCount {
            let (a, b, c) = mesh.triangle(triangle)
            let normal = vectorCross(b - a, c - a)
            let doubleArea = vectorLength(normal)
            guard doubleArea > 0, doubleArea.isFinite else { continue }
            let area = doubleArea / 2
            let centroid = (a + b + c) / 3
            let isUp = normal.y / doubleArea >= minimumUp && centroid.y <= ceiling
            totalArea += area
            faces.append(Face(area: area, centroid: centroid, isUp: isUp))
            if isUp { histogram[bin(centroid.y, bounds.min.y, binWidth, binCount)] += area }
        }
        guard totalArea > 0 else { return nil }

        // The densest run of three bins.
        var best = -1
        var bestArea: Float = 0
        for index in 0..<binCount {
            let run = histogram[max(0, index - 1)...min(binCount - 1, index + 1)].reduce(0, +)
            if run > bestArea {
                bestArea = run
                best = index
            }
        }
        guard best >= 0 else { return nil }

        var area: Float = 0
        var weightedHeight: Float = 0
        var lower = SIMD2<Float>(repeating: .greatestFiniteMagnitude)
        var upper = SIMD2<Float>(repeating: -.greatestFiniteMagnitude)
        for face in faces where face.isUp && abs(bin(face.centroid.y, bounds.min.y, binWidth, binCount) - best) <= 1 {
            area += face.area
            weightedHeight += face.area * face.centroid.y
        }
        guard area > 0 else { return nil }
        let floor = weightedHeight / area

        // The span along X and Z of the floor's triangles (their vertices, not centroids).
        for triangle in 0..<mesh.triangleCount {
            let (a, b, c) = mesh.triangle(triangle)
            let normal = vectorCross(b - a, c - a)
            let doubleArea = vectorLength(normal)
            guard doubleArea > 0, doubleArea.isFinite, normal.y / doubleArea >= minimumUp else { continue }
            let centroidY = (a.y + b.y + c.y) / 3
            guard centroidY <= ceiling, abs(bin(centroidY, bounds.min.y, binWidth, binCount) - best) <= 1 else { continue }
            for point in [a, b, c] {
                lower = pointwiseMin(lower, SIMD2(point.x, point.z))
                upper = pointwiseMax(upper, SIMD2(point.x, point.z))
            }
        }
        let span = upper - lower
        let width = SIMD2(bounds.size.x, bounds.size.z)
        guard area >= minimumAreaShare * totalArea,
              span.x >= minimumSpan * width.x, span.y >= minimumSpan * width.y
        else { return nil }

        let margin = max(0.002, 3 * binWidth)
        let below = faces.reduce(Float(0)) { $1.centroid.y < floor - margin ? $0 + $1.area : $0 }
        guard below <= maximumAreaBelow * area else { return nil }
        return floor
    }

    private static func bin(_ y: Float, _ bottom: Float, _ width: Float, _ count: Int) -> Int {
        min(max(Int((y - bottom) / width), 0), count - 1)
    }
}
