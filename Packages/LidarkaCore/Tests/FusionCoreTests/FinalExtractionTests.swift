import Foundation
import MeshCore
import Testing
@testable import FusionCore

@Suite("The finalize's memory: the surface within a budget")
struct FinalExtractionTests {
    /// Wavy floors 0.4 m apart, as fusion leaves them seen from above (observed 2 voxels under the
    /// surface), filling `count` blocks of a pool of `capacity`. `emptyFirst`: block 0 holds no
    /// surface (what a one-block sample would count).
    static func wavyPool(blocks count: Int, capacity: Int, emptyFirst: Bool = false) -> VoxelField {
        let voxel: Float = 0.01, blockSize = voxel * 8
        func height(_ x: Float, _ z: Float, _ layer: Int) -> Float {
            Float(layer) * 0.4 + 0.06 * sinf(x / 0.11) * cosf(z / 0.17) + 0.2
        }
        var coordinates: [SIMD3<Int32>] = emptyFirst ? [SIMD3(-50, -50, -50)] : []
        let side = Int32(48)
        var layer = 0
        fill: while true {
            for bx in 0..<side {
                for bz in 0..<side {
                    let h = height((Float(bx) + 0.5) * blockSize, (Float(bz) + 0.5) * blockSize, layer)
                    let lo = Int32(((h - 0.13) / blockSize).rounded(.down)), hi = Int32(((h + 0.13) / blockSize).rounded(.down))
                    for by in lo...hi {
                        coordinates.append(SIMD3(bx, by, bz))
                        if coordinates.count == count { break fill }
                    }
                }
            }
            layer += 1
        }
        var map = VoxelBlockMap(capacity: capacity)
        map.insert(coordinates)
        let blocks = map.coordinates
        let layers = layer + 1
        return VoxelField(blocks: map, voxelSize: voxel) { index in
            let block = blocks[index / VoxelBlock.voxelCount]
            if emptyFirst, index < VoxelBlock.voxelCount { return Voxel(tsdf: 1, weight: 20) }
            let p = (SIMD3<Float>(block &* 8 &+ VoxelBlock.local(index % VoxelBlock.voxelCount)) + 0.5) * voxel
            var nearest = Float.infinity
            for layer in 0..<layers {
                let d = p.y - height(p.x, p.z, layer)
                if abs(d) < abs(nearest) { nearest = d }
            }
            guard nearest > -2 * voxel else { return Voxel(tsdf: -1, weight: 0) }
            return Voxel(tsdf: min(1, nearest / (4 * voxel)), weight: 20)
        }
    }

    /// No vertex off the grid, no triangle that is not one.
    static func expectValid(_ mesh: TriangleMesh, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(mesh.triangleCount > 0, sourceLocation: sourceLocation)
        #expect(mesh.positions.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }, sourceLocation: sourceLocation)
        let stats = MeshStats(mesh, longEdge: 1)
        #expect(stats.nonFiniteVertices == 0, sourceLocation: sourceLocation)
        #expect(mesh.indices.allSatisfy { Int($0) < mesh.positions.count }, sourceLocation: sourceLocation)
        var repeated = 0
        for t in 0..<mesh.triangleCount {
            let a = mesh.indices[t * 3], b = mesh.indices[t * 3 + 1], c = mesh.indices[t * 3 + 2]
            if a == b || b == c || a == c { repeated += 1 }
        }
        #expect(repeated == 0, sourceLocation: sourceLocation)
    }

    static func area(_ mesh: TriangleMesh) -> Float {
        (0..<mesh.triangleCount).reduce(0) { sum, t in
            let p = mesh.positions
            let a = p[Int(mesh.indices[t * 3])], b = p[Int(mesh.indices[t * 3 + 1])], c = p[Int(mesh.indices[t * 3 + 2])]
            return sum + length(cross(b - a, c - a)) / 2
        }
    }

    @Test func theBudgetFollowsTheMemoryLeft() {
        let mib = 1_048_576
        #expect(QuickLidarPolicy.finalGeometryBudget(availableMemory: nil) == QuickLidarPolicy.finalGeometryMaxBytes)
        #expect(QuickLidarPolicy.finalGeometryBudget(availableMemory: 100 * UInt64(mib)) == QuickLidarPolicy.finalGeometryMinBytes)
        #expect(QuickLidarPolicy.finalGeometryBudget(availableMemory: 1024 * UInt64(mib)) == 512 * mib)
        #expect(QuickLidarPolicy.finalGeometryBudget(availableMemory: 8 * 1024 * UInt64(mib)) == QuickLidarPolicy.finalGeometryMaxBytes)
        #expect(QuickLidarPolicy.finalGeometryBudget(availableMemory: .max) == QuickLidarPolicy.finalGeometryMaxBytes)
        // 768 MB at 200 B a triangle: 4 million triangles at most.
        #expect(QuickLidarPolicy.finalGeometryMaxBytes / QuickLidarPolicy.finalGeometryBytesPerTriangle == 4_026_531)
    }

