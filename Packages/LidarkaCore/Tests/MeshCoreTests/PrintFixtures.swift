import Foundation
@testable import MeshCore

/// Closed solids and the ways scans come out open, for the print repair tests. Every solid stands
/// on y = 0 (or is the bumpy sphere of `Fixtures`), Y up, meters, triangles facing outwards.
enum PrintFixtures {
    /// Collects triangles, turning each to face `outward` (so the builders need not track winding).
    struct Builder {
        var positions: [SIMD3<Float>] = []
        var indices: [UInt32] = []

        mutating func vertex(_ p: SIMD3<Float>) -> UInt32 {
            positions.append(p)
            return UInt32(positions.count - 1)
        }

        mutating func triangle(_ a: UInt32, _ b: UInt32, _ c: UInt32, facing outward: SIMD3<Float>) {
            let normal = faceNormal(positions[Int(a)], positions[Int(b)], positions[Int(c)])
            indices += (normal * outward).sum() >= 0 ? [a, b, c] : [a, c, b]
        }

        var mesh: TriangleMesh { get throws { try TriangleMesh(positions: positions, indices: indices) } }
    }

    static func ring(_ radius: Float, _ y: Float, _ segments: Int, into builder: inout Builder) -> [UInt32] {
        (0..<segments).map { s in
            let angle = 2 * Float.pi * Float(s) / Float(segments)
            return builder.vertex(SIMD3(radius * cos(angle), y, -radius * sin(angle)))
        }
    }

    /// Side walls between two rings, facing away from the axis (or towards it: `inwards`).
    static func wall(_ lower: [UInt32], _ upper: [UInt32], inwards: Bool = false, into builder: inout Builder) {
        let count = lower.count
        for s in 0..<count {
            let a = lower[s], b = lower[(s + 1) % count], c = upper[(s + 1) % count], d = upper[s]
            let mid = (builder.positions[Int(a)] + builder.positions[Int(c)]) / 2
            let radial = SIMD3<Float>(mid.x, 0, mid.z) * (inwards ? -1 : 1)
            builder.triangle(a, b, c, facing: radial)
            builder.triangle(a, c, d, facing: radial)
        }
    }

    /// A closed cylinder: `rows` bands of `segments` quads, fans to a centre at the bottom and top.
    static func cylinder(radius: Float = 0.04, height: Float = 0.1, segments: Int = 48, rows: Int = 10) throws -> TriangleMesh {
        var builder = Builder()
        let rings = (0...rows).map { ring(radius, height * Float($0) / Float(rows), segments, into: &builder) }
        for row in 0..<rows { wall(rings[row], rings[row + 1], into: &builder) }
        let bottom = builder.vertex(SIMD3(0, 0, 0)), top = builder.vertex(SIMD3(0, height, 0))
        for s in 0..<segments {
            builder.triangle(bottom, rings[0][s], rings[0][(s + 1) % segments], facing: SIMD3(0, -1, 0))
            builder.triangle(top, rings[rows][s], rings[rows][(s + 1) % segments], facing: SIMD3(0, 1, 0))
        }
        return try builder.mesh
    }

    /// A closed tube (a thick-walled pipe): outer and inner walls, flat annuli at both ends.
    static func tube(outer: Float = 0.05, inner: Float = 0.035, height: Float = 0.1, segments: Int = 64, rows: Int = 8) throws -> TriangleMesh {
        var builder = Builder()
        let outside = (0...rows).map { ring(outer, height * Float($0) / Float(rows), segments, into: &builder) }
        let inside = (0...rows).map { ring(inner, height * Float($0) / Float(rows), segments, into: &builder) }
        for row in 0..<rows {
            wall(outside[row], outside[row + 1], into: &builder)
            wall(inside[row], inside[row + 1], inwards: true, into: &builder)
        }
        for (level, facing) in [(0, SIMD3<Float>(0, -1, 0)), (rows, SIMD3<Float>(0, 1, 0))] {
            for s in 0..<segments {
                let a = inside[level][s], b = outside[level][s]
                let c = outside[level][(s + 1) % segments], d = inside[level][(s + 1) % segments]
                builder.triangle(a, b, c, facing: facing)
                builder.triangle(a, c, d, facing: facing)
            }
        }
        return try builder.mesh
    }

