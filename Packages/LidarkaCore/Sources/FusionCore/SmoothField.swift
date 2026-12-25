import Foundation
import MeshCore

/// The smoothest solid through a set of surface samples: a signed distance on a grid, negative inside
/// (after Calakli and Taubin, "SSD: Smooth Signed Distance Surface Reconstruction", 2011).
///
/// It is zero at the samples, grows along their normals and bends as little as it can in between, so a
/// flat side stays flat between its edges and a gap closes smoothly. Solved coarse to fine by conjugate
/// gradients; at the finest grid the places that must stay empty push the surface back.
struct SmoothField {
    /// Points along each axis.
    let count: SIMD3<Int>
    let low: SIMD3<Float>
    let step: Float
    /// In steps.
    private(set) var values: [Float]

    /// How much bending costs against missing a sample.
    private static let stiffness: Float = 0.25

    static func solve(
        _ samples: [SilhouetteFit.Sample], low: SIMD3<Float>, high: SIMD3<Float>, step: Float,
        isAllowed: (SIMD3<Float>) -> Bool, isCancelled: () -> Bool = { false }
    ) -> SmoothField? {
        let size = high - low
        let cells = size / step
        // A thousand steps along an axis is far beyond what the solver takes.
        guard !samples.isEmpty, step > 0, min(size.x, size.y, size.z) > 0, max(cells.x, cells.y, cells.z) < 1_000 else { return nil }
        var field: SmoothField?
        for scale in [4, 2, 1] as [Float] {
            let step = step * scale
            let count = SIMD3(Int((size.x / step).rounded(.up)) + 2, Int((size.y / step).rounded(.up)) + 2, Int((size.z / step).rounded(.up)) + 2)
            guard count.x * count.y * count.z <= 6_000_000 else { return nil }
            var finer = SmoothField(count: count, low: low, step: step, values: [Float](repeating: 0, count: count.x * count.y * count.z))
            if let field {
                for z in 0..<count.z {
                    for y in 0..<count.y {
                        for x in 0..<count.x {
                            finer.values[finer.index(x, y, z)] = field.value(at: finer.position(x, y, z)) * field.step / step
                        }
                    }
                }
            }
            // What the coarser surface passes far from was a wrong match.
            let kept = field.map { field in samples.filter { abs(field.value(at: $0.position)) < 1.5 } } ?? samples
            let cells = finer.cells(kept)
            finer.relax(cells, empty: [], steps: scale == 4 ? 300 : scale == 2 ? 150 : 70, isCancelled: isCancelled)
            if scale == 1, !isCancelled() {
                // Points no outline allows but the surface took: they go outside.
                let isForbidden = finer.values.indices.map { !isAllowed(finer.position($0)) }
                for _ in 0..<3 {
                    let empty = finer.values.indices.filter { isForbidden[$0] && finer.values[$0] < 0.4 }
                    guard !empty.isEmpty else { break }
                    finer.relax(cells, empty: empty, steps: 40, isCancelled: isCancelled)
                }
            }
            guard !isCancelled() else { return nil }
            field = finer
        }
        return field
    }

    @inline(__always)
    private func index(_ x: Int, _ y: Int, _ z: Int) -> Int { (z * count.y + y) * count.x + x }

    private func position(_ x: Int, _ y: Int, _ z: Int) -> SIMD3<Float> { low + SIMD3(Float(x), Float(y), Float(z)) * step }

    private func position(_ index: Int) -> SIMD3<Float> {
        position(index % count.x, index / count.x % count.y, index / (count.x * count.y))
    }

    /// The cell a point is in and its place there, 0…1.
    private func locate(_ point: SIMD3<Float>) -> (cell: SIMD3<Int>, at: SIMD3<Float>) {
        let p = (point - low) / step
        let cell = SIMD3(
            min(count.x - 2, max(0, Int(p.x))), min(count.y - 2, max(0, Int(p.y))), min(count.z - 2, max(0, Int(p.z))))
        let at = p - SIMD3(Float(cell.x), Float(cell.y), Float(cell.z))
        return (cell, SIMD3(min(1, max(0, at.x)), min(1, max(0, at.y)), min(1, max(0, at.z))))
    }

    private func value(at point: SIMD3<Float>) -> Float {
        let (cell, at) = locate(point)
        var sum: Float = 0
        for corner in 0..<8 {
            sum += Self.share(corner, at) * values[index(cell.x + (corner & 1), cell.y + (corner >> 1 & 1), cell.z + (corner >> 2 & 1))]
        }
        return sum
    }

