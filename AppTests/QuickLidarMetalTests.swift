import Foundation
import FusionCore
import Metal
import simd
import Testing
@testable import Lidarka

/// The Metal kernels against FusionCore's CPU reference (the oracle): the same frames fuse to the
/// same blocks and, within half precision, the same voxels; the live mesh has marching cubes'
/// triangles; «Обмежити» cuts both. Runs in the Simulator's Metal.
@Suite("Quick LiDAR: Metal fusion against the CPU reference", .enabled(if: QuickLidarFixtures.hasMetal))
struct QuickLidarMetalTests {
    static let parameters = FusionParameters(voxelSize: 0.01, blockCapacity: 40_000)

    static func frames(_ count: Int = 8, noise: Float = 0.002) -> [DepthFrame] {
        SyntheticScene.orbit(target: QuickLidarFixtures.target, radius: 0.8, height: 0.3, count: count)
            .enumerated()
            .map { i, pose in
                QuickLidarFixtures.scene.depthFrame(
                    intrinsics: .lidarDepth, cameraToWorld: pose, noise: noise, seed: UInt64(i + 1), timestamp: Double(i) / 30)
            }
    }

    static func fused(_ frames: [DepthFrame]) throws -> (MetalFusionEngine, TSDFVolume) {
        let engine = try MetalFusionEngine(parameters: parameters)
        let volume = TSDFVolume(parameters: parameters)
        for frame in frames {
            engine.integrate(frame)
            volume.integrate(frame)
        }
        engine.waitUntilIdle()
        return (engine, volume)
    }

    /// The live mesh's triangle counts (and every triangle the volume has), the kernel's raw
    /// counters and its vertices (position, normal; 6 floats a vertex).
    static func preview(_ engine: MetalFusionEngine, capacity: Int = 400_000, stride: Int = 1) throws
        -> (good: Int, partial: Int, wanted: Int, raw: [UInt32], vertices: [Float]) {
        let vertices = try #require(engine.device.makeBuffer(length: capacity * 72, options: .storageModeShared))
        let length = MetalFusionEngine.previewCountersLength
        let counters = try #require(engine.device.makeBuffer(length: length, options: .storageModeShared))
        let commandBuffer = try #require(engine.queue.makeCommandBuffer())
        let encoded = engine.encodePreview(into: commandBuffer, vertices: vertices, capacity: capacity, counters: counters, stride: stride)
        #expect(encoded == stride)
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        let counts = MetalFusionEngine.previewCounts(counters, capacity: capacity)
        let raw = Array(UnsafeBufferPointer(start: counters.contents().assumingMemoryBound(to: UInt32.self), count: length / 4))
        let floats = vertices.contents().assumingMemoryBound(to: Float.self)
        return (counts.good, counts.partial, counts.wanted, raw, Array(UnsafeBufferPointer(start: floats, count: capacity * 18)))
    }

    /// The triangles in `slots` of a preview's vertices: 9 floats each (three positions).
    static func triangles(_ vertices: [Float], in slots: Range<Int>) -> [[Float]] {
        slots.map { t in (0..<3).flatMap { k in vertices[(t * 18 + k * 6)..<(t * 18 + k * 6 + 3)] } }
    }

    @Test func theKernelFusesLikeTheReference() throws {
        let (engine, volume) = try Self.fused(Self.frames())
        #expect(engine.allocatedBlocks == volume.blocks.count)
        #expect(engine.blocks.coordinates == volume.blocks.coordinates)
        let gpu = engine.field(), cpu = volume.field
        var observed = 0, mismatched = 0, offTSDF = 0
        var worstTSDF: Float = 0, worstWeight: Float = 0, sumTSDF: Float = 0
        for index in 0..<(volume.blocks.count * VoxelBlock.voxelCount) {
            let a = gpu.voxel(index), b = cpu.voxel(index)
            if (a.weight > 0) != (b.weight > 0) {
                mismatched += 1
                continue
            }
            guard b.weight > 0 else { continue }
            observed += 1
            let difference = abs(a.tsdf - b.tsdf)
            sumTSDF += difference
            if difference >= 0.01 { offTSDF += 1 }
            worstTSDF = max(worstTSDF, difference)
            worstWeight = max(worstWeight, abs(a.weight - b.weight) / max(b.weight, 1))
        }
        #expect(observed > 50_000)
        // Rounding at a skip threshold may flip a voxel or two; nothing systematic.
        #expect(Double(mismatched) < Double(observed) * 0.001)
        // Half precision, rounded after every frame: all but a few voxels agree within 0.01. The few
        // sit on depth edges, where float rounding can pick the neighbouring pixel (box vs floor).
        #expect(Double(offTSDF) < Double(observed) * 0.001, "\(offTSDF) of \(observed), worst \(worstTSDF)")
        #expect(sumTSDF / Float(observed) < 0.002)
        #expect(worstTSDF < 0.5)
        #expect(worstWeight < 0.01)
    }

