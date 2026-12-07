import FusionCore
import Foundation
import Metal
import os

/// Quick LiDAR's fusion on the GPU: FusionCore's `VoxelBlockMap` allocates blocks on the CPU (a
/// depth frame is only 256×192), the `integrate` kernel updates their voxels, and `extractPreview`
/// turns the whole volume into the live mesh, over every voxel or, in big scenes, every 2nd or 4th
/// (`previewSamples`, FusionCore's `PreviewExtraction`). Voxels are `half2` (TSDF, weight) in one
/// shared pool, so the final extraction reads them straight from memory with FusionCore's marching
/// cubes.
///
/// Threads: `integrate` and `field()` run on the capture's fusion queue; `encodePreview` on the
/// main actor. They share the pool through the command queue's ordering; the block metadata
/// buffers are preallocated at full capacity and only grow, so a preview reading them while a
/// frame adds blocks sees either the old or the new list.
final class MetalFusionEngine: @unchecked Sendable {
    enum SetupError: Error, Equatable {
        case noMetal
        case compile(String)
        case allocation
    }

    let parameters: FusionParameters
    let device: any MTLDevice
    let queue: any MTLCommandQueue
    private let integratePipeline: any MTLComputePipelineState
    private let previewPipeline: any MTLComputePipelineState
    private let samplesPipeline: any MTLComputePipelineState

    /// `capacity · 512` voxels of `half2`.
    let pool: any MTLBuffer
    private let coords: any MTLBuffer
    private let neighbours: any MTLBuffer
    /// Each block's 26 neighbours and itself (`aroundSlots`, −1 where none): the live mesh's coarse
    /// corners look up to 3 voxels around them, every way.
    private let around: any MTLBuffer
    /// The live mesh's coarse samples (stride > 1), grown with the volume (main actor).
    private var samples: (any MTLBuffer)?
    private let table: any MTLBuffer
    private let edges: any MTLBuffer
    private let tableWidth: UInt32

    /// The CPU side of the volume; mutated on the fusion queue only.
    private(set) var blocks: VoxelBlockMap
    private let blockCount = OSAllocatedUnfairLock(initialState: 0)
    /// S12 «Обмежити»: the box new frames fuse into and the meshes are cut to (any thread).
    private let limit: OSAllocatedUnfairLock<FusionBounds?>

    /// Per-frame buffers, three frames in flight.
    private struct Slot {
        var depth: any MTLBuffer
        var confidence: any MTLBuffer
        var list: any MTLBuffer
    }
    private var slots: [Slot]
    private var nextSlot = 0
    private let inFlight = DispatchSemaphore(value: 3)

