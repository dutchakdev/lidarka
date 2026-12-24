import CoreGraphics
import Foundation
import Observation
import simd

/// Where the orbit camera is: around `target`, `distance` away, turned by `yaw` about +Y and
/// tilted by `pitch` (positive looks down from above). Meters, Y up.
struct OrbitPose: Equatable, Sendable {
    var target: SIMD3<Float>
    var yaw: Float
    var pitch: Float
    var distance: Float

    static let pitchLimit: Float = 1.45  // ~83°: never flips over the pole

    /// The camera's position.
    var eye: SIMD3<Float> {
        let horizontal = cos(pitch) * distance
        return target + SIMD3(sin(yaw) * horizontal, sin(pitch) * distance, cos(yaw) * horizontal)
    }

    /// The camera's orientation: −Z looks at the target (RealityKit cameras look along −Z), +Y is
    /// as close to world up as the pitch allows.
    var rotation: simd_quatf {
        let back = simd_normalize(eye - target)  // +Z
        var right = simd_cross(SIMD3<Float>(0, 1, 0), back)
        if simd_length(right) < 1e-5 { right = SIMD3(1, 0, 0) }
        right = simd_normalize(right)
        let up = simd_cross(back, right)
        return simd_quatf(simd_float3x3(right, up, back))
    }
}

/// The projection of the viewer's camera: a vertical field of view over the view's size, as
/// RealityKit's `PerspectiveCameraComponent` (`.vertical`) uses it. The editor's handles are
/// placed with it, so they sit exactly on the rendered model.
struct OrbitProjection: Equatable, Sendable {
    var pose: OrbitPose
    var size: CGSize
    var verticalFieldOfView: Float

    /// The point on screen (view coordinates, y down), or nil behind the camera.
    func project(_ point: SIMD3<Float>) -> CGPoint? {
        guard size.width > 0, size.height > 0 else { return nil }
        let view = pose.rotation.inverse.act(point - pose.eye)
        guard view.z < -1e-4 else { return nil }
        let tanHalf = tan(verticalFieldOfView / 2)
        let aspect = Float(size.width / size.height)
        let x = (view.x / -view.z) / (tanHalf * aspect)
        let y = (view.y / -view.z) / tanHalf
        return CGPoint(x: CGFloat((x + 1) / 2) * size.width, y: CGFloat((1 - y) / 2) * size.height)
    }

    /// How far along `axis` (a unit world vector) a drag of `translation` points moves a handle at
    /// `point`: the drag projected on the axis's on-screen direction, in meters.
    func worldDistance(along axis: SIMD3<Float>, at point: SIMD3<Float>, for translation: CGSize) -> Float {
        let step = max(pose.distance, 0.01) * 0.05
        guard let a = project(point), let b = project(point + axis * step) else { return 0 }
        let screen = SIMD2<Float>(Float(b.x - a.x), Float(b.y - a.y))
        let lengthSquared = simd_length_squared(screen)
        guard lengthSquared > 1 else { return 0 }  // the axis points at the camera: no reliable direction
        let drag = SIMD2<Float>(Float(translation.width), Float(translation.height))
        return simd_dot(drag, screen) / lengthSquared * step
    }

    /// The ray from the camera through a point on screen (view coordinates); unit direction.
    func ray(through point: CGPoint) -> (origin: SIMD3<Float>, direction: SIMD3<Float>)? {
        guard size.width > 0, size.height > 0 else { return nil }
        let tanHalf = tan(verticalFieldOfView / 2)
        let aspect = Float(size.width / size.height)
        let x = (Float(point.x / size.width) * 2 - 1) * tanHalf * aspect
        let y = (1 - Float(point.y / size.height) * 2) * tanHalf
        return (pose.eye, simd_normalize(pose.rotation.act(SIMD3(x, y, -1))))
    }

    /// Meters per screen point at the target's depth.
    var metersPerPoint: Float {
        guard size.height > 0 else { return 0 }
        return 2 * pose.distance * tan(verticalFieldOfView / 2) / Float(size.height)
    }
}

/// The viewer's orbit camera (S16): one finger orbits, a pinch zooms, two fingers pan, «скинути
/// вид» returns to the framing pose. Changes go straight to `apply` (the RealityKit camera
/// entity), not through SwiftUI, so dragging stays at the display's frame rate.
@MainActor @Observable
final class OrbitCamera {
    static let fieldOfViewDegrees: Float = 60

    private(set) var pose = OrbitPose(target: .zero, yaw: 0, pitch: 0.2, distance: 1) {
        didSet { apply?(pose) }
    }
    private(set) var home = OrbitPose(target: .zero, yaw: 0, pitch: 0.2, distance: 1)
    var viewSize: CGSize = .zero
    /// The model's radius; limits zoom and scales panning.
    private(set) var radius: Float = 0.5

    @ObservationIgnored var apply: (@MainActor (OrbitPose) -> Void)?
    @ObservationIgnored private var animation: Task<Void, Never>?

    var projection: OrbitProjection {
        OrbitProjection(pose: pose, size: viewSize, verticalFieldOfView: Self.fieldOfViewDegrees * .pi / 180)
    }

