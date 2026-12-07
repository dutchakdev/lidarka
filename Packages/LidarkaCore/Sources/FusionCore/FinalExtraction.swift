import Foundation
import MeshCore
#if os(iOS) || os(visionOS)
import os
#endif

// The finalize's memory (docs/dev/quick-lidar.md «Пам'ять фіналізації»): marching cubes over every
// voxel of a full pool would make millions of triangles, and the cleanup, the mirror filter and the
// simplifier each hold a few more copies of them, all on top of the pool itself. So the geometry
// stage predicts its triangles first and extracts at the finest stride that fits a memory budget
// (the live mesh's coarse cells, `PreviewExtraction`), with a hard cap behind the prediction.

extension QuickLidarPolicy {
    /// What the geometry stage holds at its peak per extracted triangle: the extraction's buffers,
    /// the cleaned copy, the mirror filter's and the simplifier's working sets. Measured on Linux:
    /// the peak resident size of `QuickLidarReconstruction.geometry` (release) was 160–165 bytes per
    /// triangle on synthetic pools of 0.3–6.3 million triangles, floors and walls alike
    /// (docs/dev/quick-lidar.md has the table); a quarter more for Darwin's allocator and real scans.
    public static let finalGeometryBytesPerTriangle = 200

    /// The budget at most, bytes: sized for the weakest device (6 GB, product plan §5), where the
    /// finalize also has the pool (≤ 384 MB), ARKit and the app around it.
    public static let finalGeometryMaxBytes = 768 * 1_048_576
    /// …and at least, so a small scene is never coarsened by a momentary dip.
    public static let finalGeometryMinBytes = 96 * 1_048_576
    /// The share of the memory still available (`os_proc_available_memory`) the stage may take.
    public static let finalGeometryMemoryShare = 0.5

    /// The geometry stage's budget for the memory the process may still use: half of it, between
    /// `finalGeometryMinBytes` and `finalGeometryMaxBytes` (unknown memory: the maximum).
    public static func finalGeometryBudget(availableMemory: UInt64?) -> Int {
        guard let availableMemory else { return finalGeometryMaxBytes }
        let share = Int(min(Double(availableMemory) * finalGeometryMemoryShare, Double(Int.max / 2)))
        return min(finalGeometryMaxBytes, max(finalGeometryMinBytes, share))
    }

    /// Blocks whose triangles are counted for the prediction (evenly spread over the pool).
    public static let finalExtractionSampleBlocks = 2048
    /// A stride is chosen only when its prediction stays under this share of the cap: room for the
    /// sample's error and for coarse cells, which may make up to ~1.7× `wanted / s²` on patchy floors.
    public static let finalExtractionHeadroom = 0.8

    /// Recording stops itself (as on «Стоп», with what was captured) once the process may allocate
    /// less than this: room for the finalize at its coarsest (stride 4, the atlas, a keyframe at a time).
    public static let memoryStopBytes: UInt64 = 300 * 1_048_576
}

extension QuickLidarReconstruction {
    /// How the final surface came out of the pool, for the logs (`ql_finalize`, `lidar_replay_finalize`).
    public struct Extraction: Equatable, Sendable {
        /// Cells this many voxels a side: 1, or 2 / 4 when a finer stride did not fit the budget.
        public var stride = 1
        /// The pool's blocks, and how many of them the prediction counted.
        public var blocks = 0
        public var sampledBlocks = 0
        /// Triangles predicted at stride 1 (0 without a budget: nothing was predicted)…
        public var predictedFullTriangles = 0
        /// …and at the stride used (`predictedFullTriangles / stride²`), and the bytes those need.
        public var predictedTriangles = 0
        public var predictedBytes = 0
        /// The geometry stage's budget, bytes (0: none, every voxel as before), and the triangles it
        /// allows (`budgetBytes / finalGeometryBytesPerTriangle`): an extraction past it stops.
        public var budgetBytes = 0
        public var maxTriangles = 0
        /// Extractions run: more than 1 when a stride outgrew the cap and a coarser one followed.
        public var attempts = 0
        /// The cap held even at stride 4: the surface is incomplete (the extraction stopped there).
        public var truncated = false
        /// The extraction's own buffers at their largest, bytes (`ExtractionLedger`).
        public var peakBytes = 0

        public init() {}
    }

    /// Predicts the triangles marching cubes would make over every voxel: the exact count over a
    /// sample of the blocks, scaled to all of them (all of them when they are few). The pool is cut
    /// into `sampleBlocks` equal runs and one block of each is counted, a fixed pseudo-random one:
    /// every part of the scan is in the sample, and no pattern in the pool's order (a column of
    /// blocks, a frame's rows) can line up with it.
    public static func predictTriangles(
        _ field: VoxelField, minWeight: Float, sampleBlocks: Int = QuickLidarPolicy.finalExtractionSampleBlocks
    ) -> (triangles: Int, sampled: Int) {
        let count = field.blocks.count
        guard count > 0 else { return (0, 0) }
        let size = max(1, min(sampleBlocks, count))
        var random = SplitMix64(seed: 0x4C_4B_46_45)
        let sample = (0..<size).map { i -> Int32 in
            let start = i * count / size, end = (i + 1) * count / size
            return Int32(start + Int(random.next() % UInt64(max(1, end - start))))
        }
        let counted = MarchingCubes.countTriangles(field, blocks: sample, minWeight: minWeight)
        let scaled = (Double(counted) * Double(count) / Double(size)).rounded(.up)
        return (Int(min(scaled, Double(Int.max / 4))), size)
    }

