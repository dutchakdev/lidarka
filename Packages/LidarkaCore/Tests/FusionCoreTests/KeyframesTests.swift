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

    /// Considers a frame and keeps it when chosen (named by its time); whether it was kept.
    @discardableResult
    static func offer(
        _ selector: inout KeyframeSelector, _ pose: RigidTransform, at time: Double, motion: MotionEstimate = MotionEstimate(),
        tracking: Bool = true
    ) -> Bool {
        guard let choice = selector.consider(pose: pose, timestamp: time, motion: motion, trackingIsNormal: tracking) else { return false }
        selector.accept(choice, name: "t\(time)")
        return true
    }

    @Test func keyframesNeedNoveltySharpnessTrackingAndTime() {
        var selector = KeyframeSelector()
        #expect(Self.offer(&selector, Self.pose(), at: 0))
        // Too soon, then not new.
        #expect(!Self.offer(&selector, Self.pose(x: 0.5), at: 0.1))
        #expect(!Self.offer(&selector, Self.pose(x: 0.02), at: 1))
        // Limited tracking.
        #expect(!Self.offer(&selector, Self.pose(x: 0.5), at: 1, tracking: false))
        // Moved enough, or turned enough.
        #expect(Self.offer(&selector, Self.pose(x: 0.1), at: 1))
        #expect(Self.offer(&selector, Self.pose(x: 0.1, yaw: 0.2), at: 2))
        #expect(selector.count == 3)
        #expect(selector.keyframes.map(\.name) == ["t0.0", "t1.0", "t2.0"])

        // Blur: the camera turns fast.
        var fast = MotionEstimate()
        fast.smoothing = 1
        fast.update(pose: Self.pose(), timestamp: 0)
        fast.update(pose: Self.pose(yaw: 0.2), timestamp: 0.1)
        #expect(!Self.offer(&selector, Self.pose(x: 1), at: 5, motion: fast))
        // A choice not accepted (its picture failed) keeps nothing.
        let unaccepted = selector.consider(pose: Self.pose(x: 2), timestamp: 6, motion: MotionEstimate(), trackingIsNormal: true)
        #expect(unaccepted != nil)
        #expect(selector.count == 3)
    }

    @Test func aFullBudgetReplacesTheMostCrowdedKeyframe() throws {
        var rules = KeyframeSelector.Rules()
        rules.maxKeyframes = 4
        rules.minInterval = 0
        var selector = KeyframeSelector(rules: rules)
        // Three keyframes 10 cm apart, one far away: the budget is full.
        for (i, x) in [0, 0.1, 0.2, 3].enumerated() {
            #expect(Self.offer(&selector, Self.pose(x: Float(x)), at: Double(i)))
        }
        #expect(selector.isFull)
        // Somewhere new: it replaces the middle one of the crowd, the one whose loss matters least.
        let offered = selector.consider(pose: Self.pose(x: 1.5), timestamp: 10, motion: MotionEstimate(), trackingIsNormal: true)
        let choice = try #require(offered)
        #expect(choice.replacing == 1)
        let gone = selector.accept(choice, name: "new")
        #expect(gone == "t1.0")
        #expect(selector.count == 4 && selector.replaced == 1)
        #expect(selector.keyframes.map(\.name) == ["t0.0", "new", "t2.0", "t3.0"])
        // Next to an existing keyframe and no sharper: nothing new to spread over.
        #expect(!Self.offer(&selector, Self.pose(x: 1.6), at: 11))
        #expect(selector.replaced == 1)
    }

    @Test func aSharperDuplicateReplacesABlurredKeyframe() throws {
        var rules = KeyframeSelector.Rules()
        rules.maxKeyframes = 2
        rules.minInterval = 0
        var selector = KeyframeSelector(rules: rules)
        var blurred = MotionEstimate()
        blurred.smoothing = 1
        blurred.update(pose: Self.pose(), timestamp: 0)
        blurred.update(pose: Self.pose(x: 0.03), timestamp: 0.1)  // 0.3 m/s: within the limit, but not sharp
        #expect(Self.offer(&selector, Self.pose(), at: 0, motion: blurred))
        #expect(Self.offer(&selector, Self.pose(x: 3), at: 1))
        #expect(selector.keyframes[0].sharpness < 0.6)
        // Ten centimetres from the blurred one, the camera still: it takes its place.
        let offered = selector.consider(pose: Self.pose(x: 0.1), timestamp: 2, motion: MotionEstimate(), trackingIsNormal: true)
        let choice = try #require(offered)
        #expect(choice.replacing == 0)
        let gone = selector.accept(choice, name: "sharp")
        #expect(gone == "t0.0")
        // Not sharper than the sharp one: no replacement.
        #expect(!Self.offer(&selector, Self.pose(x: 0.2), at: 3))
    }

    /// A 4-minute room scan as the S2 protocol asks for (walk the perimeter, walls and furniture, from
    /// two heights): the camera walks a rectangle 1.1 m in from the walls of a 4.4 × 3.6 m room, faces
    /// the nearest wall and sweeps left and right, up and down; the first lap at 1.5 m, the second at
    /// 1.0 m looking lower. 30 frames a second, smoothed motion, like the pipeline.
    static func roomSweep() -> [(pose: RigidTransform, time: Double)] {
        let (w, d): (Float, Float) = (1.1, 0.7)  // the walk's rectangle, half sizes
        let sides: [(start: SIMD2<Float>, end: SIMD2<Float>, yaw: Float)] = [
            (SIMD2(-w, -d), SIMD2(w, -d), -.pi / 2),  // facing the north wall (−z)
            (SIMD2(w, -d), SIMD2(w, d), 0),  // east (+x)
            (SIMD2(w, d), SIMD2(-w, d), .pi / 2),  // south (+z)
            (SIMD2(-w, d), SIMD2(-w, -d), .pi),  // west (−x)
        ]
        let lengths = sides.map { length2($0.end - $0.start) }
        let perimeter = lengths.reduce(0, +)
        var frames: [(RigidTransform, Double)] = []
        for i in 0..<(240 * 30) {
            let t = Double(i) / 30
            let lap = t < 120 ? 0 : 1
            var s = Float(t.truncatingRemainder(dividingBy: 120) / 120) * perimeter
            var side = 0
            while s > lengths[side] && side < 3 {
                s -= lengths[side]
                side += 1
            }
            let edge = sides[side]
            let xz = edge.start + (edge.end - edge.start) * (s / lengths[side])
            // Turn towards the next wall over the last 0.4 m of a side.
            var yaw = edge.yaw
            let left = lengths[side] - s
            if left < 0.4 {
                yaw += (Float.pi / 2) * (1 - left / 0.4)
            }
            yaw += 0.5 * sinf(Float(t) * 2 * .pi / 10)
            let pitch = (lap == 0 ? -0.1 : -0.3) + 0.45 * sinf(Float(t) * 2 * .pi / 7)
            let eye = SIMD3<Float>(xz.x, lap == 0 ? 1.5 : 1.0, xz.y)
            let direction = SIMD3(cosf(pitch) * cosf(yaw), sinf(pitch), cosf(pitch) * sinf(yaw))
            frames.append((RigidTransform.lookAt(eye: eye, target: eye + direction), t))
        }
        return frames
    }

    static func length2(_ v: SIMD2<Float>) -> Float { (v * v).sum().squareRoot() }

    /// Runs the selector over a sweep; `limit` replaces the budget (a huge one keeps everything).
    static func select(_ frames: [(pose: RigidTransform, time: Double)], limit: Int? = nil) -> KeyframeSelector {
        var rules = KeyframeSelector.Rules()
        if let limit { rules.maxKeyframes = limit }
        var selector = KeyframeSelector(rules: rules)
        var motion = MotionEstimate()
        for frame in frames {
            motion.update(pose: frame.pose, timestamp: frame.time)
            offer(&selector, frame.pose, at: frame.time, motion: motion)
        }
        return selector
    }

    /// The share of each wall (points 0.3 m apart) that some keyframe sees frontally enough for the
    /// texture (in the picture, cosine ≥ 0.25): north, east, south, west.
    static func wallCoverage(_ poses: [RigidTransform]) -> [Float] {
        let walls: [(normal: SIMD3<Float>, point: (Float, Float) -> SIMD3<Float>, span: Float)] = [
            (SIMD3(0, 0, 1), { SIMD3($0, $1, -1.8) }, 2.2),
            (SIMD3(-1, 0, 0), { SIMD3(2.2, $1, $0) }, 1.8),
            (SIMD3(0, 0, -1), { SIMD3($0, $1, 1.8) }, 2.2),
            (SIMD3(1, 0, 0), { SIMD3(-2.2, $1, $0) }, 1.8),
        ]
        let intrinsics = CameraIntrinsics.wideColor
        let viewers = poses.map(\.inverse)
        return walls.map { wall in
            var seen = 0, total = 0
            for u in stride(from: -wall.span + 0.15, through: wall.span - 0.15, by: 0.3) {
                for y in stride(from: Float(0.3), through: 2.3, by: 0.3) {
                    let p = wall.point(u, y)
                    total += 1
                    let visible = poses.indices.contains { k in
                        let toCamera = poses[k].translation - p
                        guard dot(wall.normal, toCamera) >= 0.25 * length(toCamera),
                              let pixel = intrinsics.project(viewers[k].apply(p))?.pixel
                        else { return false }
                        return pixel.x >= 1 && pixel.y >= 1 && pixel.x <= Float(intrinsics.width - 2) && pixel.y <= Float(intrinsics.height - 2)
                    }
                    if visible { seen += 1 }
                }
            }
            return Float(seen) / Float(max(total, 1))
        }
    }

    @Test func aFourMinuteRoomSweepKeepsKeyframesOfEveryWall() {
        let frames = Self.roomSweep()
        let budget = KeyframeSelector.Rules().maxKeyframes

        // The old rule: the first 120 keyframes, then none. They run out before the first lap ends.
        let everything = Self.select(frames, limit: 100_000)
        let first = Array(everything.keyframes.prefix(budget))
        #expect(everything.count > 2 * budget, "\(everything.count) keyframes without a budget")
        let lastOfFirst = first.map(\.time).max() ?? 0
        #expect(lastOfFirst < 100, "the 120th keyframe at \(lastOfFirst) s")
        let before = Self.wallCoverage(first.map(\.pose))

        // The budget: the same number, spread over the whole scan.
        let selector = Self.select(frames)
        #expect(selector.count == budget)
        #expect(selector.replaced > 0)
        let times = selector.keyframes.map(\.time)
        #expect(times.filter { $0 >= 120 }.count >= budget / 3, "second lap: \(times.filter { $0 >= 120 }.count)")
        #expect(times.filter { $0 >= 210 }.count >= 5, "last 30 s: \(times.filter { $0 >= 210 }.count)")
        let after = Self.wallCoverage(selector.keyframes.map(\.pose))
        for (wall, share) in after.enumerated() {
            #expect(share >= 0.95, "wall \(wall): \(share) (first 120: \(before[wall]))")
        }
        #expect(before.min()! < 0.5, "the old rule saw every wall: \(before)")
        print("4-minute room: \(everything.count) keyframes without a budget, the 120th at \(lastOfFirst) s; wall coverage first-120 \(before) → budget \(after); \(selector.replaced) replaced, second lap \(times.filter { $0 >= 120 }.count)")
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