    @Test func theFinestStrideUnderTheCapWins() {
        let cap = 4_000_000
        #expect(QuickLidarReconstruction.extractionStride(predictedFull: 1_000_000, maxTriangles: cap) == 1)
        #expect(QuickLidarReconstruction.extractionStride(predictedFull: 3_100_000, maxTriangles: cap) == 1)
        #expect(QuickLidarReconstruction.extractionStride(predictedFull: 3_300_000, maxTriangles: cap) == 2)
        // A full 6 GB pool (196 608 blocks) at the 62 triangles a block of a real room: stride 2.
        #expect(QuickLidarReconstruction.extractionStride(predictedFull: 196_608 * 62, maxTriangles: cap) == 2)
        #expect(QuickLidarReconstruction.extractionStride(predictedFull: 40_000_000, maxTriangles: cap) == 4)
        #expect(QuickLidarReconstruction.extractionStride(predictedFull: 400_000_000, maxTriangles: cap) == 4)
    }

    @Test func theLedgerCountsWhatAGrowingBufferHeld() {
        var ledger = ExtractionLedger()
        ledger.observe(SIMD4(1000, 0, 0, 0))
        #expect(ledger.peakBytes == 1500)  // grew from nothing: the copy's old half too
        ledger.observe(SIMD4(1000, 200, 0, 0))
        #expect(ledger.peakBytes == 1500 && ledger.bytes == 1200)
        ledger.observe(SIMD4(2000, 200, 0, 0))
        #expect(ledger.peakBytes == 3200)
        ledger.reset()
        #expect(ledger.bytes == 0 && ledger.peakBytes == 3200)
        #expect(ExtractionLedger.bytes([UInt32](repeating: 0, count: 10)) >= 40)
    }

    @Test func aPredictionMatchesTheCount() {
        let field = Self.wavyPool(blocks: 3000, capacity: 4096)
        let exact = MarchingCubes.countTriangles(field, blocks: (0..<Int32(field.blocks.count)).map { $0 }, minWeight: 1)
        #expect(exact == MarchingCubes.extract(field).triangleCount)
        let all = QuickLidarReconstruction.predictTriangles(field, minWeight: 1, sampleBlocks: 10_000)
        #expect(all.triangles == exact && all.sampled == 3000)
        let sampled = QuickLidarReconstruction.predictTriangles(field, minWeight: 1, sampleBlocks: 300)
        #expect(sampled.sampled == 300)
        #expect(abs(Double(sampled.triangles - exact)) / Double(exact) < 0.1, "predicted \(sampled.triangles), counted \(exact)")
    }

    /// A pool filled to 95 %, whose every voxel would outgrow the budget: the stage predicts it and
    /// extracts at stride 2, within the budget, a whole valid surface.
    @Test(.tags(.heavy), .heavyRuns) func aNearlyFullPoolExtractsCoarserWithinTheBudget() throws {
        let capacity = 4096
        let field = Self.wavyPool(blocks: capacity * 95 / 100, capacity: capacity)
        #expect(field.blocks.count == 3891)
        let unbounded = QuickLidarReconstruction.extractSurface(field, minWeight: 1, budget: nil, sampleBlocks: 2048)
        let full = unbounded.mesh.triangleCount
        // A budget a stride-1 extraction outgrows: its stage would need `full` × 200 bytes.
        let budget = full * QuickLidarPolicy.finalGeometryBytesPerTriangle / 2
        let (mesh, extraction) = QuickLidarReconstruction.extractSurface(field, minWeight: 1, budget: budget, sampleBlocks: 2048)
        print("""
            near-full pool: \(field.blocks.count) of \(capacity) blocks · every voxel \(full) triangles, extractor peak \(unbounded.extraction.peakBytes / 1000) kB \
            · budget \(budget / 1000) kB (cap \(extraction.maxTriangles)) → stride \(extraction.stride), \
            predicted \(extraction.predictedTriangles) (\(extraction.predictedFullTriangles) at stride 1), actual \(mesh.triangleCount), \
            extractor peak \(extraction.peakBytes / 1000) kB, \(extraction.attempts) attempt(s)
            """)
        #expect(full * QuickLidarPolicy.finalGeometryBytesPerTriangle > budget)
        #expect(extraction.stride == 2)
        #expect(extraction.attempts == 1 && !extraction.truncated)
        #expect(extraction.budgetBytes == budget && extraction.blocks == field.blocks.count)
        // The stage's bytes for what came out are within the budget, and the extractor's own
        // buffers (from their capacities) are a fraction of it and of the unbounded extraction's.
        #expect(mesh.triangleCount * QuickLidarPolicy.finalGeometryBytesPerTriangle <= budget)
        #expect(extraction.peakBytes <= budget / 2)
        #expect(extraction.peakBytes * 3 / 2 < unbounded.extraction.peakBytes)
        // The prediction holds within a quarter.
        let off = abs(Double(extraction.predictedTriangles - mesh.triangleCount)) / Double(mesh.triangleCount)
        #expect(off < 0.25, "predicted \(extraction.predictedTriangles), extracted \(mesh.triangleCount)")
        Self.expectValid(mesh)
        // The same surface, coarser: its area within a few per cent.
        let fine = Self.area(unbounded.mesh), coarse = Self.area(mesh)
        #expect(abs(coarse - fine) / fine < 0.05, "stride 1: \(fine) m², stride 2: \(coarse) m²")

        // Through the whole geometry stage (cleanup, simplification).
        let (final, report) = QuickLidarReconstruction.geometry(
            from: field, options: .init(targetTriangles: 20_000, mirrors: nil, memoryBudget: budget))
        #expect(report.extraction.stride == 2 && report.extraction.predictedTriangles == extraction.predictedTriangles)
        #expect(report.extraction.peakBytes <= budget / 2, "\(report.extraction) vs \(extraction)")
        #expect(report.extractedTriangles == mesh.triangleCount)
        Self.expectValid(final)
    }