    init(parameters: FusionParameters, device: (any MTLDevice)? = MTLCreateSystemDefaultDevice(), depthSize: (width: Int, height: Int) = (256, 192)) throws {
        guard let device, let queue = device.makeCommandQueue() else { throw SetupError.noMetal }
        self.parameters = parameters
        self.device = device
        self.queue = queue
        limit = OSAllocatedUnfairLock(initialState: parameters.bounds)
        queue.label = "Quick LiDAR fusion"
        let kernels = try FusionKernels.compiled(for: device)
        integratePipeline = kernels.integrate
        previewPipeline = kernels.preview
        samplesPipeline = kernels.samples

        let capacity = max(1, parameters.blockCapacity)
        guard let pool = device.makeBuffer(length: capacity * VoxelBlock.voxelCount * 4, options: .storageModeShared),
              let coords = device.makeBuffer(length: capacity * 16, options: .storageModeShared),
              let neighbours = device.makeBuffer(length: capacity * VoxelBlock.neighbourSlots * 4, options: .storageModeShared),
              let around = device.makeBuffer(length: capacity * Self.aroundSlots * 4, options: .storageModeShared)
        else { throw SetupError.allocation }
        pool.label = "TSDF pool"
        // −1: no neighbour yet.
        around.contents().initializeMemory(as: UInt8.self, repeating: 0xFF, count: around.length)
        self.pool = pool
        self.coords = coords
        self.neighbours = neighbours
        self.around = around

        let flat = MarchingCubes.flatTable
        tableWidth = UInt32(MarchingCubes.maxTrianglesPerCube * 3 + 1)
        let corners = MarchingCubes.edgeCorners.flatMap { [UInt8($0.0), UInt8($0.1)] }
        guard let table = flat.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: $0.count) }),
              let edges = corners.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: $0.count) })
        else { throw SetupError.allocation }
        self.table = table
        self.edges = edges

        let pixels = depthSize.width * depthSize.height
        slots = try (0..<3).map { _ in
            guard let depth = device.makeBuffer(length: pixels * 4, options: .storageModeShared),
                  let confidence = device.makeBuffer(length: pixels, options: .storageModeShared),
                  let list = device.makeBuffer(length: 4096 * 4, options: .storageModeShared)
            else { throw SetupError.allocation }
            return Slot(depth: depth, confidence: confidence, list: list)
        }
        blocks = VoxelBlockMap(capacity: capacity)
    }

    /// Blocks allocated so far (any thread).
    var allocatedBlocks: Int { blockCount.withLock { $0 } }

    /// The box, or nil for the whole scene. Blocks fused before it was set stay in the pool; the
    /// live mesh and the final field leave out what is outside.
    var bounds: FusionBounds? {
        get { limit.withLock { $0 } }
        set { limit.withLock { $0 = newValue } }
    }

    /// `parameters` with the current box.
    var currentParameters: FusionParameters {
        var current = parameters
        current.bounds = bounds
        return current
    }

    // MARK: Integration (fusion queue)

    /// Allocates the frame's blocks and fuses it on the GPU (asynchronously: `waitUntilIdle` before
    /// reading voxels on the CPU).
    @discardableResult
    func integrate(_ frame: DepthFrame) -> IntegrationReport {
        let parameters = currentParameters
        let allocation = blocks.allocate(for: frame, parameters: parameters)
        var report = IntegrationReport()
        report.touchedBlocks = allocation.touched.count
        report.createdBlocks = allocation.created.count
        report.droppedBlocks = allocation.dropped
        upload(allocation)
        guard !allocation.touched.isEmpty, frame.depth.count == frame.width * frame.height else { return report }

        inFlight.wait()
        var slot = slots[nextSlot]
        let slotIndex = nextSlot
        nextSlot = (nextSlot + 1) % slots.count
        let pixels = frame.depth.count
        if slot.depth.length < pixels * 4 {
            guard let depth = device.makeBuffer(length: pixels * 4, options: .storageModeShared),
                  let confidence = device.makeBuffer(length: pixels, options: .storageModeShared)
            else { inFlight.signal(); return report }
            slot.depth = depth
            slot.confidence = confidence
        }
        if slot.list.length < allocation.touched.count * 4 {
            guard let list = device.makeBuffer(length: allocation.touched.count * 8, options: .storageModeShared)
            else { inFlight.signal(); return report }
            slot.list = list
        }
        slots[slotIndex] = slot
        frame.depth.withUnsafeBytes { slot.depth.contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
        let confidence = slot.confidence.contents().assumingMemoryBound(to: UInt8.self)
        if let levels = frame.confidence, levels.count == pixels {
            levels.withUnsafeBufferPointer { confidence.update(from: $0.baseAddress!, count: pixels) }
        } else {
            confidence.update(repeating: DepthFrame.Confidence.high, count: pixels)
        }
        allocation.touched.withUnsafeBytes { slot.list.contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count) }

        var shader = FusionShaderParameters(parameters)
        shader.setFrame(frame)
        var count = UInt32(allocation.touched.count)
        guard let commandBuffer = queue.makeCommandBuffer(), let encoder = commandBuffer.makeComputeCommandEncoder() else {
            inFlight.signal()
            return report
        }
        commandBuffer.label = "Quick LiDAR integrate"
        encoder.setComputePipelineState(integratePipeline)
        encoder.setBuffer(pool, offset: 0, index: 0)
        encoder.setBuffer(coords, offset: 0, index: 1)
        encoder.setBuffer(slot.list, offset: 0, index: 2)
        encoder.setBuffer(slot.depth, offset: 0, index: 3)
        encoder.setBuffer(slot.confidence, offset: 0, index: 4)
        shader.values.withUnsafeBytes { encoder.setBytes($0.baseAddress!, length: $0.count, index: 5) }
        encoder.setBytes(&count, length: 4, index: 6)
        let threads = allocation.touched.count * VoxelBlock.voxelCount
        encoder.dispatchThreads(
            MTLSize(width: threads, height: 1, depth: 1),
            threadsPerThreadgroup: MTLSize(width: min(256, integratePipeline.maxTotalThreadsPerThreadgroup), height: 1, depth: 1))
        encoder.endEncoding()
        let semaphore = inFlight
        commandBuffer.addCompletedHandler { _ in semaphore.signal() }
        commandBuffer.commit()
        report.updatedVoxels = threads
        return report
    }

    /// New blocks: zeroed voxels, their coordinates, their neighbours every way; changed neighbour slots.
    private func upload(_ allocation: VoxelBlockMap.Allocation) {
        guard !allocation.created.isEmpty || !allocation.neighboursChanged.isEmpty else { return }
        let poolBytes = pool.contents()
        let coordinates = coords.contents().assumingMemoryBound(to: SIMD4<Int32>.self)
        for index in allocation.created {
            let block = Int(index)
            (poolBytes + block * VoxelBlock.voxelCount * 4).initializeMemory(as: UInt8.self, repeating: 0, count: VoxelBlock.voxelCount * 4)
            let c = blocks.coordinates[block]
            coordinates[block] = SIMD4(c.x, c.y, c.z, 0)
        }
        // Both ways: entries only go from −1 to a block (blocks are never freed).
        let aroundPointer = around.contents().assumingMemoryBound(to: Int32.self)
        for index in allocation.created {
            let block = Int(index)
            let c = blocks.coordinates[block]
            for slot in 0..<Self.aroundSlots {
                let offset = SIMD3<Int32>(Int32(slot % 3) - 1, Int32(slot / 3 % 3) - 1, Int32(slot / 9) - 1)
                guard let other = blocks.index(of: c &+ offset) else { continue }
                aroundPointer[block * Self.aroundSlots + slot] = Int32(other)
                aroundPointer[other * Self.aroundSlots + Self.aroundSlots - 1 - slot] = index
            }
        }
        let slotsPointer = neighbours.contents().assumingMemoryBound(to: Int32.self)
        let source = blocks.neighbours
        for index in allocation.neighboursChanged {
            let base = Int(index) * VoxelBlock.neighbourSlots
            for slot in 0..<VoxelBlock.neighbourSlots { slotsPointer[base + slot] = source[base + slot] }
        }
        let total = blocks.count
        blockCount.withLock { $0 = total }
    }

    /// Blocks until every committed frame is fused.
    func waitUntilIdle() {
        guard let commandBuffer = queue.makeCommandBuffer() else { return }
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
    }

    /// The fused voxels for FusionCore's marching cubes (call `waitUntilIdle` first; the engine must
    /// outlive the field's use).
    func field() -> VoxelField {
        let voxels = UnsafePointer(pool.contents().assumingMemoryBound(to: UInt16.self))
        let blocks = blocks
        let voxelSize = parameters.voxelSize
        guard let bounds else {
            return VoxelField(blocks: blocks, voxelSize: voxelSize) { index in
                Voxel(tsdf: Self.float(fromHalf: voxels[index * 2]), weight: Self.float(fromHalf: voxels[index * 2 + 1]))
            }
        }
        return VoxelField(blocks: blocks, voxelSize: voxelSize) { index in
            // Outside the box: unobserved, so marching cubes makes no surface there.
            let origin = blocks.coordinates[index / VoxelBlock.voxelCount] &* Int32(VoxelBlock.side)
            let global = origin &+ VoxelBlock.local(index % VoxelBlock.voxelCount)
            guard bounds.contains((SIMD3<Float>(global) + 0.5) * voxelSize) else { return Voxel(tsdf: 1, weight: 0) }
            return Voxel(tsdf: Self.float(fromHalf: voxels[index * 2]), weight: Self.float(fromHalf: voxels[index * 2 + 1]))
        }
    }

    /// IEEE half → float (portable: no `Float16` on every simulator architecture).
    @inline(__always)
    static func float(fromHalf bits: UInt16) -> Float {
        let sign = UInt32(bits & 0x8000) << 16
        let exponent = UInt32(bits >> 10) & 0x1F
        let mantissa = UInt32(bits & 0x3FF)
        if exponent == 0 {
            // Zero or subnormal.
            let value = Float(mantissa) * 0x1p-24
            return sign != 0 ? -value : value
        }
        if exponent == 0x1F {
            return Float(bitPattern: sign | 0x7F80_0000 | mantissa << 13)
        }
        return Float(bitPattern: sign | (exponent + 112) << 23 | mantissa << 13)
    }

    // MARK: Live mesh (main actor)

    /// Slots per block in `around`: offset `(dx, dy, dz)` in −1…1 at `(dx + 1) + 3 (dy + 1) + 9 (dz + 1)`.
    static let aroundSlots = 27

    /// The live mesh's counters: good written, partial written, every triangle the volume has.
    static let previewCountersLength = 3 * MemoryLayout<UInt32>.stride

    /// Encodes the live mesh's extraction into `vertices`: up to `capacity` triangles of
    /// `PreviewVertex` (position, normal; 24 bytes a vertex). Well-observed triangles fill it from
    /// the front, partly observed ones from the back, together never more than `capacity`: past
    /// it the rest is left out. `counters` (`previewCountersLength` bytes, zeroed here) get the
    /// counts for `previewCounts`. `stride` (`QuickLidarPolicy.previewStrides`): cells that many
    /// voxels a side, about stride² times fewer triangles. Returns the stride encoded: 1 when the
    /// samples' buffer cannot be had.
    @discardableResult
    func encodePreview(
        into commandBuffer: any MTLCommandBuffer, vertices: any MTLBuffer, capacity: Int, counters: any MTLBuffer,
        stride requested: Int = 1
    ) -> Int {
        let count = UInt32(allocatedBlocks)
        var stride = QuickLidarPolicy.previewStrides.contains(requested) ? requested : 1
        guard let blit = commandBuffer.makeBlitCommandEncoder() else { return stride }
        blit.fill(buffer: counters, range: 0..<Self.previewCountersLength, value: 0)
        // Unused slots stay degenerate (all zero), so a stale part range draws nothing.
        blit.fill(buffer: vertices, range: 0..<min(vertices.length, capacity * 72), value: 0)
        blit.endEncoding()
        guard count > 0, let encoder = commandBuffer.makeComputeCommandEncoder() else { return stride }
        var blockCount = count
        var triangleCapacity = UInt32(capacity)
        var width = tableWidth
        let shader = FusionShaderParameters(currentParameters)
        // Cells per block, and past stride 1 as many lattice points: one thread each.
        var cells = VoxelBlock.voxelCount / (stride * stride * stride)
        var grid = pool
        if stride > 1, let samples = samplesBuffer(length: Int(count) * cells * 4) {
            var step = UInt32(stride)
            encoder.setComputePipelineState(samplesPipeline)
            encoder.setBuffer(pool, offset: 0, index: 0)
            encoder.setBuffer(around, offset: 0, index: 1)
            encoder.setBuffer(samples, offset: 0, index: 2)
            encoder.setBytes(&blockCount, length: 4, index: 3)
            encoder.setBytes(&step, length: 4, index: 4)
            encoder.dispatchThreads(
                MTLSize(width: Int(count) * cells, height: 1, depth: 1),
                threadsPerThreadgroup: MTLSize(width: min(256, samplesPipeline.maxTotalThreadsPerThreadgroup), height: 1, depth: 1))
            grid = samples
        } else if stride > 1 {
            stride = 1
            cells = VoxelBlock.voxelCount
        }
        var step = UInt32(stride)
        // The encoder is serial: the extraction sees every sample written.
        encoder.setComputePipelineState(previewPipeline)
        encoder.setBuffer(grid, offset: 0, index: 0)
        encoder.setBuffer(coords, offset: 0, index: 1)
        encoder.setBuffer(neighbours, offset: 0, index: 2)
        encoder.setBuffer(table, offset: 0, index: 3)
        encoder.setBuffer(edges, offset: 0, index: 4)
        encoder.setBuffer(vertices, offset: 0, index: 5)
        encoder.setBuffer(counters, offset: 0, index: 6)
        shader.values.withUnsafeBytes { encoder.setBytes($0.baseAddress!, length: $0.count, index: 7) }
        encoder.setBytes(&blockCount, length: 4, index: 8)
        encoder.setBytes(&triangleCapacity, length: 4, index: 9)
        encoder.setBytes(&width, length: 4, index: 10)
        encoder.setBuffer(pool, offset: 0, index: 11)
        encoder.setBytes(&step, length: 4, index: 12)
        encoder.setBuffer(around, offset: 0, index: 13)
        encoder.dispatchThreads(
            MTLSize(width: Int(count) * cells, height: 1, depth: 1),
            threadsPerThreadgroup: MTLSize(width: min(256, previewPipeline.maxTotalThreadsPerThreadgroup), height: 1, depth: 1))
        encoder.endEncoding()
        return stride
    }

    /// The samples' buffer, at least `length` bytes; grown by half again, so a growing scene seldom
    /// reallocates. A command buffer keeps the buffer it was encoded with alive.
    private func samplesBuffer(length: Int) -> (any MTLBuffer)? {
        if let samples, samples.length >= length { return samples }
        guard let buffer = device.makeBuffer(length: length * 3 / 2, options: .storageModePrivate) else { return nil }
        buffer.label = "Live mesh samples"
        samples = buffer
        return buffer
    }

    /// What a live mesh extraction wrote.
    struct PreviewCounts: Equatable, Sendable {
        /// Triangles at the front («знято») and at the back («частково») of the buffer.
        var good = 0
        var partial = 0
        /// Every triangle the volume has (inside the box) at this stride, shown or not.
        var wanted = 0
        /// The extraction's cells, voxels a side (`QuickLidarPolicy.previewStrides`).
        var stride = 1

        var shown: Int { good + partial }
        /// Left out: the buffer is full.
        var dropped: Int { max(0, wanted - shown) }
        var isFull: Bool { dropped > 0 }
    }

    /// The last preview's counts (the kernel keeps good + partial within the capacity; clamped
    /// here too, so a wrong buffer never draws outside it).
    static func previewCounts(_ counters: any MTLBuffer, capacity: Int, stride: Int = 1) -> PreviewCounts {
        let values = counters.contents().assumingMemoryBound(to: UInt32.self)
        let good = min(Int(values[0]), capacity)
        let partial = min(Int(values[1]), capacity - good)
        return PreviewCounts(good: good, partial: partial, wanted: max(Int(values[2]), good + partial), stride: stride)
    }
}

