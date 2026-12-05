import Foundation
import Testing
@testable import MeshCore

@Suite("Mesh simplification (meshoptimizer)")
struct MeshSimplifierTests {
    @Test func reachesTheTargetOnAScan() throws {
        let sphere = try Fixtures.bumpySphere(rings: 60, segments: 120, textureBytes: 100)
        let result = MeshSimplifier.simplify(sphere, targetTriangles: 2_000)
        let simplified = result.mesh
        #expect(simplified.triangleCount <= 2_000 && simplified.triangleCount > 1_800)
        #expect(simplified.vertexCount < sphere.vertexCount / 5)
        #expect(result.relativeError > 0 && result.relativeError < 0.05)
        // Attributes and material survive; every index is valid (the initialiser re-validates).
        #expect(simplified.normals?.count == simplified.vertexCount && simplified.uvs?.count == simplified.vertexCount)
        #expect(simplified.material == sphere.material)
        _ = try TriangleMesh(positions: simplified.positions, indices: simplified.indices,
                             normals: simplified.normals, uvs: simplified.uvs, material: simplified.material)
        // Still a closed, outward-facing shape of about the same size.
        #expect(Fixtures.signedVolume(simplified) > 0.9 * Fixtures.signedVolume(sphere))
        let before = try #require(sphere.bounds), after = try #require(simplified.bounds)
        #expect(((before.size - after.size) * (before.size - after.size)).sum().squareRoot() < 0.01)
    }

    @Test func keepsTheUVSeam() throws {
        // The seam is the meridian u = 0 / u = 1: each of its vertices exists twice, once per side.
        let sphere = try Fixtures.bumpySphere(rings: 40, segments: 80)
        let simplified = MeshSimplifier.simplify(sphere, targetTriangles: 800).mesh
        let uvs = try #require(simplified.uvs)
        // No triangle may stretch across the seam (u jumping from ~0 to ~1 inside one triangle).
        for triangle in 0..<simplified.triangleCount {
            let us = (0..<3).map { uvs[Int(simplified.indices[triangle * 3 + $0])].x }
            #expect(us.max()! - us.min()! < 0.5)
        }
        // Both sides of the seam still exist.
        #expect(uvs.contains { $0.x == 0 } && uvs.contains { $0.x == 1 })
    }

    @Test func targetAboveTheCountChangesNothing() throws {
        let cube = try Fixtures.cube()
        let result = MeshSimplifier.simplify(cube, targetTriangles: 12)
        #expect(result.mesh == cube && result.relativeError == 0)
    }

    @Test func errorLimitStopsEarly() throws {
        let sphere = try Fixtures.bumpySphere(rings: 40, segments: 80)
        let limited = MeshSimplifier.simplify(sphere, targetTriangles: 10, options: .init(maxRelativeError: 0.001))
        #expect(limited.mesh.triangleCount > 10)
        #expect(limited.relativeError <= 0.001)
    }

    @Test func weldingMergesSplitCorners() throws {
        // Two triangles with their own copies of the shared edge's vertices.
        let mesh = try TriangleMesh(
            positions: [[0, 0, 0], [1, 0, 0], [0, 1, 0], [1, 0, 0], [1, 1, 0], [0, 1, 0], [5, 5, 5]],
            indices: [0, 1, 2, 3, 4, 5])
        let welded = MeshSimplifier.welded(mesh)
        #expect(welded.vertexCount == 4)  // the unused (5, 5, 5) is gone too
        #expect(welded.triangleCount == 2)
        for triangle in 0..<2 {
            let before = mesh.triangle(triangle), after = welded.triangle(triangle)
            #expect(before.0 == after.0 && before.1 == after.1 && before.2 == after.2)
        }
    }

    @Test func weldingKeepsVerticesThatDifferInUV() throws {
        let mesh = try TriangleMesh(
            positions: [[0, 0, 0], [1, 0, 0], [0, 1, 0], [1, 0, 0]], indices: [0, 1, 2, 0, 3, 2],
            uvs: [[0, 0], [1, 0], [0, 1], [0.5, 0]])
        #expect(MeshSimplifier.welded(mesh).vertexCount == 4)
    }

    @Test func thinsAPointCloud() throws {
        // A LiDAR-like cloud: points on a surface, coloured by height.
        let positions = try Fixtures.bumpySphere(rings: 60, segments: 120).positions
        let colors = positions.map { SIMD3<UInt8>(UInt8(min(255, $0.y * 900)), 90, 40) }
        let cloud = try PointCloud(positions: positions, colors: colors)
        let thinned = MeshSimplifier.simplify(cloud, targetPoints: 1_000)
        let count = thinned.count
        // A grid decides which points stay, so the count lands at or a little below the target.
        #expect(count <= 1_000)
        #expect(count > 800)
        #expect(thinned.colors?.count == count)
        for (index, point) in thinned.positions.enumerated() {
            let source = try #require(positions.firstIndex(of: point))
            #expect(thinned.colors?[index] == colors[source])
        }
    }
}