    /// The prediction can miss (here it counts one empty block): the cap stops the extraction and
    /// a coarser stride follows, the peak still bounded.
    @Test func aWrongPredictionIsCaughtByTheCap() {
        let field = Self.wavyPool(blocks: 3000, capacity: 4096, emptyFirst: true)
        let full = MarchingCubes.extract(field).triangleCount
        let budget = full * QuickLidarPolicy.finalGeometryBytesPerTriangle / 3
        let (mesh, extraction) = QuickLidarReconstruction.extractSurface(field, minWeight: 1, budget: budget, sampleBlocks: 1)
        print("wrong prediction: predicted \(extraction.predictedFullTriangles) of \(full) → stride \(extraction.stride) after \(extraction.attempts) attempts, \(mesh.triangleCount) triangles, peak \(extraction.peakBytes / 1000) kB of a \(budget / 1000) kB budget")
        #expect(extraction.predictedFullTriangles == 0 && extraction.sampledBlocks == 1)
        #expect(extraction.attempts >= 2)
        #expect(extraction.stride >= 2 && !extraction.truncated)
        #expect(mesh.triangleCount <= extraction.maxTriangles)
        #expect(extraction.peakBytes <= budget / 2)
        Self.expectValid(mesh)
    }

    /// Not even stride 4 fits: the surface stops at the cap, said so.
    @Test func aBudgetTooSmallForStrideFourTruncates() {
        let field = Self.wavyPool(blocks: 2000, capacity: 2048)
        let budget = 1000 * QuickLidarPolicy.finalGeometryBytesPerTriangle
        let (mesh, extraction) = QuickLidarReconstruction.extractSurface(field, minWeight: 1, budget: budget, sampleBlocks: 2048)
        #expect(extraction.stride == 4 && extraction.truncated)
        #expect(extraction.maxTriangles == 1000)
        // It stops after the block that crossed the cap.
        #expect(mesh.triangleCount > 1000 && mesh.triangleCount < 1000 + 200)
        Self.expectValid(mesh)
    }

    @Test func withoutABudgetEveryVoxelAsBefore() {
        let field = Self.wavyPool(blocks: 1500, capacity: 2048)
        let (mesh, report) = QuickLidarReconstruction.geometry(from: field, options: .init(targetTriangles: 1_000_000, mirrors: nil))
        #expect(report.extraction.stride == 1 && report.extraction.budgetBytes == 0 && report.extraction.attempts == 1)
        #expect(report.extractedTriangles == MarchingCubes.extract(field).triangleCount)
        #expect(mesh.triangleCount > 0)
        // The finalize's options always carry a budget (the maximum where memory is unknown).
        #expect(QuickLidarReconstruction.GeometryOptions.for(.normal, availableMemory: nil).memoryBudget == QuickLidarPolicy.finalGeometryMaxBytes)
    }

    @Test func coarseSamplesAreDroppedBetweenBlocksWithoutChangingTheSurface() {
        let field = Self.wavyPool(blocks: 1200, capacity: 2048)
        var ledger = ExtractionLedger()
        let capped = PreviewExtraction.extract(field, stride: 2, options: .init(), maxTriangles: nil, ledger: &ledger)
        #expect(capped.complete)
        let plain = PreviewExtraction.extract(field, stride: 2)
        #expect(capped.mesh.triangleCount == plain.triangleCount)
        #expect(capped.mesh.indices == plain.indices)
    }
}