    /// A dome (half sphere) standing on a flat ring of floor around it, joined at the dome's rim:
    /// a scan with the table still in it. The only boundary is the floor's outer edge.
    static func domeOnFloor(radius: Float = 0.06, rings: Int = 12, segments: Int = 48) throws -> TriangleMesh {
        var builder = Builder()
        let top = builder.vertex(SIMD3(0, radius, 0))
        let levels = (1...rings).map { level -> [UInt32] in
            let theta = Float.pi / 2 * Float(level) / Float(rings)
            let y = level == rings ? 0 : radius * cos(theta)
            return ring(radius * sin(theta), y, segments, into: &builder)
        }
        for s in 0..<segments {
            let a = levels[0][s], b = levels[0][(s + 1) % segments]
            builder.triangle(top, a, b, facing: (builder.positions[Int(a)] + builder.positions[Int(b)]) / 2)
        }
        for level in 0..<(rings - 1) {
            let upper = levels[level], lower = levels[level + 1]
            for s in 0..<segments {
                let a = lower[s], b = lower[(s + 1) % segments], c = upper[(s + 1) % segments], d = upper[s]
                let outward = (builder.positions[Int(a)] + builder.positions[Int(c)]) / 2
                builder.triangle(a, b, c, facing: outward)
                builder.triangle(a, c, d, facing: outward)
            }
        }
        let floor = ring(radius * 2, 0, segments, into: &builder)
        let rim = levels[rings - 1]
        for s in 0..<segments {
            let a = rim[s], b = floor[s], c = floor[(s + 1) % segments], d = rim[(s + 1) % segments]
            builder.triangle(a, b, c, facing: SIMD3(0, 1, 0))
            builder.triangle(a, c, d, facing: SIMD3(0, 1, 0))
        }
        return try builder.mesh
    }

    /// The textured bumpy sphere of `Fixtures` (UV seam, pole fans).
    static func sphere(rings: Int = 40, segments: Int = 80) throws -> TriangleMesh {
        try Fixtures.bumpySphere(rings: rings, segments: segments)
    }

    /// The bumpy sphere at twice the density (4.7 mm between rings): one-ring holes stay small.
    static func fineSphere() throws -> TriangleMesh { try sphere(rings: 80, segments: 160) }

    /// A vertex of `fineSphere` (161 per ring: the seam column repeats).
    static func fineVertex(ring: Int, segment: Int) -> UInt32 { UInt32(ring * 161 + segment) }

    static let sphereCenter = SIMD3<Float>(0.02, 0.15, -0.01)
    static let sphereRadius: Float = 0.12

    /// The mesh without the triangles `drop` picks (by centroid), unused vertices removed.
    static func removing(_ mesh: TriangleMesh, where drop: (SIMD3<Float>) -> Bool) throws -> TriangleMesh {
        var indices: [UInt32] = []
        for t in 0..<mesh.triangleCount {
            let (a, b, c) = mesh.triangle(t)
            if !drop((a + b + c) / 3) { indices += mesh.indices[t * 3..<t * 3 + 3] }
        }
        return try TriangleMesh(
            positions: mesh.positions, indices: indices, normals: mesh.normals, uvs: mesh.uvs, material: mesh.material
        ).compacted()
    }

    /// The mesh without every triangle that uses one of `vertices`: a small hole around each.
    static func punching(_ mesh: TriangleMesh, around vertices: Set<UInt32>) throws -> TriangleMesh {
        var indices: [UInt32] = []
        for t in 0..<mesh.triangleCount {
            let corners = mesh.indices[t * 3..<t * 3 + 3]
            if corners.allSatisfy({ !vertices.contains($0) }) { indices += corners }
        }
        return try TriangleMesh(
            positions: mesh.positions, indices: indices, normals: mesh.normals, uvs: mesh.uvs, material: mesh.material
        ).compacted()
    }

    /// Every triangle `turn` picks (by index) runs the other way.
    static func turning(_ mesh: TriangleMesh, where turn: (Int) -> Bool) throws -> TriangleMesh {
        var indices = mesh.indices
        for t in 0..<mesh.triangleCount where turn(t) { indices.swapAt(t * 3 + 1, t * 3 + 2) }
        return try TriangleMesh(positions: mesh.positions, indices: indices)
    }

    /// Positions as a USDA text layer stores them in meters: six decimals.
    static func roundedToMicrometres(_ mesh: TriangleMesh) throws -> TriangleMesh {
        let positions = mesh.positions.map { ($0 * Float(1_000_000)).rounded(.toNearestOrEven) / Float(1_000_000) }
        return try TriangleMesh(positions: positions, indices: mesh.indices, normals: mesh.normals, uvs: mesh.uvs, material: mesh.material)
    }

    /// The triangles of a 3MF model part, as a mesh.
    static func mesh(from threeMF: Data) throws -> TriangleMesh {
        let zip = try ParsedZip(threeMF)
        let model = try XMLCollector.parse(try zip.require("3D/3dmodel.model"))
        let positions = model.all("vertex").map { SIMD3(Float($0["x"]!)!, Float($0["y"]!)!, Float($0["z"]!)!) }
        let indices = model.all("triangle").flatMap { [UInt32($0["v1"]!)!, UInt32($0["v2"]!)!, UInt32($0["v3"]!)!] }
        return try TriangleMesh(positions: positions, indices: indices)
    }
}

extension ParsedZip {
    struct MissingEntry: Error {
        let name: String
    }

    func require(_ name: String) throws -> Data {
        guard let data = self[name] else { throw MissingEntry(name: name) }
        return data
    }
}
