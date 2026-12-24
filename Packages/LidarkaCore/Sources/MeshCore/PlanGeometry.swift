import Foundation

/// A line of a plan, in meters on the sheet: x to the right, y up.
public struct PlanLine: Equatable, Sendable {
    public var points: [SIMD2<Double>]
    /// The last point joins the first (which is not repeated).
    public var isClosed: Bool

    public init(points: [SIMD2<Double>], isClosed: Bool) {
        self.points = points
        self.isClosed = isClosed
    }

    public var length: Double {
        var sum = zip(points, points.dropFirst()).reduce(0) { $0 + planDistance($1.0, $1.1) }
        if isClosed, let first = points.first, let last = points.last { sum += planDistance(last, first) }
        return sum
    }

    /// The enclosed area in square meters; 0 for an open line.
    public var area: Double {
        guard isClosed, points.count > 2 else { return 0 }
        var twice = 0.0
        var previous = points[points.count - 1]
        for point in points {
            twice += previous.x * point.y - point.x * previous.y
            previous = point
        }
        return abs(twice) / 2
    }

    /// The middle of the enclosed area (of the points, for an open line).
    public var centre: SIMD2<Double> {
        guard let first = points.first else { return .zero }
        var twice = 0.0, sum = SIMD2<Double>.zero
        if isClosed {
            var previous = points[points.count - 1] - first
            for point in points {
                let current = point - first
                let cross = previous.x * current.y - current.x * previous.y
                twice += cross
                sum += (previous + current) * cross
                previous = current
            }
        }
        guard abs(twice) > 1e-12 else {
            return points.reduce(.zero, +) / Double(points.count)
        }
        return first + sum / (3 * twice)
    }

    /// Fewer points, none further than `tolerance` from where the line was (Douglas–Peucker). A
    /// closed line is split at its two farthest points, so its corners survive.
    public func simplified(tolerance: Double) -> PlanLine {
        guard tolerance > 0, points.count > 2 else { return self }
        guard isClosed else {
            return PlanLine(points: Self.reduce(points, tolerance: tolerance), isClosed: false)
        }
        let anchor = Self.farthest(from: points[0], in: points)
        let opposite = Self.farthest(from: points[anchor], in: points)
        let (low, high) = (min(anchor, opposite), max(anchor, opposite))
        guard low < high else { return self }
        let first = Self.reduce(Array(points[low...high]), tolerance: tolerance)
        let second = Self.reduce(Array(points[high...]) + Array(points[...low]), tolerance: tolerance)
        let joined = Array(first.dropLast()) + Array(second.dropLast())
        return joined.count > 2 ? PlanLine(points: joined, isClosed: true) : self
    }

    private static func farthest(from point: SIMD2<Double>, in points: [SIMD2<Double>]) -> Int {
        points.indices.max { planDistance(points[$0], point) < planDistance(points[$1], point) } ?? 0
    }

    private static func reduce(_ points: [SIMD2<Double>], tolerance: Double) -> [SIMD2<Double>] {
        guard points.count > 2 else { return points }
        var keep = [Bool](repeating: false, count: points.count)
        keep[0] = true
        keep[points.count - 1] = true
        var spans = [(0, points.count - 1)]
        while let (from, to) = spans.popLast() {
            guard to - from > 1 else { continue }
            var worst = 0.0, index = from
            for candidate in (from + 1)..<to {
                let distance = distanceToSegment(points[candidate], points[from], points[to])
                if distance > worst { (worst, index) = (distance, candidate) }
            }
            guard worst > tolerance else { continue }
            keep[index] = true
            spans.append((from, index))
            spans.append((index, to))
        }
        return points.indices.filter { keep[$0] }.map { points[$0] }
    }

    private static func distanceToSegment(_ p: SIMD2<Double>, _ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Double {
        let ab = b - a
        let squared = (ab * ab).sum()
        guard squared > 0 else { return planDistance(p, a) }
        let t = min(max(((p - a) * ab).sum() / squared, 0), 1)
        return planDistance(p, a + ab * t)
    }
}

func planDistance(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Double {
    let d = a - b
    return (d * d).sum().squareRoot()
}

/// Joins segments that share an end (exactly the same key) into lines.
enum LineChain {
    /// `ends` are the two keys of each segment; the result lists keys in order along each line.
    static func join<Key: Hashable>(_ ends: [(Key, Key)]) -> [(keys: [Key], isClosed: Bool)] {
        var touching: [Key: [Int]] = [:]
        touching.reserveCapacity(ends.count)
        for (index, end) in ends.enumerated() {
            touching[end.0, default: []].append(index)
            touching[end.1, default: []].append(index)
        }
        var used = [Bool](repeating: false, count: ends.count)

        func next(from key: Key) -> Key? {
            guard let segment = touching[key]?.first(where: { !used[$0] }) else { return nil }
            used[segment] = true
            return ends[segment].0 == key ? ends[segment].1 : ends[segment].0
        }

        var lines: [(keys: [Key], isClosed: Bool)] = []
        for start in ends.indices where !used[start] {
            used[start] = true
            var forward = [ends[start].0, ends[start].1]
            while forward[forward.count - 1] != forward[0], let key = next(from: forward[forward.count - 1]) {
                forward.append(key)
            }
            if forward[forward.count - 1] == forward[0] {
                forward.removeLast()
                if forward.count > 2 { lines.append((forward, true)) }
                continue
            }
            var backward: [Key] = []
            while let key = next(from: backward.last ?? forward[0]) { backward.append(key) }
            lines.append((backward.reversed() + forward, false))
        }
        return lines
    }
}