    /// Frames a model with these bounds (meters): the whole bounding sphere fits the view's
    /// narrower side, seen from the front and a little above.
    func frame(min lower: SIMD3<Float>, max upper: SIMD3<Float>, aspect: Float) {
        let center = (lower + upper) / 2
        radius = max(simd_length(upper - lower) / 2, 0.005)
        let vertical = Self.fieldOfViewDegrees * .pi / 180
        let horizontal = 2 * atan(tan(vertical / 2) * max(aspect, 0.1))
        let fitting = min(vertical, horizontal)
        let distance = radius / sin(fitting / 2) * 1.08
        home = OrbitPose(target: center, yaw: 0, pitch: 0.18, distance: distance)
        stopAnimation()
        pose = home
    }

    /// Frames a model that changed its size or turned, looking from where the camera already is.
    func reframe(min lower: SIMD3<Float>, max upper: SIMD3<Float>, aspect: Float) {
        let (yaw, pitch) = (pose.yaw, pose.pitch)
        frame(min: lower, max: upper, aspect: aspect)
        var next = pose
        next.yaw = yaw
        next.pitch = pitch
        pose = next
    }

    func orbit(by translation: CGSize) {
        stopAnimation()
        var next = pose
        next.yaw -= Float(translation.width) * 0.008
        next.pitch = min(max(next.pitch + Float(translation.height) * 0.008, -OrbitPose.pitchLimit), OrbitPose.pitchLimit)
        pose = next
    }

    /// `scale` > 1 zooms in (a pinch opening).
    func zoom(by scale: CGFloat) {
        stopAnimation()
        guard scale > 0, scale.isFinite else { return }
        var next = pose
        next.distance = min(max(pose.distance / Float(scale), radius * 0.3), radius * 12)
        pose = next
    }

    func pan(by translation: CGSize) {
        stopAnimation()
        let perPoint = projection.metersPerPoint
        let rotation = pose.rotation
        let right = rotation.act(SIMD3<Float>(1, 0, 0))
        let up = rotation.act(SIMD3<Float>(0, 1, 0))
        var next = pose
        next.target -= right * Float(translation.width) * perPoint
        next.target += up * Float(translation.height) * perPoint
        // Keep the model within reach.
        let offset = next.target - home.target
        let limit = radius * 3
        if simd_length(offset) > limit { next.target = home.target + simd_normalize(offset) * limit }
        pose = next
    }

    #if DEBUG || LIDARKA_INTERNAL
    /// Moves the model up on screen by `fraction` of the view's height, as a two-finger drag up
    /// would, without the view's size (the screenshot mode's AI screen: the viewport has not laid out
    /// yet when the model is framed).
    func raise(by fraction: Float) {
        stopAnimation()
        let viewHeight = 2 * pose.distance * tan(Self.fieldOfViewDegrees * .pi / 180 / 2)
        var next = pose
        next.target -= pose.rotation.act(SIMD3<Float>(0, 1, 0)) * viewHeight * fraction
        pose = next
    }
    #endif

    /// The double tap (S16): the orbit's centre moves to `point` on the model and the camera
    /// comes a little closer.
    func focus(on point: SIMD3<Float>, animated: Bool) {
        stopAnimation()
        var end = pose
        end.target = point
        end.distance = max(pose.distance * 0.7, radius * 0.3)
        guard animated else {
            pose = end
            return
        }
        let start = pose
        animate(duration: 0.4) { t in
            let eased = t * t * (3 - 2 * t)
            var next = start
            next.target = start.target + (end.target - start.target) * eased
            next.distance = start.distance + (end.distance - start.distance) * eased
            return next
        }
    }

    /// Zooms by a step (VoiceOver's «Наблизити» / «Віддалити»).
    func zoomStep(in zoomIn: Bool) {
        zoom(by: zoomIn ? 1.4 : 1 / 1.4)
    }

    /// Turns the camera by `angle` radians about the model (VoiceOver's adjustable action).
    func turn(by angle: Float) {
        stopAnimation()
        var next = pose
        next.yaw += angle
        pose = next
    }

    func reset(animated: Bool) {
        stopAnimation()
        guard animated else {
            pose = home
            return
        }
        let start = pose
        let end = home
        animate(duration: 0.45) { t in
            let eased = t * t * (3 - 2 * t)
            return OrbitPose(
                target: start.target + (end.target - start.target) * eased,
                yaw: start.yaw + (Self.shortestAngle(from: start.yaw, to: end.yaw)) * eased,
                pitch: start.pitch + (end.pitch - start.pitch) * eased,
                distance: start.distance + (end.distance - start.distance) * eased)
        }
    }

    /// The first-open turntable (S16): one full turn, eased, stopped by any touch.
    func turntable() {
        let start = pose
        animate(duration: 4.5) { t in
            let eased = t * t * (3 - 2 * t)
            var next = start
            next.yaw = start.yaw - 2 * .pi * eased
            return next
        }
    }

    func stopAnimation() {
        animation?.cancel()
        animation = nil
    }

    private func animate(duration: Double, _ step: @escaping @MainActor (Float) -> OrbitPose) {
        animation?.cancel()
        animation = Task { [weak self] in
            let clock = ContinuousClock()
            let start = clock.now
            while !Task.isCancelled {
                let elapsed = start.duration(to: clock.now)
                let t = min(Float(Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18) / Float(duration), 1)
                self?.pose = step(t)
                if t >= 1 { break }
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    private static func shortestAngle(from a: Float, to b: Float) -> Float {
        var delta = (b - a).truncatingRemainder(dividingBy: 2 * .pi)
        if delta > .pi { delta -= 2 * .pi }
        if delta < -.pi { delta += 2 * .pi }
        return delta
    }
}
