import Foundation
import MeshCore
import Testing
@testable import FusionCore

@Suite("Live mesh stride: the policy and the coarse extraction")
struct PreviewStrideTests {
    static let capacity = QuickLidarPolicy.previewTriangleCapacity

    static func next(_ stride: Int, _ wanted: Int) -> Int {
        QuickLidarPolicy.previewStride(current: stride, wanted: wanted, capacity: capacity)
    }

    // MARK: Policy

    @Test func coarserPastNinetyPercentFinerOnlyWithRoomToSpare() {
        #expect(QuickLidarPolicy.previewStrides == [1, 2, 4])
        #expect(Self.next(1, 0) == 1)
        #expect(Self.next(1, 360_000) == 1)
        #expect(Self.next(1, 360_001) == 2)
        // The bathroom from the owner's journal: 559 142 wanted at stride 1, about 140 000 at 2.
        #expect(Self.next(1, 559_142) == 2)
        // Too much for stride 2 as well: straight to 4.
        #expect(Self.next(1, 1_440_001) == 4)
        #expect(Self.next(2, 360_001) == 4)
        // The coarsest stays; past it the shared budget keeps whole triangles.
        #expect(Self.next(4, 2_000_000) == 4)
        // Finer only when the finer stride's estimate (× 4 per step) stays under 60 %.
        #expect(Self.next(2, 59_999) == 1)
        #expect(Self.next(2, 60_000) == 2)
        #expect(Self.next(2, 300_000) == 2)
        #expect(Self.next(4, 14_999) == 1)
        #expect(Self.next(4, 15_000) == 2)
        #expect(Self.next(4, 59_999) == 2)
        #expect(Self.next(4, 60_000) == 4)
    }

    @Test func oddInputsStayInBounds() {
        #expect(Self.next(3, 0) == 1)
        #expect(Self.next(0, 1_000_000) == 2)
        #expect(Self.next(8, 10) == 1)
        #expect(Self.next(2, -5) == 1)
        #expect(QuickLidarPolicy.previewStride(current: 1, wanted: 10, capacity: 0) == 4)
        for stride in -1...9 {
            for wanted in [0, 1, 50_000, 400_000, 10_000_000, Int.max / 4] {
                #expect(QuickLidarPolicy.previewStrides.contains(Self.next(stride, wanted)))
            }
        }
    }

    /// A scene with `room` triangles at stride 1 has about `room / s²` at stride s; real meshes are a
    /// little off that (here −20 % to +70 %: coarse corners fill the gaps of a patchy far floor).
    /// Whatever the room, the stride settles within two extractions and then never flips; a growing
    /// room only ever goes coarser, a shrinking one finer.
    @Test func theStrideSettlesAndNeverFlips() {
        let offs: [[Int: Double]] = [[1: 1, 2: 1.2, 4: 0.8], [1: 1, 2: 0.8, 4: 1.2], [1: 1, 2: 1.7, 4: 1.7]]
        for factor in offs {
            func wanted(_ room: Int, _ s: Int) -> Int { Int(Double(room) / Double(s * s) * factor[s]!) }
            for room in Swift.stride(from: 0, through: 8_000_000, by: 7_919) {
                var stride = 1
                var history: [Int] = []
                for _ in 0..<12 {
                    stride = Self.next(stride, wanted(room, stride))
                    history.append(stride)
                }
                #expect(Set(history.dropFirst(2)).count == 1, "room \(room): \(history)")
            }
            var stride = 1, last = 1
            for room in Swift.stride(from: 0, through: 8_000_000, by: 3_001) {
                stride = Self.next(stride, wanted(room, stride))
                #expect(stride >= last, "growing room \(room)")
                last = stride
            }
            for room in Swift.stride(from: 8_000_000, through: 0, by: -3_001) {
                stride = Self.next(stride, wanted(room, stride))
                #expect(stride <= last, "shrinking room \(room)")
                last = stride
            }
            #expect(stride == 1)
        }
    }

    // MARK: Extraction

    static func area(_ mesh: TriangleMesh, where keep: (SIMD3<Float>) -> Bool = { _ in true }) -> Float {
        var sum: Float = 0
        for t in 0..<mesh.triangleCount {
            let (a, b, c) = mesh.triangle(t)
            if keep((a + b + c) / 3) { sum += length(cross(b - a, c - a)) / 2 }
        }
        return sum
    }

