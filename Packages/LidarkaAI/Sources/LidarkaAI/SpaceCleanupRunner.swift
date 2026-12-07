import CoreGraphics
import Foundation
import FusionCore
import MeshCore

/// «AI-обробка» of a room (spike S-AI-3) on a Quick LiDAR scan: the capture's keyframes through
/// Vision's person segmentation (`PersonSegmenter`), ARKit's classified mesh when the capture
/// recorded one, then `SpaceCleanup` on the model. Synchronous and slow (Vision on every keyframe):
/// call it off the main actor. Cancellable: inside a task, a cancel stops it at the next keyframe
/// with `CancellationError`. The model must be in the capture's world axes (the scan's own model):
/// `depthAgreement` checks it first. Vision failing (the Simulator) is not fatal: the cleanup runs
/// without people, and `visionError` says why.
///
/// «AI-обробка» runs `ObjectCleanupRunner` first; when its route is a space, the masks it made carry
/// Vision's person channel already (`ObjectSegmenter.Options.people`), so they come in as `.given`
/// and Vision does not run twice.
public enum SpaceCleanupRunner {
    public struct Options: Sendable {
        public var segmenter: PersonSegmenter.Options
        /// Run Vision for people (off: only the LiDAR's see-through votes).
        public var people: Bool
        /// Use the capture's ARKit mesh (`lidar/scene-mesh.*`) when it has one.
        public var useSceneMesh: Bool
        /// The masks' grid (the LiDAR's by default).
        public var maskWidth: Int
        public var maskHeight: Int
        /// The capture's voxel replaces `cleanup.voxelSize`.
        public var cleanup: SpaceCleanup.Options
        /// A model farther than this from its LiDAR frames (median, metres) is not this capture's.
        public var maxDisagreement: Float

        public init(
            segmenter: PersonSegmenter.Options = .init(), people: Bool = true, useSceneMesh: Bool = true, maskWidth: Int = 256,
            maskHeight: Int = 192, cleanup: SpaceCleanup.Options = .init(), maxDisagreement: Float = 0.03
        ) {
            self.segmenter = segmenter
            self.people = people
            self.useSceneMesh = useSceneMesh
            self.maskWidth = maskWidth
            self.maskHeight = maskHeight
            self.cleanup = cleanup
            self.maxDisagreement = maxDisagreement
        }
    }

    /// A keyframe in the cleanup's views' order: what the lab saves to replay the run (`SpaceCleanupLabRun`).
    public struct Keyframe: Sendable {
        /// Relative to the capture folder: `images/kf-000001.jpg`.
        public var image: String
        public var orientation: KeyframeOrientation
        /// Vision's mask (people only), nil when it was not run or failed.
        public var mask: ObjectMask?
        public var personPixels: Int
    }

    public struct Outcome: Sendable {
        public var result: SpaceCleanup.Result
        /// The options the cleanup ran with (the capture's voxel in).
        public var cleanup: SpaceCleanup.Options
        /// Keyframes used (the cleanup's views), and in the capture.
        public var keyframes: Int
        public var captureKeyframes: Int
        public var keyframesWithPeople: Int
        public var failedKeyframes: Int
        /// Vision's error when it could not run (the Simulator), else nil.
        public var visionError: String?
        /// The capture's ARKit mesh, nil when it has none (or `useSceneMesh` is off).
        public var sceneMesh: ClassifiedSceneMesh?
        /// Whether the capture has one at all.
        public var captureHasSceneMesh: Bool
        /// Seconds: reading the capture and its ARKit mesh, decoding the JPEGs, Vision (summed), the cleanup.
        public var readSeconds: Double
        public var sceneMeshSeconds: Double
        public var decodeSeconds: Double
        public var turnSeconds: Double
        public var peopleSeconds: Double
        public var cleanupSeconds: Double
        /// The model against the LiDAR (median, metres).
        public var depthAgreement: Float?
        public var segmented: [Keyframe]
    }

    public enum Failure: Error, Equatable {
        case noCapture
        case noKeyframes
        /// The model does not sit on the capture (median metres).
        case misaligned(Float)
    }

    /// Where the people come from.
    public enum People: Sendable {
        /// Vision's person segmentation on every keyframe (when `Options.people`).
        case segment
        /// Masks made already (`ObjectCleanupRunner.Outcome.segmented`), by keyframe image path
        /// (`images/kf-000001.jpg`): their person channel is used, their instances are not. A keyframe
        /// without one has no people.
        case given([String: ObjectMask])
    }