    @inline(__always)
    private static func share(_ corner: Int, _ at: SIMD3<Float>) -> Float {
        (corner & 1 == 1 ? at.x : 1 - at.x) * (corner & 2 == 2 ? at.y : 1 - at.y) * (corner & 4 == 4 ? at.z : 1 - at.z)
    }

    // MARK: Solving

    /// The samples of one grid cell as one.
    private struct Cell {
        var origin: Int
        var at: SIMD3<Float>
        var normal: SIMD3<Float>
        var weight: Float
        var slope: Float
    }

    private func cells(_ samples: [SilhouetteFit.Sample]) -> [Cell] {
        var sums: [Int: (at: SIMD3<Float>, normal: SIMD3<Float>, weight: Float, slope: Float)] = [:]
        for sample in samples {
            let (cell, at) = locate(sample.position)
            let origin = index(cell.x, cell.y, cell.z)
            var sum = sums[origin] ?? (.zero, .zero, 0, 0)
            sum.at += sample.weight * at
            sum.normal += sample.slope * sample.normal
            sum.weight += sample.weight
            sum.slope += sample.slope
            sums[origin] = sum
        }
        return sums.sorted { $0.key < $1.key }.compactMap { origin, sum in
            guard sum.weight > 0, sum.slope > 0 else { return nil }
            return Cell(
                origin: origin, at: sum.at / sum.weight, normal: sum.normal / sum.slope, weight: min(1, sum.weight), slope: min(1, sum.slope))
        }
    }

    private mutating func relax(_ cells: [Cell], empty: [Int], steps: Int, isCancelled: () -> Bool) {
        let nx = count.x, ny = count.y, nz = count.z, row = nx, layer = nx * ny
        let corners = (0..<8).map { ($0 & 1) + ($0 >> 1 & 1) * row + ($0 >> 2 & 1) * layer }
        let shares = cells.map { cell in (0..<8).map { Self.share($0, cell.at) } }.flatMap { $0 }
        let total = values.count
        let emptyWeight: Float = 0.5, stiffness = Self.stiffness

        /// Aᵀ W A applied to `x`, and with `right` the samples' own part Aᵀ W b.
        func apply(_ x: UnsafeBufferPointer<Float>, into y: UnsafeMutableBufferPointer<Float>) {
            for i in 0..<total { y[i] = 0 }
            // Bending: second differences along the axes and across them.
            for z in 0..<nz {
                for yy in 0..<ny {
                    let start = (z * ny + yy) * nx
                    for i in (start + 1)..<(start + nx - 1) {
                        let d = stiffness * (x[i - 1] - 2 * x[i] + x[i + 1])
                        y[i - 1] += d
                        y[i] -= 2 * d
                        y[i + 1] += d
                    }
                    if yy > 0, yy < ny - 1 {
                        for i in start..<(start + nx) {
                            let d = stiffness * (x[i - row] - 2 * x[i] + x[i + row])
                            y[i - row] += d
                            y[i] -= 2 * d
                            y[i + row] += d
                        }
                    }
                    if z > 0, z < nz - 1 {
                        for i in start..<(start + nx) {
                            let d = stiffness * (x[i - layer] - 2 * x[i] + x[i + layer])
                            y[i - layer] += d
                            y[i] -= 2 * d
                            y[i + layer] += d
                        }
                    }
                    func across(_ a: Int, _ b: Int, _ range: Range<Int>) {
                        for i in range {
                            let d = 2 * stiffness * (x[i] - x[i + a] - x[i + b] + x[i + a + b])
                            y[i] += d
                            y[i + a] -= d
                            y[i + b] -= d
                            y[i + a + b] += d
                        }
                    }
                    if yy < ny - 1 { across(1, row, start..<(start + nx - 1)) }
                    if z < nz - 1 { across(1, layer, start..<(start + nx - 1)) }
                    if yy < ny - 1, z < nz - 1 { across(row, layer, start..<(start + nx)) }
                }
            }
            for (c, cell) in cells.enumerated() {
                var value: Float = 0, slope = SIMD3<Float>.zero
                for k in 0..<8 {
                    let v = x[cell.origin + corners[k]]
                    value += shares[8 * c + k] * v
                    slope += SIMD3(k & 1 == 1 ? v : -v, k & 2 == 2 ? v : -v, k & 4 == 4 ? v : -v)
                }
                value *= cell.weight
                // The mean of the four edges along each axis.
                slope *= 0.25 * 0.25 * cell.slope
                for k in 0..<8 {
                    y[cell.origin + corners[k]] += shares[8 * c + k] * value
                        + (k & 1 == 1 ? slope.x : -slope.x) + (k & 2 == 2 ? slope.y : -slope.y) + (k & 4 == 4 ? slope.z : -slope.z)
                }
            }
            for i in empty { y[i] += emptyWeight * x[i] }
        }

        var right = [Float](repeating: 0, count: total)
        for cell in cells {
            let slope = cell.normal * 0.25 * cell.slope
            for k in 0..<8 {
                right[cell.origin + corners[k]] += (k & 1 == 1 ? slope.x : -slope.x) + (k & 2 == 2 ? slope.y : -slope.y)
                    + (k & 4 == 4 ? slope.z : -slope.z)
            }
        }
        for i in empty { right[i] += emptyWeight * 0.5 }

        var image = [Float](repeating: 0, count: total)
        values.withUnsafeBufferPointer { x in image.withUnsafeMutableBufferPointer { apply(x, into: $0) } }
        var residual = zip(right, image).map { $0 - $1 }
        var direction = residual
        var energy = residual.reduce(0.0) { $0 + Double($1) * Double($1) }
        let enough = energy * 1e-9
        for step in 0..<steps where energy > enough && energy > 0 {
            if step % 10 == 0, isCancelled() { return }
            direction.withUnsafeBufferPointer { x in image.withUnsafeMutableBufferPointer { apply(x, into: $0) } }
            var slope = 0.0
            for i in 0..<total { slope += Double(direction[i]) * Double(image[i]) }
            guard slope > 0 else { return }
            let alpha = Float(energy / slope)
            var next = 0.0
            for i in 0..<total {
                values[i] += alpha * direction[i]
                residual[i] -= alpha * image[i]
                next += Double(residual[i]) * Double(residual[i])
            }
            let beta = Float(next / energy)
            for i in 0..<total { direction[i] = residual[i] + beta * direction[i] }
            energy = next
        }
    }

