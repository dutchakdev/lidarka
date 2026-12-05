/// Rays against a mesh: the viewer's double tap focuses the point under the finger (S16).
public enum MeshRaycast {
    /// The distance along `direction` (unit) from `origin` to the nearest triangle the ray meets,
    /// either side facing; nil when it meets none. Brute force (Möller–Trumbore), about 10 ms per
    /// 500 000 triangles in a release build: fine for a tap.
    public static func nearestHit(in mesh: TriangleMesh, origin: SIMD3<Float>, direction: SIMD3<Float>) -> Float? {
        let positions = mesh.positions
        let indices = mesh.indices
        var nearest = Float.infinity
        var index = 0
        while index + 2 < indices.count {
            let a = positions[Int(indices[index])]
            let b = positions[Int(indices[index + 1])]
            let c = positions[Int(indices[index + 2])]
            index += 3
            let edge1 = b - a, edge2 = c - a
            let p = cross(direction, edge2)
            let determinant = dot(edge1, p)
            guard abs(determinant) > 1e-12 else { continue }
            let inverse = 1 / determinant
            let s = origin - a
            let u = dot(s, p) * inverse
            guard u >= 0, u <= 1 else { continue }
            let q = cross(s, edge1)
            let v = dot(direction, q) * inverse
            guard v >= 0, u + v <= 1 else { continue }
            let t = dot(edge2, q) * inverse
            if t > 1e-6, t < nearest { nearest = t }
        }
        return nearest.isFinite ? nearest : nil
    }

    private static func dot(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
        (a * b).sum()
    }

    private static func cross(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
    }
}

extension BoundingBox {
    /// The uniform scale that turns a box of this size into `other`'s, when the two differ by one
    /// clear factor on every axis; 1 when they already match (within 2 %) or disagree between axes.
    ///
    /// The viewer compares the box RealityKit renders a USDZ with (it applies the stage's
    /// `metersPerUnit`) to the box Model I/O read (it does not), so a model authored in
    /// centimetres edits and exports at its true size.
    public func uniformScale(to other: BoundingBox) -> Float {
        let from = size, to = other.size
        var ratios: [Float] = []
        for axis in 0..<3 where from[axis] > 1e-6 && to[axis] > 1e-6 {
            ratios.append(to[axis] / from[axis])
        }
        guard let first = ratios.first, first.isFinite, first > 0 else { return 1 }
        let mean = ratios.reduce(0, +) / Float(ratios.count)
        guard ratios.allSatisfy({ abs($0 / mean - 1) < 0.02 }) else { return 1 }
        return abs(mean - 1) < 0.02 ? 1 : mean
    }
}
