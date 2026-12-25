import Foundation

/// A rigid transform (rotation, then translation) in metres. Poses are camera-to-world transforms
/// in ARKit's camera axes: +x right, +y up, +z backwards (the camera looks along −z), the world Y up.
/// Portable stand-in for `simd_float4x4`, which Linux does not have.
public struct RigidTransform: Equatable, Sendable {
    /// The rotation's columns: where the local x, y and z axes point in the parent frame.
    public var columns: (SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)
    public var translation: SIMD3<Float>

    public init(columns: (SIMD3<Float>, SIMD3<Float>, SIMD3<Float>), translation: SIMD3<Float>) {
        self.columns = columns
        self.translation = translation
    }

    public static let identity = RigidTransform(
        columns: (SIMD3(1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, 0, 1)), translation: .zero)

    /// From a 4×4 matrix in column-major order (`simd_float4x4`'s memory layout, glTF, Nerfstudio's
    /// `transform_matrix` transposed). The last row is ignored: poses are rigid.
    public init?(columnMajor values: [Float]) {
        guard values.count == 16, values.allSatisfy(\.isFinite) else { return nil }
        self.init(
            columns: (
                SIMD3(values[0], values[1], values[2]),
                SIMD3(values[4], values[5], values[6]),
                SIMD3(values[8], values[9], values[10])),
            translation: SIMD3(values[12], values[13], values[14]))
    }

    /// The 4×4 matrix, column-major.
    public var columnMajor: [Float] {
        [columns.0.x, columns.0.y, columns.0.z, 0,
         columns.1.x, columns.1.y, columns.1.z, 0,
         columns.2.x, columns.2.y, columns.2.z, 0,
         translation.x, translation.y, translation.z, 1]
    }

    /// The 4×4 matrix as rows (Nerfstudio's `transform_matrix`, COLMAP-style tooling).
    public var rows: [[Float]] {
        [[columns.0.x, columns.1.x, columns.2.x, translation.x],
         [columns.0.y, columns.1.y, columns.2.y, translation.y],
         [columns.0.z, columns.1.z, columns.2.z, translation.z],
         [0, 0, 0, 1]]
    }

    public func rotate(_ vector: SIMD3<Float>) -> SIMD3<Float> {
        columns.0 * vector.x + columns.1 * vector.y + columns.2 * vector.z
    }

    public func apply(_ point: SIMD3<Float>) -> SIMD3<Float> {
        rotate(point) + translation
    }

    /// The inverse of a rigid transform: the transposed rotation.
    public var inverse: RigidTransform {
        let (x, y, z) = columns
        let transposed = (SIMD3(x.x, y.x, z.x), SIMD3(x.y, y.y, z.y), SIMD3(x.z, y.z, z.z))
        let rotationOnly = RigidTransform(columns: transposed, translation: .zero)
        return RigidTransform(columns: transposed, translation: -rotationOnly.rotate(translation))
    }

    /// `self` after `other`: first `other`, then `self`.
    public func composed(with other: RigidTransform) -> RigidTransform {
        RigidTransform(
            columns: (rotate(other.columns.0), rotate(other.columns.1), rotate(other.columns.2)),
            translation: apply(other.translation))
    }

    /// The camera's position (a pose's translation).
    public var position: SIMD3<Float> { translation }

    /// The direction the camera looks at (−z of a camera pose).
    public var forward: SIMD3<Float> { -columns.2 }

    /// The angle between the two rotations, in radians.
    public func rotationAngle(to other: RigidTransform) -> Float {
        // trace(Rᵀ·R') = 1 + 2 cos θ
        let trace = dot(columns.0, other.columns.0) + dot(columns.1, other.columns.1) + dot(columns.2, other.columns.2)
        let cosine = max(-1, min(1, (trace - 1) / 2))
        return acosf(cosine)
    }

    /// A camera at `eye` looking at `target`, with `up` as close to its +y as possible.
    public static func lookAt(eye: SIMD3<Float>, target: SIMD3<Float>, up: SIMD3<Float> = SIMD3(0, 1, 0)) -> RigidTransform {
        let back = normalized(eye - target)
        var right = cross(up, back)
        if length(right) < 1e-6 { right = cross(SIMD3(0, 0, 1), back) }
        right = normalized(right)
        let trueUp = cross(back, right)
        return RigidTransform(columns: (right, trueUp, back), translation: eye)
    }

