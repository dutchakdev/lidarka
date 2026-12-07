import CoreGraphics
import Foundation
import FusionCore
import MeshCore

/// «Вирізати предмет» on a Quick LiDAR scan: the capture's keyframes through Vision (`ObjectSegmenter`),
/// then `ObjectCleanup` on the model. Synchronous and slow (Vision on every keyframe): call it off
/// the main actor. Cancellable: inside a task, a cancel stops it at the next keyframe with
/// `CancellationError`. The model must be in the capture's world axes (the scan's own model, not a
/// scaled edit): `depthAgreement` checks it first. The outcome carries the «AI-обробка» route
/// (`AIProcessingKind`): whether the scan is of an object at all.
public enum ObjectCleanupRunner {
    public struct Options: Sendable {
        public var segmenter: ObjectSegmenter.Options
        /// The masks' grid (the LiDAR's by default).
        public var maskWidth: Int
        public var maskHeight: Int
        public var cleanup: ObjectCleanup.Options
        /// A model farther than this from its LiDAR frames (median, metres) is not this capture's.
        public var maxDisagreement: Float
        /// The route chosen by hand (the lab); nil: the rules decide.
        public var route: AIProcessingKind?

        public init(
            segmenter: ObjectSegmenter.Options = .init(), maskWidth: Int = 256, maskHeight: Int = 192,
            cleanup: ObjectCleanup.Options = .init(), maxDisagreement: Float = 0.03, route: AIProcessingKind? = nil
        ) {
            self.segmenter = segmenter
            self.maskWidth = maskWidth
            self.maskHeight = maskHeight
            self.cleanup = cleanup
            self.maxDisagreement = maxDisagreement
            self.route = route
        }
    }

    /// A keyframe that went through Vision, in the cleanup's views' order: what the lab saves to
    /// replay the run (`ObjectCleanupLabRun`).
    public struct Keyframe: Sendable {
        /// Relative to the capture folder: `images/kf-000001.jpg`.
        public var image: String
        /// How it was turned upright for Vision.
        public var orientation: KeyframeOrientation
        /// Vision's instance count.
        public var instances: Int
        /// The mask the cleanup used (keyframe orientation, the masks' grid).
        public var mask: ObjectMask
    }

    public struct Outcome: Sendable {
        public var result: ObjectCleanup.Result
        /// Keyframes segmented (the cleanup's views), and in the capture.
        public var keyframes: Int
        public var captureKeyframes: Int
        /// Keyframes Vision found nothing in.
        public var emptyKeyframes: Int
        /// Seconds: reading the capture, decoding the JPEGs, Vision's steps (summed), the cleanup.
        public var readSeconds: Double
        public var decodeSeconds: Double
        public var vision: ObjectSegmenter.Timing
        public var cleanupSeconds: Double
        /// Vision's instance mask size (the first keyframe it returned one for; 0 × 0 when none).
        public var visionWidth: Int
        public var visionHeight: Int
        /// The model against the LiDAR (median, metres).
        public var depthAgreement: Float?
        /// The target the cleanup was given: the caller's, else the «Обмежити» box's centre, else automatic.
        public var target: ObjectCleanup.Target
        /// Per view: its keyframe and mask.
        public var segmented: [Keyframe]
        /// Object or space, and why; seconds it took (rendering the kept part into every view).
        public var route: AIProcessingKind.Decision
        public var routeSeconds: Double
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
        var segmented: [Keyframe] = []
        var decodeSeconds = 0.0, vision = ObjectSegmenter.Timing(), empty = 0
        var visionSize = (width: 0, height: 0)
        for (index, entry) in keyframes.enumerated() {
            try Task.checkCancellation()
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
            if visionSize.width == 0, segmentation.visionWidth > 0 {
                visionSize = (segmentation.visionWidth, segmentation.visionHeight)
            }
            views.append(ObjectCleanupView(
                cameraToWorld: entry.keyframe.cameraToWorld, intrinsics: entry.keyframe.intrinsics,
                mask: segmentation.mask, depth: entry.keyframe.depth))
            segmented.append(Keyframe(
                image: entry.image.pathComponents.suffix(2).joined(separator: "/"), orientation: orientation,
                instances: segmentation.instances, mask: segmentation.mask))
        }
        progress?(keyframes.count, keyframes.count)
        try Task.checkCancellation()

        start = clock.now
        let box = reader.info.bounds.map { ObjectCleanup.Target.limitBox(center: ($0.min + $0.max) / 2) }
        let chosen: ObjectCleanup.Target = target ?? box ?? .automatic(focus: nil)
        let result = ObjectCleanup.clean(mesh, views: views, target: chosen, options: options.cleanup)
        let cleanupSeconds = ObjectSegmenter.seconds(start.duration(to: clock.now))
        try Task.checkCancellation()
        start = clock.now
        let route = AIProcessingKind.decide(mesh: mesh, views: views, result: result, options: options.cleanup, override: options.route)
        return Outcome(
            result: result, keyframes: views.count, captureKeyframes: keyframes.count, emptyKeyframes: empty,
            readSeconds: readSeconds, decodeSeconds: decodeSeconds, vision: vision, cleanupSeconds: cleanupSeconds,
            visionWidth: visionSize.width, visionHeight: visionSize.height, depthAgreement: agreement,
            target: chosen, segmented: segmented, route: route, routeSeconds: ObjectSegmenter.seconds(start.duration(to: clock.now)))
    }
}