    @Test func theLiveMeshHasMarchingCubesTriangles() throws {
        let (engine, volume) = try Self.fused(Self.frames())
        let mesh = try Self.preview(engine)
        let reference = MarchingCubes.extract(volume.field, options: .init(minWeight: QuickLidarPolicy.minExtractionWeight))
        let shown = mesh.good + mesh.partial
        #expect(reference.triangleCount > 5_000)
        #expect(abs(shown - reference.triangleCount) <= reference.triangleCount / 50)
        // Eight looks are not enough for «знято»: everything is «частково».
        #expect(mesh.partial > mesh.good)
        // The partial triangles fill the buffer from the back; their corners lie on the scene.
        let capacity = 400_000
        var worst: Float = 0
        for t in stride(from: capacity - mesh.partial, to: capacity, by: max(1, mesh.partial / 300)) {
            for k in 0..<3 {
                let base = (t * 3 + k) * 6
                let p = SIMD3(mesh.vertices[base], mesh.vertices[base + 1], mesh.vertices[base + 2])
                worst = max(worst, abs(QuickLidarFixtures.scene.signedDistance(p)))
            }
        }
        #expect(worst < 0.01)
    }

    @Test func steadyLookingMakesItCaptured() throws {
        let frame = Self.frames(1, noise: 0)[0]
        // The far corners of a surface cube get faded weights: a couple of seconds of looking.
        let (engine, _) = try Self.fused(Array(repeating: frame, count: 64))
        let mesh = try Self.preview(engine)
        #expect(mesh.good > 0)
        #expect(mesh.good > mesh.partial)
    }

    /// A room has more triangles than the live mesh's buffer. What does not fit is left out; what
    /// is drawn is whole marching-cubes triangles, each in its own part. The two parts fill the
    /// buffer from opposite ends, so together they must never claim more slots than it has:
    /// otherwise a «знято» and a «частково» triangle write the same slot at once, and the slot
    /// draws a sliver stitched from two cubes metres apart.
    @Test(.timeLimit(.minutes(1)))
    func aFullLiveMeshDrawsOnlyWholeTriangles() throws {
        let engine = try MetalFusionEngine(parameters: Self.parameters)
        // Eight looks around («частково») and a long steady one at the first view («знято»).
        let still = Self.frames(1, noise: 0)[0]
        for frame in Self.frames() + Array(repeating: still, count: 24) { engine.integrate(frame) }
        engine.waitUntilIdle()
        let all = try Self.preview(engine)
        // Both parts are well over the small buffers below.
        try #require(all.good > 512 && all.partial > 512, "good \(all.good), partial \(all.partial)")
        #expect(all.wanted == all.good + all.partial)
        let good = Set(Self.triangles(all.vertices, in: 0..<all.good))
        let partial = Set(Self.triangles(all.vertices, in: (400_000 - all.partial)..<400_000))
        // A marching-cubes triangle never leaves its cube.
        let longest = Float(3).squareRoot() * Self.parameters.voxelSize * 1.001

        var runs = 0, overlapping = 0, drawn = 0, slivers = 0, wrongPart = 0
        for capacity in [64, 256] {
            for _ in 0..<10 {
                let mesh = try Self.preview(engine, capacity: capacity)
                runs += 1
                let front = min(Int(mesh.raw[0]), capacity), back = min(Int(mesh.raw[1]), capacity)
                if front + back > capacity { overlapping += 1 }
                // Full: every slot used, the rest counted as left out.
                #expect(mesh.good + mesh.partial == capacity)
                #expect(mesh.wanted == all.good + all.partial)
                for (slots, part) in [(0..<mesh.good, good), ((capacity - mesh.partial)..<capacity, partial)] {
                    for triangle in Self.triangles(mesh.vertices, in: slots) {
                        drawn += 1
                        let p = (0..<3).map { SIMD3(triangle[$0 * 3], triangle[$0 * 3 + 1], triangle[$0 * 3 + 2]) }
                        let edges = [simd_distance(p[0], p[1]), simd_distance(p[1], p[2]), simd_distance(p[2], p[0])]
                        if !edges.allSatisfy({ $0.isFinite && $0 <= longest }) { slivers += 1 }
                        if !part.contains(triangle) { wrongPart += 1 }
                    }
                }
            }
        }
        #expect(overlapping == 0, "\(overlapping) of \(runs) extractions wrote both parts into the same slots")
        #expect(slivers == 0, "\(slivers) of \(drawn) drawn triangles have an edge over √3 voxels")
        #expect(wrongPart == 0, "\(wrongPart) of \(drawn) drawn triangles are not their part's")
    }

