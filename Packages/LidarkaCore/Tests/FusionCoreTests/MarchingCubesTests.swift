import Foundation
import MeshCore
import Testing
@testable import FusionCore

/// A voxel field filled straight from a function: the blocks of a box around the origin.
struct AnalyticField {
    let map: VoxelBlockMap
    let voxels: [Voxel]
    let voxelSize: Float

    init(voxelSize: Float, blocks range: ClosedRange<Int32>, value: (SIMD3<Float>) -> Voxel) {
        var coordinates: [SIMD3<Int32>] = []
        for z in range { for y in range { for x in range { coordinates.append(SIMD3(x, y, z)) } } }
        var map = VoxelBlockMap(capacity: coordinates.count)
        map.insert(coordinates)
        var voxels = [Voxel](repeating: Voxel(), count: map.count * VoxelBlock.voxelCount)
        for (block, coordinate) in map.coordinates.enumerated() {
            for index in 0..<VoxelBlock.voxelCount {
                let global = coordinate &* 8 &+ VoxelBlock.local(index)
                voxels[block * 512 + index] = value((SIMD3<Float>(global) + 0.5) * voxelSize)
            }
        }
        self.map = map
        self.voxels = voxels
        self.voxelSize = voxelSize
    }

    var field: VoxelField {
        VoxelField(blocks: map, voxelSize: voxelSize) { [voxels] in voxels[$0] }
    }
}

/// Every directed edge appears once and its reverse once: closed and consistently oriented.
func isClosedAndOriented(_ mesh: TriangleMesh) -> Bool {
    var directed: [Int64: Int] = [:]
    for t in 0..<mesh.triangleCount {
        for c in 0..<3 {
            let a = Int64(mesh.indices[t * 3 + c]), b = Int64(mesh.indices[t * 3 + (c + 1) % 3])
            directed[a << 32 | b, default: 0] += 1
        }
    }
    for (key, count) in directed {
        let a = key >> 32, b = key & 0xFFFF_FFFF
        if count != 1 || directed[b << 32 | a] != 1 { return false }
    }
    return true
}

@Suite("Marching cubes: the generated table and extraction")
struct MarchingCubesTests {
    @Test func edgesJoinCornersThatDifferInOneBit() {
        #expect(MarchingCubes.edgeCorners.count == 12)
        for (edge, (a, b)) in MarchingCubes.edgeCorners.enumerated() {
            #expect(a ^ b == 1 << (edge / 4))
            #expect(a < b)
        }
        #expect(Set(MarchingCubes.edgeCorners.map { "\($0.0)-\($0.1)" }).count == 12)
    }

    @Test func emptyAndFullCubesMakeNothing() {
        #expect(MarchingCubes.triangles[0].isEmpty)
        #expect(MarchingCubes.triangles[255].isEmpty)
        #expect(MarchingCubes.maxTrianglesPerCube >= 4 && MarchingCubes.maxTrianglesPerCube <= 8)
    }

    @Test func everyCaseUsesExactlyItsCutEdges() {
        for config in 0..<256 {
            let cut = Set((0..<12).filter { edge in
                let (a, b) = MarchingCubes.edgeCorners[edge]
                return (config >> a & 1) != (config >> b & 1)
            })
            let used = Set(MarchingCubes.triangles[config].flatMap { [$0.0, $0.1, $0.2] })
            #expect(used == cut, "case \(config)")
        }
    }

    @Test func aSingleInsideCornerMakesOneTriangleFacingAway() {
        // Corner 0 inside: the triangle's normal points to +x+y+z (out of the solid).
        let triangles = MarchingCubes.triangles[1]
        #expect(triangles.count == 1)
        let t = triangles[0]
        func mid(_ e: Int) -> SIMD3<Float> {
            let (a, b) = MarchingCubes.edgeCorners[e]
            return (SIMD3<Float>(MarchingCubes.cornerOffset(a)) + SIMD3<Float>(MarchingCubes.cornerOffset(b))) / 2
        }
        let n = faceNormal(mid(t.0), mid(t.1), mid(t.2))
        #expect(n.x > 0 && n.y > 0 && n.z > 0)
    }

    @Test func aSphereComesOutClosedOrientedAndOnTheSurface() throws {
        let radius: Float = 0.1, voxel: Float = 0.01
        let truncation = voxel * 4
        let analytic = AnalyticField(voxelSize: voxel, blocks: -2...1) { p in
            Voxel(tsdf: max(-1, min(1, (length(p) - radius) / truncation)), weight: 1)
        }
        let mesh = MarchingCubes.extract(analytic.field)
        #expect(mesh.triangleCount > 500)
        #expect(isClosedAndOriented(mesh))
        for p in mesh.positions {
            #expect(abs(length(p) - radius) < voxel * 0.15)
        }
        // Outward: every face normal points away from the centre.
        for t in 0..<mesh.triangleCount {
            let (a, b, c) = mesh.triangle(t)
            #expect(dot(faceNormal(a, b, c), (a + b + c) / 3) > 0)
        }
    }

    @Test(arguments: [1, 2, 3, 4, 5])
    func randomFieldsGiveWatertightOrientedSurfaces(seed: UInt64) {
        var random = SplitMix64(seed: seed)
        var values: [Float] = (0..<(16 * 16 * 16)).map { _ in Float(random.next() % 2000) / 1000 - 1 }
        // The outer layer is outside, so every surface closes inside the volume.
        for z in 0..<16 { for y in 0..<16 { for x in 0..<16 where [x, y, z].contains(0) || [x, y, z].contains(15) {
            values[x + 16 * y + 256 * z] = 0.5
        } } }
        let analytic = AnalyticField(voxelSize: 1, blocks: 0...1) { p in
            let i = Int(p.x - 0.5), j = Int(p.y - 0.5), k = Int(p.z - 0.5)
            return Voxel(tsdf: values[i + 16 * j + 256 * k] == 0 ? 0.001 : values[i + 16 * j + 256 * k], weight: 1)
        }
        let mesh = MarchingCubes.extract(analytic.field)
        #expect(mesh.triangleCount > 0)
        #expect(isClosedAndOriented(mesh))
    }

    @Test func unobservedCornersMakeNoSurface() {
        let analytic = AnalyticField(voxelSize: 0.01, blocks: -1...0) { p in
            Voxel(tsdf: p.x < 0 ? -0.5 : 0.5, weight: p.y < 0 ? 1 : 0)
        }
        let mesh = MarchingCubes.extract(analytic.field)
        #expect(mesh.triangleCount > 0)
        for p in mesh.positions {
            #expect(p.y < 0.001)
            #expect(abs(p.x) < 0.006)
        }
        #expect(MarchingCubes.extract(analytic.field, options: .init(minWeight: 2)).triangleCount == 0)
    }

    @Test func theFlatTableMatchesTheCases() {
        let width = MarchingCubes.maxTrianglesPerCube * 3 + 1
        let table = MarchingCubes.flatTable
        #expect(table.count == 256 * width)
        for config in [0, 1, 7, 90, 165, 255] {
            let list = MarchingCubes.triangles[config]
            #expect(table[config * width + list.count * 3] == -1)
            if let first = list.first {
                #expect(table[config * width] == Int8(first.0))
            }
        }
    }
}
