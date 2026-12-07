import Foundation

/// The camera moved or turned between two consecutive frames more than a hand can: ARKit snapped
/// the pose (relocalization, a drift correction, a tracking glitch). Fused across such a snap, the
/// same surface lands twice in the volume, a likely source of the live mesh's streaks; so fusion
/// holds after one until the poses settle (`PoseJumpGate`).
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

/// Fusion's answer to a pose jump (docs/dev/quick-lidar.md «Стрибки пози»): after one, frames are
/// not fused until the poses are consistent again. A snap rarely comes alone: ARKit refines the
/// corrected pose over the next frames, and a glitch snaps out and back. Fused, each of those
/// poses puts the surface somewhere else, and the volume keeps every copy (a block the true
/// surface never reaches is never overwritten). Held, they never reach it.
///
/// The rule: a jump starts a hold (or restarts it). Fusion resumes on the frame that completes a
/// clean run: at least `settleFrames` consecutive steps with no jump and normal tracking, spanning
/// at least `settleSeconds`. A jump or a frame with limited tracking during the run starts it over.
///
/// - The time, 0.5 s, is the detector's own horizon (`PoseJumpDetector.Thresholds.maxInterval`): a
///   follow-up correction within it is still judged as a step and restarts the hold, so fusion
///   resumes only once a whole horizon has passed without one. It costs ~15 fused frames at 30 Hz,
///   while a handheld scan passes over the same surface again and again.
/// - The frames, 3, keep the verdict from resting on one or two comparisons when frames are sparse:
///   the replay judges recorded frames (≤ 10 Hz, fewer when the camera is still), and a busy
///   fusion queue drops live ones.
///
/// The live pipeline runs it on every camera frame and marks the recorded frames it held
/// (`LidarFrameRecord.skipFusion`), so «Обробити знову» leaves out the same ones
/// (`QuickLidarReplay.heldRecords`).
public struct PoseJumpGate: Sendable {
    public struct Policy: Equatable, Sendable {
        /// A clean run lasts at least this long, seconds…
        public var settleSeconds: Double = 0.5
        /// …and has at least this many steps.
        public var settleFrames: Int = 3

        public init() {}
    }

    /// One frame's verdict.
    public struct Step: Equatable, Sendable {
        /// The step from the previous pose, when it is a jump.
        public var jump: PoseJump?
        /// Whether this frame may be fused.
        public var fuse: Bool
    }

    public var policy: Policy
    public private(set) var detector: PoseJumpDetector
    /// Frames are held now.
    public private(set) var isHolding = false
    /// Holds so far (a jump during a hold extends it, it does not start another).
    public private(set) var holds = 0
    /// Seconds held so far: from each hold's first jump to the frame that ended it (or the latest).
    public private(set) var heldSeconds: Double = 0
    private var runStart: Double?
    private var runSteps = 0
    private var lastTime: Double?

    public init(policy: Policy = Policy(), thresholds: PoseJumpDetector.Thresholds = .init()) {
        self.policy = policy
        detector = PoseJumpDetector(thresholds: thresholds)
    }

    /// Jumps found so far.
    public var jumps: Int { detector.count }

    /// Judges the next frame's pose. `trackingIsNormal`: ARKit's tracking state for it (a limited
    /// frame never completes a clean run).
    public mutating func update(pose: RigidTransform, timestamp: Double, trackingIsNormal: Bool = true) -> Step {
        let jump = detector.update(pose: pose, timestamp: timestamp)
        if isHolding, let lastTime, timestamp > lastTime { heldSeconds += timestamp - lastTime }
        lastTime = timestamp
        if let jump {
            if !isHolding { holds += 1 }
            isHolding = true
            // The jump's pose is the new regime's first: the run counts the steps after it.
            runStart = trackingIsNormal ? timestamp : nil
            runSteps = 0
            return Step(jump: jump, fuse: false)
        }
        guard isHolding else { return Step(jump: nil, fuse: true) }
        guard trackingIsNormal else {
            runStart = nil
            runSteps = 0
            return Step(jump: nil, fuse: false)
        }
        guard let start = runStart else {
            runStart = timestamp
            runSteps = 0
            return Step(jump: nil, fuse: false)
        }
        runSteps += 1
        guard runSteps >= policy.settleFrames, timestamp - start >= policy.settleSeconds else {
            return Step(jump: nil, fuse: false)
        }
        isHolding = false
        runStart = nil
        runSteps = 0
        return Step(jump: nil, fuse: true)
    }

    /// A pause: the next frame starts a new stream (its step is not judged). A hold in progress
    /// stays and needs a whole clean run after the pause.
    public mutating func reset() {
        detector.reset()
        runStart = nil
        runSteps = 0
        lastTime = nil
    }
}