    static func longestEdge(_ mesh: TriangleMesh) -> Float {
        var longest: Float = 0
        for t in 0..<mesh.triangleCount {
            let (a, b, c) = mesh.triangle(t)
            longest = max(longest, length(b - a), length(c - b), length(a - c))
        }
        return longest
    }

    /// Edges used by one triangle only: the borders of holes and of the observed part.
    static func borderEdges(_ mesh: TriangleMesh) -> Int {
        var uses: [Int64: Int] = [:]
        for t in 0..<mesh.triangleCount {
            for c in 0..<3 {
                let a = Int64(mesh.indices[t * 3 + c]), b = Int64(mesh.indices[t * 3 + (c + 1) % 3])
                uses[min(a, b) << 32 | max(a, b), default: 0] += 1
            }
        }
        return uses.values.filter { $0 == 1 }.count
    }

    @Test func strideOneIsMarchingCubes() {
        let analytic = AnalyticField(voxelSize: 0.01, blocks: -2...1) { p in
            Voxel(tsdf: max(-1, min(1, (length(p) - 0.1) / 0.04)), weight: 1)
        }
        let reference = MarchingCubes.extract(analytic.field)
        let mesh = PreviewExtraction.extract(analytic.field, stride: 1)
        #expect(mesh.triangleCount == reference.triangleCount)
        #expect(mesh.indices == reference.indices)
        #expect(zip(mesh.positions, reference.positions).allSatisfy { length($0 - $1) < 1e-6 })
    }

    /// Fully observed: every stride gives a closed, oriented sphere on the surface (shared faces
    /// agree, so no cracks), with about s² times fewer triangles.
    @Test(arguments: [2, 4])
    func aSphereStaysClosedAtEveryStride(stride: Int) {
        let radius: Float = 0.1, voxel: Float = 0.01
        let analytic = AnalyticField(voxelSize: voxel, blocks: -2...1) { p in
            Voxel(tsdf: max(-1, min(1, (length(p) - radius) / (voxel * 4))), weight: 1)
        }
        let fine = MarchingCubes.extract(analytic.field)
        let mesh = PreviewExtraction.extract(analytic.field, stride: stride)
        #expect(isClosedAndOriented(mesh))
        #expect(mesh.positions.allSatisfy { abs(length($0) - radius) < voxel * 0.15 })
        #expect(Self.longestEdge(mesh) <= Float(3).squareRoot() * Float(stride) * voxel * 1.001)
        let ratio = Double(fine.triangleCount) / Double(mesh.triangleCount * stride * stride)
        #expect(ratio > 0.7 && ratio < 1.4, "\(fine.triangleCount) → \(mesh.triangleCount)")
    }

    /// Fusion writes only a short band behind a surface. A slanted wall seen from the front: the
    /// voxels more than 1.5 behind it were never observed. A coarse cell across it has corners
    /// deeper than that; they take the band's voxels around them, so the wall is still whole, its
    /// area that of stride 1 and its vertices on it.
    @Test(arguments: [2, 4])
    func aSlantedWallWithAShortBackBandStaysWhole(stride: Int) {
        let normal = normalized(SIMD3<Float>(0.6, 0.7, 0.4))
        let voxel: Float = 0.01
        let analytic = AnalyticField(voxelSize: voxel, blocks: -2...1) { p in
            let sdf = (0.003 - dot(p, normal)) / voxel
            return sdf < -1.5 ? Voxel(tsdf: 1, weight: 0) : Voxel(tsdf: min(1, sdf / 4), weight: 1)
        }
        // Away from the field's border, where the coarse cells reach past the blocks.
        let inside = { (p: SIMD3<Float>) in max(abs(p.x), abs(p.y), abs(p.z)) < 0.08 }
        let fine = Self.area(MarchingCubes.extract(analytic.field), where: inside)
        let mesh = PreviewExtraction.extract(analytic.field, stride: stride)
        let coarse = Self.area(mesh, where: inside)
        #expect(fine > 0.03)
        #expect(abs(coarse - fine) / fine < 0.03, "stride 1: \(fine) m², stride \(stride): \(coarse) m²")
        #expect(mesh.positions.filter(inside).allSatisfy { abs(dot($0, normal) - 0.003) < voxel * 0.05 })
        #expect(Self.longestEdge(mesh) <= Float(3).squareRoot() * Float(stride) * voxel * 1.001)
    }

