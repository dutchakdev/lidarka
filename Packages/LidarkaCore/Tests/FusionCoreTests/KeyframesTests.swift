import Foundation
import Testing
@testable import FusionCore

@Suite("Keyframes: motion, selection, depth recording")
struct KeyframesTests {
    static func pose(x: Float = 0, yaw: Float = 0) -> RigidTransform {
        let c = cosf(yaw), s = sinf(yaw)
        return RigidTransform(columns: (SIMD3(c, 0, -s), SIMD3(0, 1, 0), SIMD3(s, 0, c)), translation: SIMD3(x, 0, 0))
    }

    @Test func motionMeasuresSpeedsAndSkipsGaps() {
        var motion = MotionEstimate()
        motion.smoothing = 1
        motion.update(pose: Self.pose(), timestamp: 0)
        #expect(motion.linearSpeed == 0)
        motion.update(pose: Self.pose(x: 0.05), timestamp: 0.1)
        #expect(abs(motion.linearSpeed - 0.5) < 1e-4)
        motion.update(pose: Self.pose(x: 0.05, yaw: 0.1), timestamp: 0.2)
        #expect(abs(motion.angularSpeed - 1) < 1e-3)
        #expect(motion.linearSpeed < 1e-4)
        // A second-long gap (a pause) gives no speed; the next frame measures from it.
        motion.update(pose: Self.pose(x: 5), timestamp: 1.5)
        #expect(motion.linearSpeed < 1e-4)
        motion.reset()
        #expect(motion.linearSpeed == 0 && motion.angularSpeed == 0)
    }

    @Test func motionSmoothsSpikes() {
        var motion = MotionEstimate()
        motion.update(pose: Self.pose(), timestamp: 0)
        motion.update(pose: Self.pose(x: 0.1), timestamp: 0.1)  // 1 m/s for one frame
        #expect(motion.linearSpeed < 0.5)
        #expect(!QuickLidarFeedback.isMovingTooFast(motion))
    }

    @Test func keyframesNeedNoveltySharpnessTrackingAndTime() {
        var selector = KeyframeSelector()
        let still = MotionEstimate()
        do { let taken = selector.consider(pose: Self.pose(), timestamp: 0, motion: still, trackingIsNormal: true); #expect(taken) }
        // Too soon, then not new.
        do { let taken = selector.consider(pose: Self.pose(x: 0.5), timestamp: 0.1, motion: still, trackingIsNormal: true); #expect(!taken) }
        do { let taken = selector.consider(pose: Self.pose(x: 0.02), timestamp: 1, motion: still, trackingIsNormal: true); #expect(!taken) }
        // Limited tracking.
        do { let taken = selector.consider(pose: Self.pose(x: 0.5), timestamp: 1, motion: still, trackingIsNormal: false); #expect(!taken) }
        // Moved enough, or turned enough.
        do { let taken = selector.consider(pose: Self.pose(x: 0.1), timestamp: 1, motion: still, trackingIsNormal: true); #expect(taken) }
        do { let taken = selector.consider(pose: Self.pose(x: 0.1, yaw: 0.2), timestamp: 2, motion: still, trackingIsNormal: true); #expect(taken) }
        #expect(selector.count == 3)

        // Blur: the camera turns fast.
        var fast = MotionEstimate()
        fast.smoothing = 1
        fast.update(pose: Self.pose(), timestamp: 0)
        fast.update(pose: Self.pose(yaw: 0.2), timestamp: 0.1)
        do { let taken = selector.consider(pose: Self.pose(x: 1), timestamp: 5, motion: fast, trackingIsNormal: true); #expect(!taken) }
    }

    @Test func keyframesStopAtTheMaximum() {
        var rules = KeyframeSelector.Rules()
        rules.maxKeyframes = 2
        rules.minInterval = 0
        var selector = KeyframeSelector(rules: rules)
        for i in 0..<5 {
            _ = selector.consider(pose: Self.pose(x: Float(i)), timestamp: Double(i), motion: MotionEstimate(), trackingIsNormal: true)
        }
        #expect(selector.count == 2)
    }

    @Test func depthRecordingIsThrottledByRateAndMotion() {
        var throttle = DepthRecordingThrottle()
        do { let taken = throttle.shouldRecord(pose: Self.pose(), timestamp: 0); #expect(taken) }
        do { let taken = throttle.shouldRecord(pose: Self.pose(x: 0.1), timestamp: 0.05); #expect(!taken) }  // faster than 10 Hz
        do { let taken = throttle.shouldRecord(pose: Self.pose(x: 0.005), timestamp: 0.2); #expect(!taken) }  // barely moved
        do { let taken = throttle.shouldRecord(pose: Self.pose(x: 0.02), timestamp: 0.3); #expect(taken) }
        do { let taken = throttle.shouldRecord(pose: Self.pose(x: 0.02, yaw: 0.05), timestamp: 0.45); #expect(taken) }
    }
}
