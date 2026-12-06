import Foundation
import MeshCore

/// One keyframe's segmentation for the object cleanup (spike S-AI-2): which instance every pixel
/// belongs to and, optionally, how likely it is a person. Rows top first, in the keyframe's own
/// (sensor) orientation, covering the whole keyframe at any resolution of the same aspect.
///
/// On Apple platforms the labels are Vision's foreground instance mask (0 background, 1… instances)
/// and the people channel its person segmentation; the core never sees Vision.
public struct ObjectMask: Equatable, Sendable {
    public var width: Int
    public var height: Int
    /// 0 background, 1… one label per instance (labels are per keyframe: instance 1 here is not
    /// instance 1 in another keyframe).
    public var instances: [UInt8]
    /// Person, 0…255 per pixel, or nil.
    public var people: [UInt8]?

    /// nil unless the size is positive and the channels hold `width * height` values.
    public init?(width: Int, height: Int, instances: [UInt8], people: [UInt8]? = nil) {
        guard width > 0, height > 0, instances.count == width * height,
              people.map({ $0.count == width * height }) ?? true else { return nil }
        self.width = width
        self.height = height
        self.instances = instances
        self.people = people
    }

    @inline(__always)
    public func label(at pixel: SIMD2<Int>) -> UInt8 {
        guard pixel.x >= 0, pixel.y >= 0, pixel.x < width, pixel.y < height else { return 0 }
        return instances[pixel.y * width + pixel.x]
    }

    /// The labels that occur, background excluded, with their pixel counts.
    public var instanceAreas: [UInt8: Int] {
        var areas: [UInt8: Int] = [:]
        for label in instances where label != 0 { areas[label, default: 0] += 1 }
        return areas
    }

    /// How many distinct instance labels occur (background excluded).
    public var instanceCount: Int {
        var present = [Bool](repeating: false, count: 256)
        var count = 0
        for label in instances where label != 0 && !present[Int(label)] {
            present[Int(label)] = true
            count += 1
        }
        return count
    }

    /// A mask made on the keyframe turned upright (`orientation` says how it was turned, see
    /// `KeyframeOrientation`) brought back to the keyframe's own orientation. Segmentation models
    /// are trained on upright photos; keyframes keep the sensor's landscape however the phone was held.
    public init(upright: ObjectMask, orientation: KeyframeOrientation) {
        let size = orientation.sensorSize(uprightWidth: upright.width, uprightHeight: upright.height)
        width = size.width
        height = size.height
        instances = orientation.toSensor(upright.instances, uprightWidth: upright.width, uprightHeight: upright.height)
        people = upright.people.map { orientation.toSensor($0, uprightWidth: upright.width, uprightHeight: upright.height) }
    }

    /// Nearest-neighbour resampling to another grid of the same picture.
    public func resampled(toWidth newWidth: Int, height newHeight: Int) -> ObjectMask {
        guard newWidth > 0, newHeight > 0, newWidth != width || newHeight != height else { return self }
        var map = [Int](repeating: 0, count: newWidth * newHeight)
        for y in 0..<newHeight {
            let sy = Swift.min(height - 1, Int((Float(y) + 0.5) * Float(height) / Float(newHeight)))
            for x in 0..<newWidth {
                let sx = Swift.min(width - 1, Int((Float(x) + 0.5) * Float(width) / Float(newWidth)))
                map[y * newWidth + x] = sy * width + sx
            }
        }
        return ObjectMask(
            width: newWidth, height: newHeight, instances: map.map { instances[$0] },
            people: people.map { channel in map.map { channel[$0] } })!
    }
}

extension KeyframeOrientation {
    /// The upright picture's size for a keyframe of `width` × `height`.
    public func uprightSize(width: Int, height: Int) -> (width: Int, height: Int) {
        switch self {
        case .up, .down: (width, height)
        case .left, .right: (height, width)
        }
    }

    func sensorSize(uprightWidth: Int, uprightHeight: Int) -> (width: Int, height: Int) {
        uprightSize(width: uprightWidth, height: uprightHeight)
    }

    /// Where keyframe pixel (x, y) lands in the upright picture (EXIF: `.right` is turned a quarter
    /// clockwise, `.left` a quarter counter-clockwise, `.down` half a turn).
    @inline(__always)
    public func uprightPixel(x: Int, y: Int, width: Int, height: Int) -> (x: Int, y: Int) {
        switch self {
        case .up: (x, y)
        case .down: (width - 1 - x, height - 1 - y)
        case .right: (height - 1 - y, x)
        case .left: (y, width - 1 - x)
        }
    }

    /// Pixels of a keyframe (`width` × `height`, one value each) turned upright.
    public func toUpright<Value>(_ values: [Value], width: Int, height: Int) -> [Value] {
        guard self != .up, let first = values.first else { return values }
        let size = uprightSize(width: width, height: height)
        var result = [Value](repeating: first, count: values.count)
        for y in 0..<height {
            for x in 0..<width {
                let p = uprightPixel(x: x, y: y, width: width, height: height)
                result[p.y * size.width + p.x] = values[y * width + x]
            }
        }
        return result
    }

    /// The inverse of `toUpright`: pixels of the upright picture back in the keyframe's orientation.
    public func toSensor<Value>(_ values: [Value], uprightWidth: Int, uprightHeight: Int) -> [Value] {
        guard self != .up, let first = values.first else { return values }
        let size = sensorSize(uprightWidth: uprightWidth, uprightHeight: uprightHeight)
        var result = [Value](repeating: first, count: values.count)
        for y in 0..<size.height {
            for x in 0..<size.width {
                let p = uprightPixel(x: x, y: y, width: size.width, height: size.height)
                result[y * size.width + x] = values[p.y * uprightWidth + p.x]
            }
        }
        return result
    }
}

extension RGBAImage {
    /// The picture turned upright (see `KeyframeOrientation`).
    public func turnedUpright(_ orientation: KeyframeOrientation) -> RGBAImage {
        guard orientation != .up else { return self }
        let size = orientation.uprightSize(width: width, height: height)
        let texels = (0..<(width * height)).map { i in
            SIMD4(pixels[i * 4], pixels[i * 4 + 1], pixels[i * 4 + 2], pixels[i * 4 + 3])
        }
        let turned = orientation.toUpright(texels, width: width, height: height)
        var bytes = [UInt8](repeating: 0, count: turned.count * 4)
        for (i, texel) in turned.enumerated() {
            bytes[i * 4] = texel.x
            bytes[i * 4 + 1] = texel.y
            bytes[i * 4 + 2] = texel.z
            bytes[i * 4 + 3] = texel.w
        }
        return RGBAImage(width: size.width, height: size.height, pixels: bytes)!
    }
}
