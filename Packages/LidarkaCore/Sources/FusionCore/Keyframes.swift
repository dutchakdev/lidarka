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
///
/// **Budget.** At most `maxKeyframes` are kept (their JPEGs are the raw capture's pictures). Once
/// full, a new keyframe replaces the most redundant one when that spreads the set over more of the
/// scan. A keyframe's *spread* is its distance to its nearest neighbour in position and view
/// direction (`spreadTranslation` metres or `spreadRotation` radians make one unit), weighted by
/// its sharpness; the weakest goes when the newcomer's weighted spread beats it by `replaceMargin`.
/// A near duplicate (closer than `duplicateSpread`) replaces its neighbour instead, when it is
/// `sharperBy` sharper. So a long room scan keeps keyframes of every wall, not only the first ones.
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
        /// Keyframes kept at most (the raw capture's disk, the finalize's scoring); past it they replace.
        public var maxKeyframes: Int = 120
        /// One unit of spread: this far apart, or view directions this far turned.
        public var spreadTranslation: Float = 0.5
        public var spreadRotation: Float = 30 * .pi / 180
        /// A replacement's weighted spread beats the replaced keyframe's by this factor (no churn).
        public var replaceMargin: Float = 1.1
        /// Nearer than this (spread units) to a keyframe, a new one is its duplicate: it replaces it
        /// only when sharper by `sharperBy` (sharpness runs 0…1).
        public var duplicateSpread: Float = 0.5
        public var sharperBy: Float = 0.25

        public init() {}
    }

    /// A keyframe kept: where it was taken, when, how sharp (1: the camera still, 0: at the speed
    /// limits) and the caller's name for it (its picture).
    public struct Keyframe: Equatable, Sendable {
        public var pose: RigidTransform
        public var time: Double
        public var sharpness: Float
        public var name: String
    }

    /// A frame worth keeping, and the keyframe it would replace (an index into `keyframes`; nil
    /// while there is room). Valid until the next `accept`.
    public struct Choice: Equatable, Sendable {
        public var replacing: Int?
        public var pose: RigidTransform
        public var time: Double
        public var sharpness: Float
    }

    public var rules: Rules
    public private(set) var keyframes: [Keyframe] = []
    /// Keyframes replaced since the start.
    public private(set) var replaced = 0
    private var lastTime: Double?
    /// The keyframe whose loss spreads the set least, and its weighted spread (until the next `accept`).
    private var weakest: (index: Int, value: Float)?

    public init(rules: Rules = Rules()) {
        self.rules = rules
    }

    public var count: Int { keyframes.count }
    public var isFull: Bool { keyframes.count >= rules.maxKeyframes }

    /// Whether this frame should become a keyframe, and which one it replaces when the budget is
    /// full. Records nothing: `accept` the choice once its picture is written.
    public mutating func consider(pose: RigidTransform, timestamp: Double, motion: MotionEstimate, trackingIsNormal: Bool) -> Choice? {
        guard trackingIsNormal, rules.maxKeyframes > 0 else { return nil }
        if let lastTime, timestamp - lastTime < rules.minInterval { return nil }
        guard motion.angularSpeed <= rules.maxAngularSpeed, motion.linearSpeed <= rules.maxLinearSpeed else { return nil }
        let isNew = keyframes.allSatisfy { keyframe in
            length(keyframe.pose.translation - pose.translation) >= rules.minTranslation
                || keyframe.pose.rotationAngle(to: pose) >= rules.minRotation
        }
        guard isNew else { return nil }
        let sharpness = max(0, min(1, 1 - 0.5 * motion.angularSpeed / max(rules.maxAngularSpeed, 1e-6)
            - 0.5 * motion.linearSpeed / max(rules.maxLinearSpeed, 1e-6)))
        var choice = Choice(replacing: nil, pose: pose, time: timestamp, sharpness: sharpness)
        guard isFull else { return choice }

        var nearest = (index: -1, spread: Float.infinity)
        for (index, keyframe) in keyframes.enumerated() {
            let d = spread(pose, keyframe.pose)
            if d < nearest.spread { nearest = (index, d) }
        }
        guard nearest.index >= 0 else { return nil }
        if nearest.spread < rules.duplicateSpread {
            guard sharpness >= keyframes[nearest.index].sharpness + rules.sharperBy else { return nil }
            choice.replacing = nearest.index
            return choice
        }
        let weakest = self.weakest ?? findWeakest()
        self.weakest = weakest
        guard weakest.index >= 0, nearest.spread * weight(sharpness) > weakest.value * rules.replaceMargin else { return nil }
        choice.replacing = weakest.index
        return choice
    }

    /// Keeps a chosen frame under `name`; returns the name of the keyframe it replaced, if any.
    @discardableResult
    public mutating func accept(_ choice: Choice, name: String) -> String? {
        let keyframe = Keyframe(pose: choice.pose, time: choice.time, sharpness: choice.sharpness, name: name)
        lastTime = choice.time
        weakest = nil
        guard let index = choice.replacing, keyframes.indices.contains(index) else {
            keyframes.append(keyframe)
            return nil
        }
        let old = keyframes[index].name
        keyframes[index] = keyframe
        replaced += 1
        return old
    }

    /// Distance in spread units: position and view direction (roll does not change what is seen).
    func spread(_ a: RigidTransform, _ b: RigidTransform) -> Float {
        let moved = length(a.translation - b.translation) / rules.spreadTranslation
        let turned = acosf(max(-1, min(1, dot(a.forward, b.forward)))) / rules.spreadRotation
        return (moved * moved + turned * turned).squareRoot()
    }

    /// Sharper keyframes count as more spread out: a blurred one goes first.
    func weight(_ sharpness: Float) -> Float { 0.5 + 0.5 * sharpness }

    /// The keyframe with the least weighted spread; on a tie, the one with the nearer second
    /// neighbour (the middle of a crowd, not its edge).
    func findWeakest() -> (index: Int, value: Float) {
        var weakest = (index: -1, value: Float.infinity, second: Float.infinity)
        for (i, keyframe) in keyframes.enumerated() {
            var nearest = Float.infinity, second = Float.infinity
            for (j, other) in keyframes.enumerated() where j != i {
                let d = spread(keyframe.pose, other.pose)
                if d < nearest {
                    second = nearest
                    nearest = d
                } else if d < second {
                    second = d
                }
            }
            let w = weight(keyframe.sharpness)
            let value = nearest * w, next = second * w
            if value < weakest.value - 1e-4 || (value <= weakest.value + 1e-4 && next < weakest.second) {
                weakest = (i, value, next)
            }
        }
        return (weakest.index, weakest.value)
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
