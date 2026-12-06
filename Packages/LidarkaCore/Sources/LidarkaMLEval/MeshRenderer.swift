import Foundation
import FusionCore
import MeshCore

/// A mesh seen from a camera: depth along the view direction (0 where nothing) and a two-sided
/// headlight shade (0 where nothing), rows top first, in the camera's pixel grid.
public struct MeshView: Sendable {
    public var width: Int
    public var height: Int
    public var depth: [Float]
    public var shade: [Float]

    /// 8-bit binary PGM of the shade: background black, surfaces 40…255.
    public func pgm() -> Data {
        var data = Data("P5\n\(width) \(height)\n255\n".utf8)
        data.append(contentsOf: shade.map { $0 > 0 ? UInt8(40 + 215 * Swift.min(1, $0)) : 0 })
        return data
    }
}

/// A plain z-buffer rasteriser on the CPU (pixel centres at integer coordinates, as
/// `CameraIntrinsics`), enough to compare meshes from a keyframe's pose.
public enum MeshRenderer {
    public static func render(_ mesh: TriangleMesh, cameraToWorld: RigidTransform, intrinsics: CameraIntrinsics, near: Float = 0.05) -> MeshView {
        let width = intrinsics.width, height = intrinsics.height
        var inverseDepth = [Float](repeating: 0, count: width * height)
        var shade = [Float](repeating: 0, count: width * height)
        let worldToCamera = cameraToWorld.inverse
        let camera = mesh.positions.map { worldToCamera.apply($0) }
        for t in 0..<mesh.triangleCount {
            let a = camera[Int(mesh.indices[3 * t])], b = camera[Int(mesh.indices[3 * t + 1])], c = camera[Int(mesh.indices[3 * t + 2])]
            let za = -a.z, zb = -b.z, zc = -c.z
            guard za > near, zb > near, zc > near else { continue }
            let pa = SIMD2(intrinsics.fx * a.x / za + intrinsics.cx, intrinsics.fy * -a.y / za + intrinsics.cy)
            let pb = SIMD2(intrinsics.fx * b.x / zb + intrinsics.cx, intrinsics.fy * -b.y / zb + intrinsics.cy)
            let pc = SIMD2(intrinsics.fx * c.x / zc + intrinsics.cx, intrinsics.fy * -c.y / zc + intrinsics.cy)
            let minX = Swift.max(0, Int(Swift.min(pa.x, pb.x, pc.x).rounded(.up)))
            let maxX = Swift.min(width - 1, Int(Swift.max(pa.x, pb.x, pc.x).rounded(.down)))
            let minY = Swift.max(0, Int(Swift.min(pa.y, pb.y, pc.y).rounded(.up)))
            let maxY = Swift.min(height - 1, Int(Swift.max(pa.y, pb.y, pc.y).rounded(.down)))
            guard minX <= maxX, minY <= maxY else { continue }
            let area = (pb.x - pa.x) * (pc.y - pa.y) - (pb.y - pa.y) * (pc.x - pa.x)
            guard abs(area) > 1e-12 else { continue }
            let normal = vnormalize(vcross(b - a, c - a))
            let toCamera = vnormalize(-(a + b + c) / 3)
            let lit = 0.15 + 0.85 * abs(vdot(normal, toCamera))
            let ia = 1 / za, ib = 1 / zb, ic = 1 / zc
            for y in minY...maxY {
                let py = Float(y)
                for x in minX...maxX {
                    let px = Float(x)
                    let wa = ((pb.x - px) * (pc.y - py) - (pb.y - py) * (pc.x - px)) / area
                    let wb = ((pc.x - px) * (pa.y - py) - (pc.y - py) * (pa.x - px)) / area
                    let wc = 1 - wa - wb
                    guard wa >= 0, wb >= 0, wc >= 0 else { continue }
                    let inverse = wa * ia + wb * ib + wc * ic
                    let index = y * width + x
                    if inverse > inverseDepth[index] {
                        inverseDepth[index] = inverse
                        shade[index] = lit
                    }
                }
            }
        }
        return MeshView(width: width, height: height, depth: inverseDepth.map { $0 > 0 ? 1 / $0 : 0 }, shade: shade)
    }
}

/// A mesh's view of a keyframe against the LiDAR frame recorded with it.
public struct ViewAgreement: Equatable, Sendable {
    /// Pixels the LiDAR measured (confidence ≥ medium, depth within the fusion range).
    public var measured = 0
    /// …where the mesh has no surface, or one more than `tolerance` behind the measurement (seen through).
    public var missed = 0
    /// …where the mesh has a surface more than `tolerance` in front of the measurement.
    public var phantom = 0
    /// Pixels the LiDAR left weak (low confidence or none) and the share of them the mesh covers.
    public var weak = 0
    public var weakCovered = 0
    /// Pixels with no surface at all.
    public var empty = 0
    public var pixels = 0
    /// |mesh − LiDAR| on high-confidence pixels with a surface, metres.
    public var highErrors: [Float] = []

    public init() {}

    public static func measure(_ view: MeshView, lidar: DepthFrame, parameters: FusionParameters = .default, tolerance: Float = 0.05) -> ViewAgreement {
        precondition(view.width == lidar.width && view.height == lidar.height, "render at the LiDAR grid")
        var result = ViewAgreement()
        result.pixels = view.depth.count
        for i in 0..<view.depth.count {
            let surface = view.depth[i]
            if surface == 0 { result.empty += 1 }
            let level = lidar.confidence?[i] ?? DepthFrame.Confidence.high
            let value = lidar.depth[i]
            guard value.isFinite, value > parameters.minDepth, value < parameters.maxDepth, level >= DepthFrame.Confidence.medium else {
                result.weak += 1
                if surface > 0 { result.weakCovered += 1 }
                continue
            }
            result.measured += 1
            if surface == 0 || surface > value + tolerance {
                result.missed += 1
            } else if surface < value - tolerance {
                result.phantom += 1
            }
            if surface > 0, level >= DepthFrame.Confidence.high { result.highErrors.append(abs(surface - value)) }
        }
        return result
    }

    public mutating func add(_ other: ViewAgreement) {
        measured += other.measured
        missed += other.missed
        phantom += other.phantom
        weak += other.weak
        weakCovered += other.weakCovered
        empty += other.empty
        pixels += other.pixels
        highErrors += other.highErrors
    }
}

/// Median and 90th percentile of absolute values (the input is consumed).
public func quantiles(_ values: [Float]) -> (median: Float, p90: Float)? {
    guard !values.isEmpty else { return nil }
    let sorted = values.sorted()
    return (sorted[sorted.count / 2], sorted[Swift.min(sorted.count - 1, Int(Float(sorted.count) * 0.9))])
}