    public static func == (lhs: RigidTransform, rhs: RigidTransform) -> Bool {
        lhs.columns.0 == rhs.columns.0 && lhs.columns.1 == rhs.columns.1 && lhs.columns.2 == rhs.columns.2
            && lhs.translation == rhs.translation
    }
}

extension RigidTransform {
    /// Whether it is a place at all: a pose from elsewhere may hold infinities, and those trap when they become
    /// pixels. A thousand kilometres are as bad: their squares overflow.
    var isUsable: Bool { columnMajor.allSatisfy { abs($0) < 1e6 } }
}

extension CameraIntrinsics {
    /// A camera that projects to finite pixels.
    var isUsable: Bool { fx > 0 && fy > 0 && width > 0 && height > 0 && [fx, fy, cx, cy].allSatisfy { abs($0) < 1e6 } }
}

/// Pinhole intrinsics in the computer-vision convention: pixel (0, 0) is the centre of the top-left
/// pixel, x grows right, y grows down (ARKit's `camera.intrinsics` for `capturedImage`).
public struct CameraIntrinsics: Codable, Equatable, Sendable {
    public var fx: Float
    public var fy: Float
    public var cx: Float
    public var cy: Float
    public var width: Int
    public var height: Int

    public init(fx: Float, fy: Float, cx: Float, cy: Float, width: Int, height: Int) {
        self.fx = fx
        self.fy = fy
        self.cx = cx
        self.cy = cy
        self.width = width
        self.height = height
    }

    /// The same camera at another resolution (the depth map is the colour image scaled down:
    /// 1920×1440 → 256×192). Pixel centres stay pixel centres.
    public func scaled(toWidth newWidth: Int, height newHeight: Int) -> CameraIntrinsics {
        let sx = Float(newWidth) / Float(width)
        let sy = Float(newHeight) / Float(height)
        return CameraIntrinsics(
            fx: fx * sx, fy: fy * sy,
            cx: (cx + 0.5) * sx - 0.5, cy: (cy + 0.5) * sy - 0.5,
            width: newWidth, height: newHeight)
    }

    /// A point in camera space (ARKit axes) to pixel coordinates and its depth along the view
    /// direction; nil behind the camera.
    @inline(__always)
    public func project(_ cameraPoint: SIMD3<Float>) -> (pixel: SIMD2<Float>, depth: Float)? {
        let depth = -cameraPoint.z
        guard depth > 1e-6 else { return nil }
        return (SIMD2(fx * cameraPoint.x / depth + cx, fy * -cameraPoint.y / depth + cy), depth)
    }

    /// The camera-space point (ARKit axes) seen at pixel `(u, v)` at `depth` metres along the view direction.
    @inline(__always)
    public func unproject(u: Float, v: Float, depth: Float) -> SIMD3<Float> {
        SIMD3((u - cx) / fx * depth, -(v - cy) / fy * depth, -depth)
    }

    /// Whether rounded pixel coordinates fall inside the image.
    @inline(__always)
    public func contains(_ pixel: SIMD2<Int>) -> Bool {
        pixel.x >= 0 && pixel.y >= 0 && pixel.x < width && pixel.y < height
    }
}

/// The pixel a projected point falls in: `floor(x + 0.5)`, the same rounding as the Metal kernels. A point beside
/// the camera projects to anywhere, even past what an `Int` holds: that is far out of the picture.
@inline(__always)
public func nearestPixel(_ point: SIMD2<Float>) -> SIMD2<Int> {
    func pixel(_ x: Float) -> Int { Int(max(-1e9, min(1e9, (x + 0.5).rounded(.down)))) }
    return SIMD2(pixel(point.x), pixel(point.y))
}

// MARK: - Vector helpers (Linux has no simd module; internal so they never clash with simd in the app)

@inline(__always)
func dot(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float { (a * b).sum() }

@inline(__always)
func cross(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> {
    SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
}

@inline(__always)
func length(_ a: SIMD3<Float>) -> Float { dot(a, a).squareRoot() }

@inline(__always)
func normalized(_ a: SIMD3<Float>) -> SIMD3<Float> {
    let l = length(a)
    return l > 0 ? a / l : .zero
}
