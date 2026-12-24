import Foundation

/// A rotation as a unit quaternion (no `simd` module on Linux). Right-handed, like the meshes.
public struct Rotation: Equatable, Sendable, Codable {
    /// The vector part.
    public private(set) var imaginary: SIMD3<Float>
    public private(set) var real: Float

    public static let identity = Rotation(imaginary: .zero, real: 1)

    private init(imaginary: SIMD3<Float>, real: Float) {
        self.imaginary = imaginary
        self.real = real
    }

    /// `angle` radians about `axis` (any length but zero), counter-clockwise seen from its tip.
    /// A zero or non-finite axis or angle gives the identity.
    public init(axis: SIMD3<Float>, angle: Float) {
        let length = vectorLength(axis)
        guard length > 0, length.isFinite, angle.isFinite else {
            self = .identity
            return
        }
        self.init(imaginary: axis / length * sin(angle / 2), real: cos(angle / 2))
    }

    /// The shortest turn that takes direction `from` to direction `to`.
    public init(from: SIMD3<Float>, to: SIMD3<Float>) {
        let a = from / vectorLength(from), b = to / vectorLength(to)
        let cosine = vectorDot(a, b)
        guard cosine.isFinite else {
            self = .identity
            return
        }
        if cosine < -0.999_999 {
            // Opposite directions: half a turn about any axis across them.
            let helper: SIMD3<Float> = abs(a.x) < 0.9 ? SIMD3(1, 0, 0) : SIMD3(0, 1, 0)
            self.init(axis: vectorCross(a, helper), angle: .pi)
            return
        }
        let imaginary = vectorCross(a, b), real = 1 + cosine
        let length = (vectorDot(imaginary, imaginary) + real * real).squareRoot()
        self.init(imaginary: imaginary / length, real: real / length)
    }

    public func act(_ v: SIMD3<Float>) -> SIMD3<Float> {
        let t = vectorCross(imaginary, v) * 2
        return v + t * real + vectorCross(imaginary, t)
    }

    /// The angle it turns by, 0…π radians.
    public var angle: Float {
        2 * atan2(vectorLength(imaginary), abs(real))
    }
}

extension TriangleMesh {
    /// Turned about `pivot`: positions and normals; the winding, UVs and material stay.
    public func rotated(by rotation: Rotation, about pivot: SIMD3<Float>) -> TriangleMesh {
        guard rotation != .identity, pivot.x.isFinite, pivot.y.isFinite, pivot.z.isFinite else { return self }
        return TriangleMesh(
            unchecked: positions.map { pivot + rotation.act($0 - pivot) }, indices: indices,
            normals: normals?.map(rotation.act), uvs: uvs, material: material)
    }
}

/// S17 «Масштаб» with a known distance: two points on the model and what a tape says between them.
public enum KnownDistance {
    /// Points closer than this (meters, in the model's own size) give no reliable scale.
    public static let minimumDistance: Float = 1e-4

    /// The factor that makes the distance between `a` and `b` equal `millimetres`; nil when the
    /// points coincide or the number is not a positive length.
    public static func scaleFactor(from a: SIMD3<Float>, to b: SIMD3<Float>, millimetres: Double) -> Float? {
        let distance = vectorLength(b - a)
        guard distance >= minimumDistance, distance.isFinite, millimetres > 0, millimetres.isFinite else { return nil }
        let factor = Float(millimetres / 1_000 / Double(distance))
        return factor.isFinite && factor > 0 ? factor : nil
    }
}

/// S17 «Вирівняти»: three points on the floor (or the table) say which way is up.
public enum GroundAlignment {
    /// The rotation that lays the plane through the three points level, the model above it: up is the
    /// side `centre` (the model's middle) is on. nil when the points are almost on one line.
    public static func rotation(
        _ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>, centre: SIMD3<Float>
    ) -> Rotation? {
        let u = b - a, v = c - a
        let cross = vectorCross(u, v)
        let area = vectorLength(cross)
        // sin of the triangle's smallest angle, whatever its size and the order of the points: under
        // ~3° there is no plane to trust.
        let lengths = [vectorLength(u), vectorLength(v), vectorLength(c - b)].sorted()
        let sides = lengths[1] * lengths[2]
        guard sides > 0, sides.isFinite, area / sides > 0.05 else { return nil }
        var up = cross / area
        if vectorDot(up, centre - a) < 0 { up = -up }
        return Rotation(from: up, to: SIMD3(0, 1, 0))
    }
}
