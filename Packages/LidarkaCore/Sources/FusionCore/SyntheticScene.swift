import Foundation
import MeshCore

/// Analytic scenes rendered into depth maps and colour images: ground truth for the fusion tests on
/// Linux, the Metal-versus-CPU tests in the Simulator (which has no LiDAR) and the S2 lab.
public struct SyntheticScene: Sendable {
    public enum Shape: Sendable, Equatable {
        case sphere(center: SIMD3<Float>, radius: Float)
        case box(min: SIMD3<Float>, max: SIMD3<Float>)
        /// The half-space below `height` (a floor).
        case floor(height: Float)

        /// Distance along a unit ray to the first hit in front of the origin.
        func hit(origin: SIMD3<Float>, direction: SIMD3<Float>) -> Float? {
            switch self {
            case .sphere(let center, let radius):
                let offset = origin - center
                let b = dot(offset, direction)
                let c = dot(offset, offset) - radius * radius
                let discriminant = b * b - c
                guard discriminant >= 0 else { return nil }
                let root = discriminant.squareRoot()
                let near = -b - root
                if near > 1e-4 { return near }
                let far = -b + root
                return far > 1e-4 ? far : nil
            case .box(let lower, let upper):
                var entry: Float = -.infinity, exit: Float = .infinity
                for axis in 0..<3 {
                    if abs(direction[axis]) < 1e-9 {
                        if origin[axis] < lower[axis] || origin[axis] > upper[axis] { return nil }
                        continue
                    }
                    let t0 = (lower[axis] - origin[axis]) / direction[axis]
                    let t1 = (upper[axis] - origin[axis]) / direction[axis]
                    entry = max(entry, min(t0, t1))
                    exit = min(exit, max(t0, t1))
                }
                guard entry <= exit, exit > 1e-4 else { return nil }
                return entry > 1e-4 ? entry : exit
            case .floor(let height):
                guard direction.y < -1e-6, origin.y > height else { return nil }
                return (height - origin.y) / direction.y
            }
        }

        /// Signed distance (exact for the sphere and the floor, exact outside and approximate inside a box).
        public func signedDistance(_ point: SIMD3<Float>) -> Float {
            switch self {
            case .sphere(let center, let radius):
                return length(point - center) - radius
            case .box(let lower, let upper):
                let center = (lower + upper) / 2, half = (upper - lower) / 2
                let d = point - center
                let q = SIMD3(abs(d.x), abs(d.y), abs(d.z)) - half
                let outside = length(pointwiseMax(q, .zero))
                return outside + min(max(q.x, max(q.y, q.z)), 0)
            case .floor(let height):
                return point.y - height
            }
        }
    }

    public var shapes: [Shape]

    public init(_ shapes: [Shape]) {
        self.shapes = shapes
    }

    /// The distance to the nearest surface (negative inside a shape).
    public func signedDistance(_ point: SIMD3<Float>) -> Float {
        shapes.map { $0.signedDistance(point) }.min() ?? .infinity
    }

    /// The first hit along a unit ray.
    public func hit(origin: SIMD3<Float>, direction: SIMD3<Float>) -> Float? {
        shapes.compactMap { $0.hit(origin: origin, direction: direction) }.min()
    }

    /// A depth map as ARKit gives it: depth along the view direction, 0 where nothing is hit.
    /// `noise` adds Gaussian noise of that standard deviation (metres), deterministic per `seed`.
    public func depthFrame(
        intrinsics: CameraIntrinsics, cameraToWorld pose: RigidTransform, noise: Float = 0, seed: UInt64 = 1,
        timestamp: Double = 0
    ) -> DepthFrame {
        var random = SplitMix64(seed: seed)
        var depth = [Float](repeating: 0, count: intrinsics.width * intrinsics.height)
        for v in 0..<intrinsics.height {
            for u in 0..<intrinsics.width {
                let local = intrinsics.unproject(u: Float(u), v: Float(v), depth: 1)
                let direction = normalized(pose.rotate(local))
                guard let t = hit(origin: pose.translation, direction: direction) else { continue }
                let z = t * dot(direction, pose.forward)
                depth[v * intrinsics.width + u] = noise > 0 ? z + noise * random.gaussian() : z
            }
        }
        return DepthFrame(
            intrinsics: intrinsics, cameraToWorld: pose, depth: depth,
            confidence: [UInt8](repeating: DepthFrame.Confidence.high, count: depth.count), timestamp: timestamp)
    }

    /// A colour image (RGBA, top row first) of the scene painted with `paint`; `background` where nothing is hit.
    public func colorImage(
        intrinsics: CameraIntrinsics, cameraToWorld pose: RigidTransform,
        background: SIMD3<UInt8> = SIMD3(0, 0, 0),
        paint: (SIMD3<Float>) -> SIMD3<UInt8> = SyntheticScene.checker(cell: 0.05)
    ) -> RGBAImage {
        var image = RGBAImage(width: intrinsics.width, height: intrinsics.height, fill: background)
        for v in 0..<intrinsics.height {
            for u in 0..<intrinsics.width {
                let local = intrinsics.unproject(u: Float(u), v: Float(v), depth: 1)
                let direction = normalized(pose.rotate(local))
                let colour = hit(origin: pose.translation, direction: direction)
                    .map { paint(pose.translation + direction * $0) } ?? background
                image.setTexel(u, v, colour)
            }
        }
        return image
    }

    /// A 3D checkerboard of two colours: lets the tests check where texture texels come from.
    public static func checker(cell: Float, dark: SIMD3<UInt8> = SIMD3(30, 60, 200), light: SIMD3<UInt8> = SIMD3(240, 200, 40)) -> @Sendable (SIMD3<Float>) -> SIMD3<UInt8> {
        { point in
            let c = (point / cell).rounded(.down)
            let parity = (Int(c.x) + Int(c.y) + Int(c.z)) & 1
            return parity == 0 ? dark : light
        }
    }

    /// Cameras on a ring around `target`, looking at it: `count` positions at `radius`, at `height`.
    public static func orbit(target: SIMD3<Float>, radius: Float, height: Float, count: Int, startAngle: Float = 0) -> [RigidTransform] {
        (0..<count).map { i in
            let angle = startAngle + 2 * Float.pi * Float(i) / Float(count)
            let eye = target + SIMD3(radius * cosf(angle), height, radius * sinf(angle))
            return RigidTransform.lookAt(eye: eye, target: target)
        }
    }
}

/// A small deterministic random generator (SplitMix64), the same on every platform.
public struct SplitMix64: RandomNumberGenerator, Sendable {
    private var state: UInt64

    public init(seed: UInt64) {
        state = seed
    }

    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// A standard normal sample (Box–Muller).
    public mutating func gaussian() -> Float {
        let u1 = max(Float(next() >> 40) / Float(1 << 24), 1e-7)
        let u2 = Float(next() >> 40) / Float(1 << 24)
        return (-2 * logf(u1)).squareRoot() * cosf(2 * .pi * u2)
    }
}

extension CameraIntrinsics {
    /// An iPhone-like LiDAR depth camera: 256×192, about 64° horizontal field of view.
    public static let lidarDepth = CameraIntrinsics(fx: 211, fy: 211, cx: 127.5, cy: 95.5, width: 256, height: 192)
    /// The matching colour camera (1920×1440).
    public static let wideColor = CameraIntrinsics.lidarDepth.scaled(toWidth: 1920, height: 1440)
}