    /// - Parameters:
    ///   - people: segment the keyframes here, or use masks made already.
    ///   - checksAgreement: whether the model is checked against the capture first (the caller that
    ///     ran `ObjectCleanupRunner` on the same model has done it).
    public static func run(
        captureDirectory: URL, mesh: TriangleMesh, options: Options = Options(), people: People = .segment,
        checksAgreement: Bool = true, progress: (@Sendable (Int, Int) -> Void)? = nil
    ) throws -> Outcome {
        let clock = ContinuousClock()
        var start = clock.now
        guard let reader = try? LidarCaptureReader(captureDirectory: captureDirectory) else { throw Failure.noCapture }
        let keyframes = (try? reader.textureKeyframes()) ?? []
        guard !keyframes.isEmpty else { throw Failure.noKeyframes }
        let poses = keyframes.map(\.keyframe.cameraToWorld)
        let readSeconds = ObjectSegmenter.seconds(start.duration(to: clock.now))

        // The model must be this capture's.
        let empty = ObjectMask(width: 1, height: 1, instances: [0])!
        let cameras = keyframes.map {
            ObjectCleanupView(cameraToWorld: $0.keyframe.cameraToWorld, intrinsics: $0.keyframe.intrinsics, mask: empty, depth: $0.keyframe.depth)
        }
        let agreement = checksAgreement ? ObjectCleanup.depthAgreement(mesh, views: cameras) : nil
        if let agreement, agreement > options.maxDisagreement { throw Failure.misaligned(agreement) }

        start = clock.now
        let captureHasSceneMesh = SceneMeshFormat.exists(captureDirectory: captureDirectory)
        let sceneMesh = options.useSceneMesh ? (try? SceneMeshFormat.read(captureDirectory: captureDirectory)) : nil
        let sceneMeshSeconds = ObjectSegmenter.seconds(start.duration(to: clock.now))

        let segmenter = PersonSegmenter(options: options.segmenter)
        let blank = ObjectMask(
            width: options.maskWidth, height: options.maskHeight, instances: [UInt8](repeating: 0, count: options.maskWidth * options.maskHeight))!
        var views: [ObjectCleanupView] = []
        var segmented: [Keyframe] = []
        var decodeSeconds = 0.0, turnSeconds = 0.0, peopleSeconds = 0.0
        var withPeople = 0, failed = 0
        var visionError: String?
        for (index, entry) in keyframes.enumerated() {
            try Task.checkCancellation()
            progress?(index, keyframes.count)
            let orientation = KeyframeOrientation.thumbnail(poses: poses, index: index)
            var mask: ObjectMask?
            var pixels = 0
            if case .given(let masks) = people {
                let path = entry.image.pathComponents.suffix(2).joined(separator: "/")
                if options.people, let given = masks[path], given.people != nil {
                    mask = given
                    pixels = given.people?.filter { $0 >= 128 }.count ?? 0
                    if pixels > 0 { withPeople += 1 }
                }
            } else if options.people, visionError == nil {
                start = clock.now
                if let image = KeyframePictures.decode(entry.image, maxSide: options.segmenter.maxSide) {
                    decodeSeconds += ObjectSegmenter.seconds(start.duration(to: clock.now))
                    do {
                        let segmentation = try segmenter.segment(image, orientation: orientation, maskWidth: options.maskWidth, maskHeight: options.maskHeight)
                        mask = segmentation.mask
                        pixels = segmentation.personPixels
                        turnSeconds += segmentation.turnSeconds
                        peopleSeconds += segmentation.peopleSeconds
                        if pixels > 0 { withPeople += 1 }
                    } catch let failure as ObjectSegmenter.Failure {
                        failed += 1
                        // Vision that cannot run at all (the Simulator) will not run on the next keyframe either.
                        if case .vision(let message) = failure { visionError = message }
                    }
                } else {
                    failed += 1
                }
            }
            views.append(ObjectCleanupView(
                cameraToWorld: entry.keyframe.cameraToWorld, intrinsics: entry.keyframe.intrinsics, mask: mask ?? blank,
                depth: entry.keyframe.depth))
            segmented.append(Keyframe(
                image: entry.image.pathComponents.suffix(2).joined(separator: "/"), orientation: orientation, mask: mask,
                personPixels: pixels))
        }
        progress?(keyframes.count, keyframes.count)
        try Task.checkCancellation()

        start = clock.now
        var cleanup = options.cleanup
        cleanup.voxelSize = reader.info.voxelSize
        cleanup.useLabels = cleanup.useLabels && sceneMesh != nil
        let result = SpaceCleanup.clean(mesh, views: views, sceneMesh: sceneMesh, options: cleanup)
        return Outcome(
            result: result, cleanup: cleanup, keyframes: views.count, captureKeyframes: keyframes.count, keyframesWithPeople: withPeople,
            failedKeyframes: failed, visionError: visionError, sceneMesh: sceneMesh, captureHasSceneMesh: captureHasSceneMesh,
            readSeconds: readSeconds, sceneMeshSeconds: sceneMeshSeconds, decodeSeconds: decodeSeconds, turnSeconds: turnSeconds,
            peopleSeconds: peopleSeconds, cleanupSeconds: ObjectSegmenter.seconds(start.duration(to: clock.now)),
            depthAgreement: agreement, segmented: segmented)
    }
}