    // MARK: The surface

    /// Where the field is zero, by marching cubes; the grid's edge counts as outside.
    func mesh() -> TriangleMesh? {
        var positions: [SIMD3<Float>] = [], indices: [UInt32] = []
        var cuts: [Int: UInt32] = [:]
        func value(_ x: Int, _ y: Int, _ z: Int) -> Float {
            let isEdge = x == 0 || y == 0 || z == 0 || x == count.x - 1 || y == count.y - 1 || z == count.z - 1
            let own = values[index(x, y, z)]
            return isEdge ? max(0.5, own) : own
        }
        for z in 0..<(count.z - 1) {
            for y in 0..<(count.y - 1) {
                for x in 0..<(count.x - 1) {
                    var pattern = 0
                    for corner in 0..<8 where value(x + (corner & 1), y + (corner >> 1 & 1), z + (corner >> 2 & 1)) < 0 { pattern |= 1 << corner }
                    guard pattern != 0, pattern != 255 else { continue }
                    func vertex(_ edge: Int) -> UInt32 {
                        let (a, b) = MarchingCubes.edgeCorners[edge]
                        let from = SIMD3(x + (a & 1), y + (a >> 1 & 1), z + (a >> 2 & 1))
                        let to = SIMD3(x + (b & 1), y + (b >> 1 & 1), z + (b >> 2 & 1))
                        let key = index(from.x, from.y, from.z) * 3 + edge / 4
                        if let known = cuts[key] { return known }
                        let start = value(from.x, from.y, from.z), end = value(to.x, to.y, to.z)
                        let t = min(0.999, max(0.001, start / (start - end)))
                        let p = position(from.x, from.y, from.z)
                        positions.append(p + (position(to.x, to.y, to.z) - p) * t)
                        let new = UInt32(positions.count - 1)
                        cuts[key] = new
                        return new
                    }
                    for (a, b, c) in MarchingCubes.triangles[pattern] {
                        indices.append(vertex(a))
                        indices.append(vertex(b))
                        indices.append(vertex(c))
                    }
                }
            }
        }
        return try? TriangleMesh(positions: positions, indices: indices)
    }
}
