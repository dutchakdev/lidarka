/// A small grey picture, the brightness of a camera frame: enough to tell how far the view has moved.
public struct LumaGrid: Equatable, Sendable {
    public let width: Int
    public let height: Int
    /// Rows from the top, any scale.
    public let values: [Float]

    public init?(width: Int, height: Int, values: [Float]) {
        guard width >= 8, height >= 8, values.count == width * height else { return nil }
        self.width = width
        self.height = height
        self.values = values
    }

    /// A bare wall, the sky: nothing in it to tell one view from another by. Noise stays below this.
    public var isPlain: Bool {
        let mean = values.reduce(0, +) / Float(values.count)
        guard mean > 0 else { return true }
        let detail = detail
        return (detail.reduce(0) { $0 + $1 * $1 } / Float(detail.count)).squareRoot() < 0.012 * mean
    }

    /// Without slow changes of brightness, so light and exposure don't count as likeness.
    var detail: [Float] {
        let radius = max(width, height) / 10
        func blur(_ source: [Float], along: Int, across: Int, step: Int, stride: Int) -> [Float] {
            var result = source
            for line in 0..<across {
                for place in 0..<along {
                    let low = max(place - radius, 0), high = min(place + radius, along - 1)
                    var sum: Float = 0
                    for other in low...high { sum += source[line * stride + other * step] }
                    result[line * stride + place * step] = sum / Float(high - low + 1)
                }
            }
            return result
        }
        let rows = blur(values, along: width, across: height, step: 1, stride: width)
        let smooth = blur(rows, along: height, across: width, step: width, stride: 1)
        return zip(values, smooth).map { $0 - $1 }
    }
}

/// How much of one picture is on another taken after a small move.
public enum PhotoOverlap {
    /// Less alike than this is not the same thing in both.
    static let likeness: Float = 0.45

    /// The share of `last` still in view, 0...1; nil when no shift makes the two alike.
    public static func share(of last: LumaGrid, in current: LumaGrid) -> Double? {
        guard last.width == current.width, last.height == current.height else { return nil }
        let (width, height) = (last.width, last.height)
        let a = last.detail, b = current.detail
        var best: (likeness: Float, x: Int, y: Int) = (0, 0, 0)
        a.withUnsafeBufferPointer { a in
            b.withUnsafeBufferPointer { b in
                for y in -(height * 2 / 5)...(height * 2 / 5) {
                    for x in -(width * 7 / 10)...(width * 7 / 10) {
                        var ab: Float = 0, aa: Float = 0, bb: Float = 0
                        for row in max(0, -y)..<min(height, height - y) {
                            let from = row * width, to = (row + y) * width + x
                            for column in max(0, -x)..<min(width, width - x) {
                                let p = a[from + column], q = b[to + column]
                                ab += p * q
                                aa += p * p
                                bb += q * q
                            }
                        }
                        guard aa > 0, bb > 0 else { continue }
                        let likeness = ab / (aa * bb).squareRoot()
                        if likeness > best.likeness { best = (likeness, x, y) }
                    }
                }
            }
        }
        guard best.likeness >= likeness else { return nil }
        return (1 - Double(abs(best.x)) / Double(width)) * (1 - Double(abs(best.y)) / Double(height))
    }
}
