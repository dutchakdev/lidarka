import CoreGraphics
import CoreVideo
import Foundation
import FusionCore
import Vision

/// The space cleanup's people (spike S-AI-3): Vision's person segmentation of a keyframe, the model
/// built into iOS and macOS (no download, nothing leaves the device). The result is an `ObjectMask`
/// with only the people channel (0…255), in the keyframe's own orientation, ready for `SpaceCleanup`.
public struct PersonSegmenter: Sendable {
    public struct Options: Sendable {
        /// The longer side Vision gets, pixels.
        public var maxSide: Int
        public var quality: VNGeneratePersonSegmentationRequest.QualityLevel

        public init(maxSide: Int = 1024, quality: VNGeneratePersonSegmentationRequest.QualityLevel = .balanced) {
            self.maxSide = maxSide
            self.quality = quality
        }

        /// For the lab's run: `person segmentation (balanced, 1024 px)`.
        public var name: String {
            let level = switch quality {
            case .fast: "fast"
            case .balanced: "balanced"
            case .accurate: "accurate"
            @unknown default: "other"
            }
            return "Vision person segmentation (\(level), \(maxSide) px)"
        }
    }

    public struct Segmentation: Sendable {
        /// People only (`instances` all 0), keyframe orientation, the size asked for.
        public var mask: ObjectMask
        /// Pixels of `mask` at least half a person.
        public var personPixels: Int
        public var turnSeconds: Double
        public var peopleSeconds: Double
    }

    public var options: Options

    public init(options: Options = Options()) {
        self.options = options
    }

    /// Segments a keyframe (`image` as stored; `orientation` how to turn it upright) into a mask of
    /// `maskWidth` × `maskHeight` in the keyframe's orientation.
    public func segment(_ image: CGImage, orientation: KeyframeOrientation, maskWidth: Int, maskHeight: Int) throws -> Segmentation {
        let clock = ContinuousClock()
        var start = clock.now
        guard let upright = KeyframePictures.turnedUpright(image, orientation: orientation, maxSide: options.maxSide) else {
            throw ObjectSegmenter.Failure.picture
        }
        let turnSeconds = ObjectSegmenter.seconds(start.duration(to: clock.now))
        let request = VNGeneratePersonSegmentationRequest()
        request.qualityLevel = options.quality
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8
        start = clock.now
        do {
            try VNImageRequestHandler(cgImage: upright, orientation: .up, options: [:]).perform([request])
        } catch {
            throw ObjectSegmenter.Failure.vision(String(describing: error))
        }
        let peopleSeconds = ObjectSegmenter.seconds(start.duration(to: clock.now))
        let read: (width: Int, height: Int, values: [UInt8])
        if let buffer = request.results?.first?.pixelBuffer, let values = ObjectSegmenter.values(of: buffer, scale: 255) {
            read = values
        } else {
            // No result: nobody, a mask of the upright picture's aspect.
            let width = 256, height = max(1, 256 * upright.height / max(1, upright.width))
            read = (width, height, [UInt8](repeating: 0, count: width * height))
        }
        guard let seen = ObjectMask(
            width: read.width, height: read.height, instances: [UInt8](repeating: 0, count: read.values.count), people: read.values)
        else { throw ObjectSegmenter.Failure.picture }
        let mask = ObjectMask(upright: seen, orientation: orientation).resampled(toWidth: maskWidth, height: maskHeight)
        return Segmentation(
            mask: mask, personPixels: mask.people?.filter { $0 >= 128 }.count ?? 0, turnSeconds: turnSeconds,
            peopleSeconds: peopleSeconds)
    }
}
