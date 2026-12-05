import Foundation

/// How fast the camera moves, smoothed over the last frames: drives «Повільніше» and keeps blurred
/// frames out of the texture.
public struct MotionEstimate: Sendable {
    /// Metres per second.
    public private(set) var linearSpeed: Float = 0
    /// Radians per second.
    public private(set) var angularSpeed: Float = 0
    private var last: (pose: RigidTransform, time: Double)?
    /// Each new measurement's share of the average (exponential smoothing).
    public var smoothing: Float = 0.3

    public init() {}

    public mutating func update(pose: RigidTransform, timestamp: Double) {
        defer { last = (pose, timestamp) }
        guard let last, timestamp > last.time else { return }
        let dt = Float(timestamp - last.time)
        guard dt < 0.5 else { return }  // a gap (pause, dropped frames): no speed from it
        let linear = length(pose.translation - last.pose.translation) / dt
        let angular = pose.rotationAngle(to: last.pose) / dt
        linearSpeed += (linear - linearSpeed) * smoothing
        angularSpeed += (angular - angularSpeed) * smoothing
    }

    public mutating func reset() {
        self = MotionEstimate()
    }
}

/// Picks the colour frames kept for the texture and the raw package: sharp (the camera barely
/// moves), new (far enough in position or angle from every keyframe so far) and not too often.
public struct KeyframeSelector: Sendable {
    public struct Rules: Equatable, Sendable {
        /// Seconds between keyframes at least.
        public var minInterval: Double = 0.35
        /// A new keyframe is this far (metres) or this turned (radians) from every earlier one.
        public var minTranslation: Float = 0.08
        public var minRotation: Float = 10 * .pi / 180
        /// Sharpness: no keyframe while the camera turns or moves faster than this.
        public var maxAngularSpeed: Float = 35 * .pi / 180
        public var maxLinearSpeed: Float = 0.35
        /// No more keyframes past this many (disk, finalize time).
        public var maxKeyframes: Int = 120

        public init() {}
    }

    public var rules: Rules
    public private(set) var keyframes: [RigidTransform] = []
    private var lastTime: Double?

    public init(rules: Rules = Rules()) {
        self.rules = rules
    }

    public var count: Int { keyframes.count }

    /// Whether this frame becomes a keyframe (and records it when it does).
    public mutating func consider(pose: RigidTransform, timestamp: Double, motion: MotionEstimate, trackingIsNormal: Bool) -> Bool {
        guard trackingIsNormal, keyframes.count < rules.maxKeyframes else { return false }
        if let lastTime, timestamp - lastTime < rules.minInterval { return false }
        guard motion.angularSpeed <= rules.maxAngularSpeed, motion.linearSpeed <= rules.maxLinearSpeed else { return false }
        let isNew = keyframes.allSatisfy { keyframe in
            length(keyframe.translation - pose.translation) >= rules.minTranslation
                || keyframe.rotationAngle(to: pose) >= rules.minRotation
        }
        guard isNew else { return false }
        keyframes.append(pose)
        lastTime = timestamp
        return true
    }
}

/// Which depth frames go to the raw package: every frame would be ~150 KB × 60 Hz, so a frame is
/// kept when the camera moved or turned enough since the last kept one, at most `maxRate` per second.
public struct DepthRecordingThrottle: Sendable {
    public var maxRate: Double = 10
    public var minTranslation: Float = 0.01
    public var minRotation: Float = 1 * .pi / 180
    private var last: (pose: RigidTransform, time: Double)?

    public init() {}

    public mutating func shouldRecord(pose: RigidTransform, timestamp: Double) -> Bool {
        if let last {
            guard timestamp - last.time >= 1 / maxRate else { return false }
            let moved = length(pose.translation - last.pose.translation) >= minTranslation
                || pose.rotationAngle(to: last.pose) >= minRotation
            guard moved else { return false }
        }
        last = (pose, timestamp)
        return true
    }
}