    /// A floor in the top half of its blocks, seen at a low angle: fusion allocated no blocks above
    /// it. At stride 4 its cells reach up into them; those corners take the voxels below, so the
    /// floor is still drawn, whole and in place.
    @Test(arguments: [2, 4])
    func cornersInBlocksNeverAllocatedStillCloseTheSurface(stride: Int) {
        let voxel: Float = 0.01, height: Float = 0.063
        var map = VoxelBlockMap(capacity: 64)
        var coordinates: [SIMD3<Int32>] = []
        for z in Int32(-2)...1 { for x in Int32(-2)...1 { coordinates.append(SIMD3(x, 0, z)) } }
        map.insert(coordinates)
        var voxels = [Voxel](repeating: Voxel(), count: map.count * VoxelBlock.voxelCount)
        for (block, coordinate) in map.coordinates.enumerated() {
            for index in 0..<VoxelBlock.voxelCount {
                let p = (SIMD3<Float>(coordinate &* 8 &+ VoxelBlock.local(index)) + 0.5) * voxel
                let sdf = (p.y - height) / voxel
                voxels[block * VoxelBlock.voxelCount + index] = sdf < -1 ? Voxel() : Voxel(tsdf: min(1, sdf / 4), weight: 1)
            }
        }
        let field = VoxelField(blocks: map, voxelSize: voxel) { [voxels] in voxels[$0] }
        let inside = { (p: SIMD3<Float>) in max(abs(p.x), abs(p.z)) < 0.12 }
        let fine = Self.area(MarchingCubes.extract(field), where: inside)
        let mesh = PreviewExtraction.extract(field, stride: stride)
        #expect(fine > 0.05)
        #expect(abs(Self.area(mesh, where: inside) - fine) / fine < 0.01)
        #expect(mesh.positions.filter(inside).allSatisfy { abs($0.y - height) < voxel * 0.05 })
        // Past the last blocks the cells reach on, half a cell at most, near the floor.
        #expect(mesh.positions.allSatisfy { abs($0.y - height) < voxel * 0.5 && max(abs($0.x), abs($0.z)) < 0.16 + Float(stride) * voxel })
    }

    /// A fused ball seen from around and above and below: at strides 2 and 4 the same surface as
    /// stride 1 (area within 3 %, vertices within a millimetre), no more open edges, s² fewer triangles.
    @Test func aFusedBallKeepsItsSurfaceAtEveryStride() {
        let centre = SIMD3<Float>(0, 1, 0), radius: Float = 0.35
        let scene = SyntheticScene([.sphere(center: centre, radius: radius)])
        let volume = TSDFVolume(parameters: FusionParameters(voxelSize: 0.01, blockCapacity: 20_000))
        let poses = [Float(-0.7), 0, 0.7].flatMap {
            SyntheticScene.orbit(target: centre, radius: 1.0, height: $0, count: 8, startAngle: $0)
        }
        for (i, pose) in poses.enumerated() {
            volume.integrate(scene.depthFrame(intrinsics: .lidarDepth, cameraToWorld: pose, noise: 0.002, seed: UInt64(i + 1)))
        }
        let fine = PreviewExtraction.extract(volume.field, stride: 1)
        let fineArea = Self.area(fine)
        #expect(abs(fineArea - 4 * .pi * radius * radius) / fineArea < 0.03)
        for stride in [2, 4] {
            let mesh = PreviewExtraction.extract(volume.field, stride: stride)
            let area = Self.area(mesh)
            #expect(abs(area - fineArea) / fineArea < 0.03, "stride \(stride): \(area) m² against \(fineArea) m²")
            let error = mesh.positions.reduce(Float(0)) { $0 + abs(length($1 - centre) - radius) } / Float(mesh.positions.count)
            #expect(error < 0.001, "stride \(stride): mean distance \(error) m")
            #expect(Self.borderEdges(mesh) <= Self.borderEdges(fine))
            let ratio = Double(fine.triangleCount) / Double(mesh.triangleCount * stride * stride)
            #expect(ratio > 0.8 && ratio < 1.25, "stride \(stride): \(fine.triangleCount) → \(mesh.triangleCount)")
        }
    }
}