    /// The corners of a drawn triangle.
    static func corners(_ triangle: [Float]) -> [SIMD3<Float>] {
        (0..<3).map { SIMD3(triangle[$0 * 3], triangle[$0 * 3 + 1], triangle[$0 * 3 + 2]) }
    }

    /// The area of the triangles whose centre is on the floor (y = 0.85) around the box, from 0.2 to
    /// 0.5 m out on x or z: a plane seen well from every view (0.84 m²).
    static func floorArea(_ triangles: [[Float]]) -> Float {
        triangles.reduce(0) { sum, triangle in
            let p = corners(triangle)
            let centre = (p[0] + p[1] + p[2]) / 3
            let out = max(abs(centre.x), abs(centre.z))
            guard out > 0.2, out < 0.5, abs(centre.y - 0.85) < 0.02 else { return sum }
            return sum + simd_length(simd_cross(p[1] - p[0], p[2] - p[0])) / 2
        }
    }

    /// A room outgrows the buffer: the live mesh goes over every 2nd or 4th voxel. Its triangles are
    /// still whole marching-cubes triangles, of cells `stride` voxels wide, each drawn once and the
    /// two parts apart; they cover what stride 1 covers (the floor around the box, a plane, within a
    /// few per cent) with several times fewer; and the kernels follow FusionCore's `PreviewExtraction`.
    @Test(.timeLimit(.minutes(1)), arguments: [2, 4])
    func coarseStridesDrawWholeTrianglesOfTheSameSurface(stride: Int) throws {
        let engine = try MetalFusionEngine(parameters: Self.parameters)
        let still = Self.frames(1, noise: 0)[0]
        for frame in Self.frames() + Array(repeating: still, count: 24) { engine.integrate(frame) }
        engine.waitUntilIdle()
        let capacity = 400_000
        let fine = try Self.preview(engine)
        let mesh = try Self.preview(engine, stride: stride)
        #expect(mesh.good > 0 && mesh.partial > 0)
        #expect(mesh.wanted == mesh.good + mesh.partial)
        #expect(Int(mesh.raw[0]) + Int(mesh.raw[1]) <= capacity)
        let drawn = Self.triangles(mesh.vertices, in: 0..<mesh.good)
            + Self.triangles(mesh.vertices, in: (capacity - mesh.partial)..<capacity)
        let fineDrawn = Self.triangles(fine.vertices, in: 0..<fine.good)
            + Self.triangles(fine.vertices, in: (capacity - fine.partial)..<capacity)

        // A cell's triangle never leaves it: no edge longer than its diagonal.
        let longest = Float(3).squareRoot() * Float(stride) * Self.parameters.voxelSize * 1.001
        var slivers = 0
        var solid: [[Float]] = []
        for triangle in drawn {
            let p = Self.corners(triangle)
            let edges = [simd_distance(p[0], p[1]), simd_distance(p[1], p[2]), simd_distance(p[2], p[0])]
            if !edges.allSatisfy({ $0.isFinite && $0 <= longest }) { slivers += 1 }
            if simd_length(simd_cross(p[1] - p[0], p[2] - p[0])) > 0 { solid.append(triangle) }
        }
        #expect(slivers == 0, "\(slivers) of \(drawn.count) triangles have an edge over √3 · \(stride) voxels")
        #expect(Set(solid).count == solid.count, "a triangle drawn twice")

        // About stride² times fewer where stride 1 is whole; here only about half that: the floor far
        // out, seen at a low angle, is patchy at stride 1, and the coarse corners fill its gaps.
        #expect(drawn.count * stride * stride < fineDrawn.count * 2, "stride 1: \(fineDrawn.count), stride \(stride): \(drawn.count)")
        let reference = PreviewExtraction.extract(
            engine.field(), stride: stride, options: .init(minWeight: QuickLidarPolicy.minExtractionWeight))
        #expect(abs(drawn.count - reference.triangleCount) <= reference.triangleCount / 50,
                "GPU \(drawn.count), reference \(reference.triangleCount)")