/// The fusion kernels, compiled once per process: `FusionShaders.source` is compiled at run time
/// (the build has no Metal toolchain), which «Запис» used to wait for on every recording. The
/// screen compiles them when it opens (`warmUp`); every engine after that takes them from here.
final class FusionKernels: @unchecked Sendable {
    let integrate: any MTLComputePipelineState
    let preview: any MTLComputePipelineState
    let samples: any MTLComputePipelineState
    /// Seconds the compilation took (`ql_kernels`, once per process).
    let compileSeconds: Double

    private init(device: any MTLDevice) throws {
        let clock = ContinuousClock()
        let start = clock.now
        let options = MTLCompileOptions()
        options.mathMode = .safe
        let library: any MTLLibrary
        do {
            library = try device.makeLibrary(source: FusionShaders.source, options: options)
        } catch {
            throw MetalFusionEngine.SetupError.compile(String(describing: error))
        }
        guard let integrate = library.makeFunction(name: "integrate"),
              let preview = library.makeFunction(name: "extractPreview"),
              let previewSamples = library.makeFunction(name: "previewSamples")
        else { throw MetalFusionEngine.SetupError.compile("missing kernel") }
        self.integrate = try device.makeComputePipelineState(function: integrate)
        self.preview = try device.makeComputePipelineState(function: preview)
        samples = try device.makeComputePipelineState(function: previewSamples)
        let elapsed = start.duration(to: clock.now)
        compileSeconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) * 1e-18
    }

    private static let lock = NSLock()
    /// The device they were compiled for and the kernels (the system's one GPU in practice).
    nonisolated(unsafe) private static var cached: (device: any MTLDevice, kernels: FusionKernels)?

    /// The kernels for `device`, compiled on the first call (callers wait for it meanwhile).
    static func compiled(for device: any MTLDevice) throws -> FusionKernels {
        try lookUp(device).kernels
    }

    private static func lookUp(_ device: any MTLDevice) throws -> (kernels: FusionKernels, compiledNow: Bool) {
        lock.lock()
        defer { lock.unlock() }
        if let cached, cached.device === device { return (cached.kernels, false) }
        let kernels = try FusionKernels(device: device)
        cached = (device, kernels)
        return (kernels, true)
    }

    /// Compiles them ahead of «Запис», off the main thread (once per process: `ql_kernels`); a
    /// failure shows at «Запис» as before.
    static func warmUp() {
        Task.detached(priority: .utility) {
            guard let device = MTLCreateSystemDefaultDevice(), let found = try? FusionKernels.lookUp(device), found.compiledNow else { return }
            Log.quickLidar.info("ql_kernels", "", ["compile_s": .seconds(found.kernels.compileSeconds)])
        }
    }
}