    /// The finest stride whose predicted triangles (`full / stride²`) stay under `headroom` of the
    /// cap; the coarsest otherwise.
    public static func extractionStride(predictedFull: Int, maxTriangles: Int, headroom: Double = QuickLidarPolicy.finalExtractionHeadroom) -> Int {
        let strides = QuickLidarPolicy.previewStrides
        return strides.first { Double(predictedFull) / Double($0 * $0) <= Double(maxTriangles) * headroom } ?? strides[strides.count - 1]
    }

    /// The surface for the final model, within `budget` bytes (nil: every voxel, unbounded).
    static func extractSurface(_ field: VoxelField, minWeight: Float, budget: Int?, sampleBlocks: Int) -> (mesh: TriangleMesh, extraction: Extraction) {
        var extraction = Extraction()
        extraction.blocks = field.blocks.count
        var ledger = ExtractionLedger()
        let options = MarchingCubes.Options(minWeight: minWeight)
        guard let budget else {
            extraction.attempts = 1
            let mesh = MarchingCubes.extract(field, options: options, maxTriangles: nil, ledger: &ledger).mesh
            extraction.peakBytes = ledger.peakBytes
            return (mesh, extraction)
        }
        let perTriangle = QuickLidarPolicy.finalGeometryBytesPerTriangle
        let cap = max(1, budget / perTriangle)
        let prediction = predictTriangles(field, minWeight: minWeight, sampleBlocks: sampleBlocks)
        extraction.budgetBytes = budget
        extraction.maxTriangles = cap
        extraction.sampledBlocks = prediction.sampled
        extraction.predictedFullTriangles = prediction.triangles
        var stride = extractionStride(predictedFull: prediction.triangles, maxTriangles: cap)
        while true {
            extraction.attempts += 1
            extraction.stride = stride
            // A stopped attempt's buffers are gone before the next starts: the ledger keeps the peak.
            let result = stride == 1
                ? MarchingCubes.extract(field, options: options, maxTriangles: cap, ledger: &ledger)
                : PreviewExtraction.extract(field, stride: stride, options: options, maxTriangles: cap, ledger: &ledger)
            let coarser = QuickLidarPolicy.previewStrides.first { $0 > stride }
            if result.complete || coarser == nil {
                extraction.truncated = !result.complete
                extraction.predictedTriangles = prediction.triangles / (stride * stride)
                extraction.predictedBytes = extraction.predictedTriangles * perTriangle
                extraction.peakBytes = ledger.peakBytes
                return (result.mesh, extraction)
            }
            stride = coarser!
            ledger.reset()
        }
    }
}

/// The bytes an extraction's growing buffers hold, from their capacities: vertices, indices, the
/// edge → vertex map and, at coarse strides, the corner samples. Looked at after every block. A
/// buffer that grew since was copied (Swift doubles a full buffer), so at that moment its old
/// storage, half the new one, was held too: `peakBytes` counts it.
public struct ExtractionLedger: Equatable, Sendable {
    public private(set) var bytes = 0
    public private(set) var peakBytes = 0
    private var last = SIMD4<Int>.zero

    public init() {}

    public mutating func observe(_ now: SIMD4<Int>) {
        var held = 0
        for i in 0..<4 {
            held += now[i]
            if now[i] > last[i] { held += now[i] / 2 }
        }
        bytes = now.wrappedSum()
        peakBytes = max(peakBytes, held)
        last = now
    }

    /// A new attempt: the previous one's buffers are freed (the peak stays).
    mutating func reset() {
        bytes = 0
        last = .zero
    }

    /// Bytes of an array's storage.
    static func bytes<T>(_ array: [T]) -> Int {
        array.capacity * MemoryLayout<T>.stride
    }

    /// Bytes of a dictionary's storage: buckets for `capacity / 0.75` entries (Swift's maximum load
    /// factor), a key and a value each, and the occupancy bitmap.
    static func bytes<K, V>(_ dictionary: [K: V]) -> Int {
        let buckets = (dictionary.capacity * 4 + 2) / 3
        return buckets * (MemoryLayout<K>.stride + MemoryLayout<V>.stride) + buckets / 8
    }

    static func bytes(
        positions: [SIMD3<Float>], indices: [UInt32], edges: [Int64: UInt32], samples: [Int64: Voxel] = [:]
    ) -> SIMD4<Int> {
        SIMD4(bytes(positions), bytes(indices), bytes(edges), bytes(samples))
    }
}

/// Memory the process may still allocate before the system ends it (`os_proc_available_memory`,
/// iOS); nil where there is no such limit (Linux, macOS, the Simulator).
public enum ProcessMemory {
    public static func available() -> UInt64? {
        #if (os(iOS) || os(visionOS)) && !targetEnvironment(simulator)
        let bytes = os_proc_available_memory()
        return bytes > 0 ? UInt64(bytes) : nil
        #else
        return nil
        #endif
    }
}
