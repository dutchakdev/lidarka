import Foundation
import MeshCore

/// A mesh seen from a camera: per pixel the depth along the view direction and the triangle that is
/// nearest there. Rows top first, pixel centres at integer coordinates (`CameraIntrinsics`).
public struct MeshRaster: Sendable {
    public var width: Int
    public var height: Int
    /// Metres along the view direction; 0 where no triangle covers the pixel centre.
    public var depth: [Float]
    /// The nearest triangle's index; −1 where none.
    public var triangle: [Int32]

    /// The depth at a pixel, or nil when it is outside the picture or empty.
    @inline(__always)
    public func depth(at pixel: SIMD2<Int>) -> Float? {
        guard pixel.x >= 0, pixel.y >= 0, pixel.x < width, pixel.y < height else { return nil }
        let value = depth[pixel.y * width + pixel.x]
        return value > 0 ? value : nil
    }
}

/// A plain z-buffer on the CPU: the object cleanup's visibility test (spike S-AI-2) and the synthetic
/// tabletop's pictures. A triangle is drawn where it covers pixel centres; a triangle with a corner
/// nearer than `near` is skipped (no clipping: the scans' surfaces are well in front of the camera).
public enum MeshRasterizer {
    public static func render(
        _ mesh: TriangleMesh, cameraToWorld: RigidTransform, intrinsics: CameraIntrinsics, near: Float = 0.05
    ) -> MeshRaster {
        let width = intrinsics.width, height = intrinsics.height
        var inverseDepth = [Float](repeating: 0, count: width * height)
        var triangleAt = [Int32](repeating: -1, count: width * height)
        let worldToCamera = cameraToWorld.inverse
        // Pixel position and 1 / depth of every vertex (depth ≤ near: not drawable).
        var projected = [SIMD3<Float>](repeating: .zero, count: mesh.vertexCount)
        for (index, position) in mesh.positions.enumerated() {
            let p = worldToCamera.apply(position)
            let z = -p.z
            projected[index] = z > near
                ? SIMD3(intrinsics.fx * p.x / z + intrinsics.cx, intrinsics.fy * -p.y / z + intrinsics.cy, 1 / z)
                : SIMD3(0, 0, -1)
        }
        let maxX = Float(width - 1), maxY = Float(height - 1)
        for t in 0..<mesh.triangleCount {
            let a = projected[Int(mesh.indices[3 * t])]
            let b = projected[Int(mesh.indices[3 * t + 1])]
            let c = projected[Int(mesh.indices[3 * t + 2])]
            guard a.z > 0, b.z > 0, c.z > 0 else { continue }
            let lowX = Swift.min(a.x, b.x, c.x), highX = Swift.max(a.x, b.x, c.x)
            let lowY = Swift.min(a.y, b.y, c.y), highY = Swift.max(a.y, b.y, c.y)
            guard highX >= 0, highY >= 0, lowX <= maxX, lowY <= maxY else { continue }
            let x0 = Swift.max(0, Int(lowX.rounded(.up))), x1 = Swift.min(width - 1, Int(highX.rounded(.down)))
            let y0 = Swift.max(0, Int(lowY.rounded(.up))), y1 = Swift.min(height - 1, Int(highY.rounded(.down)))
            guard x0 <= x1, y0 <= y1 else { continue }
            let area = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
            guard abs(area) > 1e-12 else { continue }
            let inverseArea = 1 / area
            for y in y0...y1 {
                let py = Float(y)
                for x in x0...x1 {
                    let px = Float(x)
                    let wa = ((b.x - px) * (c.y - py) - (b.y - py) * (c.x - px)) * inverseArea
                    let wb = ((c.x - px) * (a.y - py) - (c.y - py) * (a.x - px)) * inverseArea
                    let wc = 1 - wa - wb
                    guard wa >= 0, wb >= 0, wc >= 0 else { continue }
                    let inverse = wa * a.z + wb * b.z + wc * c.z
                    let index = y * width + x
                    if inverse > inverseDepth[index] {
                        inverseDepth[index] = inverse
                        triangleAt[index] = Int32(t)
                    }
                }
            }
        }
        return MeshRaster(
            width: width, height: height, depth: inverseDepth.map { $0 > 0 ? 1 / $0 : 0 }, triangle: triangleAt)
    }
}
