import CoreGraphics
import CoreVideo
import Foundation
import FusionCore
import ImageIO
import Vision

/// One keyframe's segmentation from the models built into iOS and macOS: Vision's foreground
/// instance mask («subject lifting»: every salient thing, a label each) and, optionally, its person
/// segmentation. No download, the Neural Engine where there is one, nothing leaves the device.
/// The result is an `ObjectMask` in the keyframe's own orientation, ready for `ObjectCleanup`.
public struct ObjectSegmenter: Sendable {
    /// How a keyframe stored sideways (the phone held upright) reaches Vision.
    public enum Rotation: String, CaseIterable, Sendable {
        /// Turned upright here; Vision sees an upright picture (`.up`). The default.
        case upright
        /// As stored, with the EXIF orientation for Vision to apply.
        case visionOrientation
        /// As stored, sideways.
        case none
    }

    public struct Options: Sendable {
        public var rotation: Rotation
        /// Also run person segmentation (people are not the object, unless the object is one).
        public var people: Bool
        /// The longer side Vision gets, pixels.
        public var maxSide: Int

        public init(rotation: Rotation = .upright, people: Bool = true, maxSide: Int = 1024) {
            self.rotation = rotation
            self.people = people
            self.maxSide = maxSide
        }
    }

    /// Seconds per step.
    public struct Timing: Equatable, Sendable {
        public var turn: Double = 0
        public var foreground: Double = 0
        public var people: Double = 0

        public init() {}

        public static func + (lhs: Timing, rhs: Timing) -> Timing {
            var sum = lhs
            sum.turn += rhs.turn
            sum.foreground += rhs.foreground
            sum.people += rhs.people
            return sum
        }
    }

    public struct Segmentation: Sendable {
        /// In the keyframe's orientation, at the size asked for.
        public var mask: ObjectMask
        /// Vision's instance count and the size of its instance mask (upright when turned); 0 × 0
        /// when Vision returned no mask (nothing salient: the mask is then empty, of the picture's aspect).
        public var instances: Int
        public var visionWidth: Int
        public var visionHeight: Int
        public var timing: Timing
    }

    public enum Failure: Error, Equatable {
        /// The picture could not be turned or read.
        case picture
        /// Vision refused (always in the Simulator, where its models do not run): its message.
        case vision(String)
    }

    public var options: Options

    public init(options: Options = Options()) {
        self.options = options
    }

    /// Segments a keyframe (`image` in its own orientation, as stored; `orientation` how to turn it
    /// upright) into a mask of `maskWidth` × `maskHeight` in the keyframe's orientation.
    public func segment(_ image: CGImage, orientation: KeyframeOrientation, maskWidth: Int, maskHeight: Int) throws -> Segmentation {
        let clock = ContinuousClock()
        var timing = Timing()
        let input: CGImage
        let visionOrientation: CGImagePropertyOrientation
        switch options.rotation {
        case .upright:
            let start = clock.now
            guard let turned = KeyframePictures.turnedUpright(image, orientation: orientation, maxSide: options.maxSide) else {
                throw Failure.picture
            }
            timing.turn = Self.seconds(start.duration(to: clock.now))
            input = turned
            visionOrientation = .up
        case .visionOrientation:
            input = image
            visionOrientation = CGImagePropertyOrientation(rawValue: orientation.rawValue) ?? .up
        case .none:
            input = image
            visionOrientation = .up
        }

        let handler = VNImageRequestHandler(cgImage: input, orientation: visionOrientation, options: [:])
        let foreground = VNGenerateForegroundInstanceMaskRequest()
        var start = clock.now
        do {
            try handler.perform([foreground])
        } catch {
            throw Failure.vision(String(describing: error))
        }
        timing.foreground = Self.seconds(start.duration(to: clock.now))

        // Vision's grid: the upright picture's unless the picture went as stored.
        let turnedBack = options.rotation != .none
        let picture = turnedBack ? orientation.uprightSize(width: image.width, height: image.height) : (width: image.width, height: image.height)
        let labels: (width: Int, height: Int, values: [UInt8])
        var instances = 0
        var visionSize = (width: 0, height: 0)
        if let observation = foreground.results?.first, let read = Self.values(of: observation.instanceMask, scale: 1) {
            labels = read
            instances = observation.allInstances.count
            visionSize = (read.width, read.height)
        } else {
            // Nothing salient: an empty mask of the picture's aspect.
            let width = 256, height = max(1, 256 * picture.height / max(1, picture.width))
            labels = (width, height, [UInt8](repeating: 0, count: width * height))
        }

        var people: [UInt8]?
        if options.people {
            let person = VNGeneratePersonSegmentationRequest()
            person.qualityLevel = .balanced
            person.outputPixelFormat = kCVPixelFormatType_OneComponent8
            start = clock.now
            do {
                try handler.perform([person])
            } catch {
                throw Failure.vision(String(describing: error))
            }
            timing.people = Self.seconds(start.duration(to: clock.now))
            if let buffer = person.results?.first?.pixelBuffer, let read = Self.values(of: buffer, scale: 255),
               let channel = ObjectMask(width: read.width, height: read.height, instances: read.values) {
                people = channel.resampled(toWidth: labels.width, height: labels.height).instances
            }
        }

        guard let seen = ObjectMask(width: labels.width, height: labels.height, instances: labels.values, people: people) else {
            throw Failure.picture
        }
        let sensor = turnedBack ? ObjectMask(upright: seen, orientation: orientation) : seen
        return Segmentation(
            mask: sensor.resampled(toWidth: maskWidth, height: maskHeight), instances: instances,
            visionWidth: visionSize.width, visionHeight: visionSize.height, timing: timing)
    }

    /// A one-channel pixel buffer's values, rows top first. 8-bit values as they are; 32-bit floats
    /// times `scale` (1 for labels, 255 for a 0…1 confidence), rounded and clamped.
    static func values(of buffer: CVPixelBuffer, scale: Float) -> (width: Int, height: Int, values: [UInt8])? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        guard width > 0, height > 0, let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        var values = [UInt8](repeating: 0, count: width * height)
        switch CVPixelBufferGetPixelFormatType(buffer) {
        case kCVPixelFormatType_OneComponent8:
            for y in 0..<height {
                let row = base.advanced(by: y * rowBytes).assumingMemoryBound(to: UInt8.self)
                for x in 0..<width { values[y * width + x] = row[x] }
            }
        case kCVPixelFormatType_OneComponent32Float:
            for y in 0..<height {
                let row = base.advanced(by: y * rowBytes).assumingMemoryBound(to: Float.self)
                for x in 0..<width { values[y * width + x] = UInt8(min(255, max(0, (row[x] * scale).rounded()))) }
            }
        default:
            return nil
        }
        return (width, height, values)
    }

    static func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) * 1e-18
    }
}
