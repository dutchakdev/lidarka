/// Where the thing a camera points at is in the picture, from one segmentation: what the photo camera's
/// hints and its focus go by.
public struct ObjectFraming: Equatable, Sendable {
    /// The middle of the thing's box and the box's size, as shares of the picture (0…1, rows top first).
    public var middle: SIMD2<Double>
    public var size: SIMD2<Double>
    /// The mean of its pixels: more surely on the thing than the box's middle.
    public var centroid: SIMD2<Double>

    /// How far the thing's middle is from the picture's: 0 in the middle, 1 at an edge.
    public var offset: Double { max(abs(middle.x - 0.5), abs(middle.y - 0.5)) * 2 }

    /// The instance nearest to the picture's middle; the larger one of two there. nil without instances.
    public init?(_ mask: ObjectMask) {
        struct Instance {
            var low = SIMD2(Int.max, Int.max), high = SIMD2(Int.min, Int.min), sum = SIMD2(0, 0)
            var count = 0, distance = Int.max
        }
        var instances: [UInt8: Instance] = [:]
        for y in 0..<mask.height {
            for x in 0..<mask.width {
                let label = mask.instances[y * mask.width + x]
                guard label != 0 else { continue }
                var it = instances[label] ?? Instance()
                it.low = SIMD2(min(it.low.x, x), min(it.low.y, y))
                it.high = SIMD2(max(it.high.x, x), max(it.high.y, y))
                it.sum = SIMD2(it.sum.x + x, it.sum.y + y)
                it.count += 1
                let dx = 2 * x + 1 - mask.width, dy = 2 * y + 1 - mask.height
                it.distance = min(it.distance, dx * dx + dy * dy)
                instances[label] = it
            }
        }
        // Crumbs of a segmentation aren't things.
        let least = max(1, mask.instances.count / 1000)
        // The middle a twentieth of the picture wide: whatever reaches into it is there.
        let reach = min(mask.width, mask.height) / 10
        guard let thing = instances.values.filter({ $0.count >= least }).min(by: { a, b in
            let nearA = max(a.distance, reach * reach), nearB = max(b.distance, reach * reach)
            return nearA == nearB ? a.count > b.count : nearA < nearB
        }) else { return nil }
        let whole = SIMD2(Double(mask.width), Double(mask.height))
        let low = SIMD2(Double(thing.low.x), Double(thing.low.y)) / whole
        let high = SIMD2(Double(thing.high.x + 1), Double(thing.high.y + 1)) / whole
        middle = (low + high) / 2
        size = high - low
        centroid = (SIMD2(Double(thing.sum.x), Double(thing.sum.y)) / Double(thing.count) + 0.5) / whole
    }
}
