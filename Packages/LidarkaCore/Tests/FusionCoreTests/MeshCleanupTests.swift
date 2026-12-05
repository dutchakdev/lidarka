import Foundation
import MeshCore
import Testing
@testable import FusionCore

@Suite("Mesh cleanup: debris, slivers, normals")
struct MeshCleanupTests {
    /// A closed sphere of marching-cubes triangles, centred at `centre`.
    static func sphere(_ centre: SIMD3<Float>, radius: Float, voxel: Float = 0.01) -> TriangleMesh {
        let analytic = AnalyticField(voxelSize: voxel, blocks: -3...2) { p in
            Voxel(tsdf: max(-1, min(1, (length(p - centre) - radius) / (voxel * 4))), weight: 1)
        }
        return MarchingCubes.extract(analytic.field)
    }

    static func merged(_ meshes: [TriangleMesh]) -> TriangleMesh {
        var positions: [SIMD3<Float>] = [], indices: [UInt32] = []
        for mesh in meshes {
            let base = UInt32(positions.count)
            positions += mesh.positions
            indices += mesh.indices.map { $0 + base }
        }
        return try! TriangleMesh(positions: positions, indices: indices)
    }

    @Test func smallPiecesGoTheLargestStays() {
        let big = Self.sphere(SIMD3(0, 0, 0), radius: 0.12)
        let small = Self.sphere(SIMD3(0.18, 0, 0), radius: 0.012)
        #expect(small.triangleCount > 0 && small.triangleCount < 60)
        let result = MeshCleanup.clean(Self.merged([big, small]))
        #expect(result.removedComponents == 1)
        #expect(result.removedTriangles == small.triangleCount)
        #expect(result.mesh.triangleCount == big.triangleCount)
        #expect(result.mesh.vertexCount == big.vertexCount)
        #expect(isClosedAndOriented(result.mesh))
    }

    @Test func piecesBelowTheShareOfTheLargestGoToo() {
        let big = Self.sphere(SIMD3(0, 0, 0), radius: 0.12)
        let medium = Self.sphere(SIMD3(0.2, 0, 0), radius: 0.03)
        let options = MeshCleanup.Options(minComponentTriangles: 10, minComponentShare: 0.5)
        #expect(MeshCleanup.clean(Self.merged([big, medium]), options: options).removedComponents == 1)
        #expect(MeshCleanup.clean(Self.merged([big, medium]), options: .init(minComponentTriangles: 10, minComponentShare: 0)).removedComponents == 0)
    }

    @Test func aSmallScanIsNeverEmptied() {
        let tiny = Self.sphere(SIMD3(0, 0, 0), radius: 0.012)
        let result = MeshCleanup.clean(tiny)
        #expect(result.mesh.triangleCount == tiny.triangleCount)
        #expect(result.removedComponents == 0)
    }

    @Test func zeroAreaTrianglesAreDropped() throws {
        let mesh = try TriangleMesh(
            positions: [SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 1, 0), SIMD3(2, 0, 0)],
            indices: [0, 1, 2, 0, 1, 3])
        let result = MeshCleanup.clean(mesh, options: .init(minComponentTriangles: 1, minComponentShare: 0))
        #expect(result.mesh.triangleCount == 1)
        #expect(result.mesh.vertexCount == 3)
    }

    @Test func vertexNormalsPointOutOfASphere() {
        let mesh = MeshCleanup.withVertexNormals(Self.sphere(SIMD3(0, 0, 0), radius: 0.1))
        let normals = try! #require(mesh.normals)
        #expect(normals.count == mesh.vertexCount)
        for (p, n) in zip(mesh.positions, normals) {
            #expect(abs(length(n) - 1) < 1e-4)
            #expect(dot(n, normalized(p)) > 0.9)
        }
    }
}
