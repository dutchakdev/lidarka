import CoreGraphics
import Foundation
import FusionCore
import MeshCore

/// «Лише об'єкт» on a Quick LiDAR scan: the capture's keyframes through Vision (`ObjectSegmenter`),
/// then `ObjectCleanup` on the model. Synchronous and slow (Vision on every keyframe): call it off
/// the main actor. The model must be in the capture's world axes (the scan's own model, not a
/// scaled edit): `depthAgreement` checks it first.
public enum ObjectCleanupRunner {
    public struct Options: Sendable {
        public var segmenter: ObjectSegmenter.Options
        /// The masks' grid (the LiDAR's by default).
        public var maskWidth: Int
        public var maskHeight: Int
        public var cleanup: ObjectCleanup.Options
        /// A model farther than this from its LiDAR frames (median, metres) is not this capture's.
        public var maxDisagreement: Float

        public init(
            segmenter: ObjectSegmenter.Options = .init(), maskWidth: Int = 256, maskHeight: Int = 192,
            cleanup: ObjectCleanup.Options = .init(), maxDisagreement: Float = 0.03
        ) {
            self.segmenter = segmenter
            self.maskWidth = maskWidth
            self.maskHeight = maskHeight
            self.cleanup = cleanup
            self.maxDisagreement = maxDisagreement
        }
    }

    public struct Outcome: Sendable {
        public var result: ObjectCleanup.Result
        public var keyframes: Int
        /// Keyframes Vision found nothing in.
        public var emptyKeyframes: Int
        /// Seconds: reading the capture, decoding the JPEGs, Vision's steps (summed), the cleanup.
        public var readSeconds: Double
        public var decodeSeconds: Double
        public var vision: ObjectSegmenter.Timing
        public var cleanupSeconds: Double
        /// Vision's instance mask size (the first keyframe's).
        public var visionWidth: Int
        public var visionHeight: Int
        /// The model against the LiDAR (median, metres).
        public var depthAgreement: Float?
    }

    public enum Failure: Error, Equatable {
        case noCapture
        case noKeyframes
        /// The model does not sit on the capture (median metres).
        case misaligned(Float)
        case segmentation(ObjectSegmenter.Failure)
    }

    public static func run(
        captureDirectory: URL, mesh: TriangleMesh, target: ObjectCleanup.Target? = nil, options: Options = Options(),
        progress: (@Sendable (Int, Int) -> Void)? = nil
    ) throws -> Outcome {
        let clock = ContinuousClock()
        var start = clock.now
        guard let reader = try? LidarCaptureReader(captureDirectory: captureDirectory) else { throw Failure.noCapture }
        let keyframes = (try? reader.textureKeyframes()) ?? []
        guard !keyframes.isEmpty else { throw Failure.noKeyframes }
        let poses = keyframes.map(\.keyframe.cameraToWorld)
        let readSeconds = ObjectSegmenter.seconds(start.duration(to: clock.now))

        // The model must be this capture's.
        let cameras = keyframes.map { ObjectCleanupView(
            cameraToWorld: $0.keyframe.cameraToWorld, intrinsics: $0.keyframe.intrinsics,
            mask: ObjectMask(width: 1, height: 1, instances: [0])!, depth: $0.keyframe.depth) }
        let agreement = ObjectCleanup.depthAgreement(mesh, views: cameras)
        if let agreement, agreement > options.maxDisagreement { throw Failure.misaligned(agreement) }

        let segmenter = ObjectSegmenter(options: options.segmenter)
        var views: [ObjectCleanupView] = []
        var decodeSeconds = 0.0, vision = ObjectSegmenter.Timing(), empty = 0
        var visionSize = (width: 0, height: 0)
        for (index, entry) in keyframes.enumerated() {
            progress?(index, keyframes.count)
            start = clock.now
            guard let image = KeyframePictures.decode(entry.image, maxSide: options.segmenter.maxSide) else { continue }
            decodeSeconds += ObjectSegmenter.seconds(start.duration(to: clock.now))
            let orientation = KeyframeOrientation.thumbnail(poses: poses, index: index)
            let segmentation: ObjectSegmenter.Segmentation
            do {
                segmentation = try segmenter.segment(image, orientation: orientation, maskWidth: options.maskWidth, maskHeight: options.maskHeight)
            } catch let failure as ObjectSegmenter.Failure {
                throw Failure.segmentation(failure)
            }
            vision = vision + segmentation.timing
            if segmentation.instances == 0 { empty += 1 }
            if visionSize.width == 0 { visionSize = (segmentation.visionWidth, segmentation.visionHeight) }
            views.append(ObjectCleanupView(
                cameraToWorld: entry.keyframe.cameraToWorld, intrinsics: entry.keyframe.intrinsics,
                mask: segmentation.mask, depth: entry.keyframe.depth))
        }
        progress?(keyframes.count, keyframes.count)

        start = clock.now
        let focus = reader.info.bounds.map { ($0.min + $0.max) / 2 }
        let result = ObjectCleanup.clean(mesh, views: views, target: target ?? .automatic(focus: focus), options: options.cleanup)
        return Outcome(
            result: result, keyframes: views.count, emptyKeyframes: empty, readSeconds: readSeconds,
            decodeSeconds: decodeSeconds, vision: vision, cleanupSeconds: ObjectSegmenter.seconds(start.duration(to: clock.now)),
            visionWidth: visionSize.width, visionHeight: visionSize.height, depthAgreement: agreement)
    }
}