        let fineFloor = Self.floorArea(fineDrawn), coarseFloor = Self.floorArea(drawn)
        #expect(abs(fineFloor - 0.84) < 0.03)
        #expect(abs(coarseFloor - fineFloor) / fineFloor < 0.03, "floor: stride 1 \(fineFloor) m², stride \(stride) \(coarseFloor) m²")
    }

    /// The live mesh itself: when an extraction wants more than the buffer, the next goes coarser
    /// and fits whole, and the stride then stays put.
    @MainActor
    @Test(.timeLimit(.minutes(1)))
    func theLiveMeshGoesCoarserInsteadOfLeavingCubesOut() async throws {
        let (engine, _) = try Self.fused(Self.frames())
        let whole = try Self.preview(engine)
        // 60 % of the scene's triangles: stride 1 would leave 40 % out.
        let preview = try QuickLidarPreview(engine: engine, capacity: (whole.good + whole.partial) * 3 / 5)
        #expect(preview.stride == 1)
        preview.update()
        #expect(await eventually { preview.updates == 1 })
        #expect(preview.triangles.stride == 1)
        #expect(preview.triangles.isFull)
        #expect(preview.stride == 2)
        for update in 2...4 {
            preview.update()
            #expect(await eventually { preview.updates == update })
            #expect(preview.triangles.stride == 2)
            #expect(!preview.triangles.isFull)
            #expect(preview.stride == 2)
        }
    }

    @Test func theBoxCutsTheLiveMeshAndTheField() throws {
        let (engine, _) = try Self.fused(Self.frames())
        let whole = try Self.preview(engine)
        let wholeField = MarchingCubes.extract(engine.field())
        let box = FusionBounds(center: SIMD3(0, 1.1, 0), size: 0.2)
        engine.bounds = box
        let cut = try Self.preview(engine)
        let cutField = MarchingCubes.extract(engine.field())
        #expect(cut.good + cut.partial > 0)
        #expect(cut.good + cut.partial < (whole.good + whole.partial) / 2)
        #expect(cutField.triangleCount > 0)
        #expect(cutField.triangleCount < wholeField.triangleCount / 2)
        let margin: Float = 0.02
        #expect(cutField.positions.allSatisfy { box.contains($0, margin: margin) })
        // Coarse cells are cut by their centre too.
        engine.bounds = nil
        let coarse = try Self.preview(engine, stride: 2)
        engine.bounds = box
        let coarseCut = try Self.preview(engine, stride: 2)
        #expect(coarseCut.good + coarseCut.partial > 0)
        #expect(coarseCut.good + coarseCut.partial < (coarse.good + coarse.partial) / 2)
        let drawn = Self.triangles(coarseCut.vertices, in: 0..<coarseCut.good)
            + Self.triangles(coarseCut.vertices, in: (400_000 - coarseCut.partial)..<400_000)
        #expect(drawn.flatMap(Self.corners).allSatisfy { box.contains($0, margin: 0.03) })
    }

    @Test func halfFloatsDecode() {
        #expect(MetalFusionEngine.float(fromHalf: 0x3C00) == 1)
        #expect(MetalFusionEngine.float(fromHalf: 0xBC00) == -1)
        #expect(MetalFusionEngine.float(fromHalf: 0x3800) == 0.5)
        #expect(MetalFusionEngine.float(fromHalf: 0x5400) == 64)
        #expect(MetalFusionEngine.float(fromHalf: 0x0000) == 0)
        #expect(MetalFusionEngine.float(fromHalf: 0x0001) == 0x1p-24)
        #expect(MetalFusionEngine.float(fromHalf: 0x7C00) == .infinity)
    }
}
