import Foundation
import FusionCore
import Metal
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

    /// The live mesh's triangle counts and its vertices (position, normal; 6 floats a vertex).
    static func preview(_ engine: MetalFusionEngine, capacity: Int = 400_000) throws -> (good: Int, partial: Int, vertices: [Float]) {
        let vertices = try #require(engine.device.makeBuffer(length: capacity * 72, options: .storageModeShared))
        let counters = try #require(engine.device.makeBuffer(length: 8, options: .storageModeShared))
        let commandBuffer = try #require(engine.queue.makeCommandBuffer())
        engine.encodePreview(into: commandBuffer, vertices: vertices, capacity: capacity, counters: counters)
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        let (good, partial) = MetalFusionEngine.previewCounts(counters, capacity: capacity)
        let floats = vertices.contents().assumingMemoryBound(to: Float.self)
        return (good, partial, Array(UnsafeBufferPointer(start: floats, count: capacity * 18)))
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
