import Foundation

/// The camera moved or turned between two consecutive frames more than a hand can: ARKit snapped
/// the pose (relocalization, a drift correction, a tracking glitch). Fused across such a snap, the
/// same surface lands twice in the volume, a likely source of the live mesh's streaks.
public struct PoseJump: Equatable, Sendable {
    /// Metres between the two camera positions.
    public var translation: Float
    /// Radians between the two orientations.
    public var rotation: Float
    /// Seconds between the two frames.
    public var interval: Double

    public init(translation: Float, rotation: Float, interval: Double) {
        self.translation = translation
        self.rotation = rotation
        self.interval = interval
    }
}

/// Finds pose jumps in a stream of camera poses (the live pipeline, a replayed capture). A step is a
/// jump when it exceeds what a handheld scan reaches in that time, and an absolute floor so sensor
/// jitter between close frames never counts. Gaps longer than `maxInterval` (a pause, dropped
/// frames) are not judged.
public struct PoseJumpDetector: Sendable {
    public struct Thresholds: Equatable, Sendable {
        /// Never a jump below this step, metres.
        public var minTranslation: Float = 0.05
        /// Faster than this is a jump, metres per second.
        public var maxLinearSpeed: Float = 1.5
        /// Never a jump below this turn, radians.
        public var minRotation: Float = 10 * .pi / 180
        /// Faster than this is a jump, radians per second.
        public var maxAngularSpeed: Float = 240 * .pi / 180
        /// Longer gaps are not judged, seconds.
        public var maxInterval: Double = 0.5

        public init() {}
    }

    public var thresholds: Thresholds
    public private(set) var count = 0
    private var last: (pose: RigidTransform, time: Double)?

    public init(thresholds: Thresholds = Thresholds()) {
        self.thresholds = thresholds
    }

    /// The step from the previous pose, when it is a jump.
    public mutating func update(pose: RigidTransform, timestamp: Double) -> PoseJump? {
        defer { last = (pose, timestamp) }
        guard let last else { return nil }
        let jump = Self.jump(from: last.pose, to: pose, interval: timestamp - last.time, thresholds: thresholds)
        if jump != nil { count += 1 }
        return jump
    }

    /// Forget the previous pose (a pause: the next frame starts a new stream).
    public mutating func reset() {
        last = nil
    }

    /// The step between two poses `interval` seconds apart, when it is a jump.
    public static func jump(
        from previous: RigidTransform, to current: RigidTransform, interval: Double, thresholds: Thresholds = Thresholds()
    ) -> PoseJump? {
        guard interval > 0, interval <= thresholds.maxInterval else { return nil }
        let translation = length(current.translation - previous.translation)
        let rotation = current.rotationAngle(to: previous)
        guard translation.isFinite, rotation.isFinite else {
            return PoseJump(translation: .infinity, rotation: .infinity, interval: interval)
        }
        let dt = Float(interval)
        let moved = translation > max(thresholds.minTranslation, thresholds.maxLinearSpeed * dt)
        let turned = rotation > max(thresholds.minRotation, thresholds.maxAngularSpeed * dt)
        return moved || turned ? PoseJump(translation: translation, rotation: rotation, interval: interval) : nil
    }
}
