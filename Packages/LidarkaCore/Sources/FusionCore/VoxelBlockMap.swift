import Foundation

/// A block of 8×8×8 voxels, the unit of allocation. Voxel `(x, y, z)` of a block (each 0…7) is at
/// index `x + 8y + 64z`; its centre in world metres is `(block · 8 + (x, y, z) + 0.5) · voxelSize`.
public enum VoxelBlock {
    public static let side = 8
    public static let voxelCount = side * side * side

    /// Block coordinates fit 11 / 10 / 11 bits (x and z in −1024…1022, y in −512…510): ±82 m by
    /// ±41 m at 1 cm voxels, ±41 m by ±20 m at 5 mm. Blocks outside are never allocated.
    public static let xzRange: ClosedRange<Int32> = -1024...1022
    public static let yRange: ClosedRange<Int32> = -512...510

    /// The block holding a world point.
    @inline(__always)
    public static func coordinate(of point: SIMD3<Float>, blockSize: Float) -> SIMD3<Int32> {
        let scaled = point / blockSize
        return SIMD3(Int32(scaled.x.rounded(.down)), Int32(scaled.y.rounded(.down)), Int32(scaled.z.rounded(.down)))
    }

    @inline(__always)
    public static func isRepresentable(_ block: SIMD3<Int32>) -> Bool {
        xzRange.contains(block.x) && yRange.contains(block.y) && xzRange.contains(block.z)
    }

    /// The packed key, never `UInt32.max`.
    @inline(__always)
    public static func key(_ block: SIMD3<Int32>) -> UInt32 {
        UInt32(block.x + 1024) | UInt32(block.y + 512) << 11 | UInt32(block.z + 1024) << 21
    }

    @inline(__always)
    public static func coordinate(ofKey key: UInt32) -> SIMD3<Int32> {
        SIMD3(Int32(key & 0x7FF) - 1024, Int32((key >> 11) & 0x3FF) - 512, Int32(key >> 21) - 1024)
    }

    /// The local voxel of an index in a block.
    @inline(__always)
    public static func local(_ index: Int) -> SIMD3<Int32> {
        SIMD3(Int32(index & 7), Int32((index >> 3) & 7), Int32(index >> 6))
    }

    /// The neighbour slots kept per block for marching cubes: offset bits `dx | dy << 1 | dz << 2`
    /// for 1…7 (+x, +y, +xy, +z, +xz, +yz, +xyz); slot 0 is the block itself.
    public static let neighbourSlots = 8
}

/// Block coordinates → indices into a fixed pool, plus each block's neighbours for marching cubes.
/// Allocation happens here on the CPU for both the reference and the Metal path (256×192 depth
/// pixels are few), so the GPU never hashes: it gets lists of pool indices.
public struct VoxelBlockMap: Sendable {
    public let capacity: Int
    private var indexByKey: [UInt32: Int32] = [:]
    /// The coordinate of each allocated block, by pool index.
    public private(set) var coordinates: [SIMD3<Int32>] = []
    /// `neighbourSlots` entries per block: pool indices, −1 where no block is allocated.
    public private(set) var neighbours: [Int32] = []
    private var visitStamp: [UInt32] = []
    private var stamp: UInt32 = 0

    public init(capacity: Int) {
        self.capacity = max(0, capacity)
        indexByKey.reserveCapacity(min(self.capacity, 1 << 16))
    }

    public var count: Int { coordinates.count }
    public var isFull: Bool { coordinates.count >= capacity }

    public func index(of block: SIMD3<Int32>) -> Int? {
        guard VoxelBlock.isRepresentable(block) else { return nil }
        return indexByKey[VoxelBlock.key(block)].map(Int.init)
    }

    /// What one frame's allocation did.
    public struct Allocation: Equatable, Sendable {
        /// Blocks the frame's truncation band touches, existing and new, in first-touch order.
        public var touched: [Int32] = []
        /// Blocks allocated by this frame (a subset of `touched`).
        public var created: [Int32] = []
        /// Blocks whose neighbour entries changed (new blocks and their existing neighbours).
        public var neighboursChanged: [Int32] = []
        /// Blocks the band needed but the full pool could not take.
        public var dropped = 0
    }

    /// Allocates the blocks the frame's truncation band passes through: for every
    /// `allocationStride`-th valid pixel, the segment of its ray within ±truncation (widened for
    /// oblique rays) around the measured point.
    public mutating func allocate(for frame: DepthFrame, parameters: FusionParameters) -> Allocation {
        var result = Allocation()
        stamp &+= 1
        if stamp == 0 {
            for index in visitStamp.indices { visitStamp[index] = 0 }
            stamp = 1
        }
        let blockSize = parameters.blockSize
        let band = parameters.truncation * 1.25
        let step = blockSize * 0.5
        let cameraCentre = frame.cameraToWorld.translation
        let stride = max(1, parameters.allocationStride)
        let intrinsics = frame.intrinsics
        var changed = Set<Int32>()

        for v in Swift.stride(from: 0, to: frame.height, by: stride) {
            for u in Swift.stride(from: 0, to: frame.width, by: stride) {
                guard let sample = frame.measurement(at: v * frame.width + u, parameters: parameters) else { continue }
                let local = intrinsics.unproject(u: Float(u), v: Float(v), depth: sample.depth)
                let point = frame.cameraToWorld.apply(local)
                if let bounds = parameters.bounds, !bounds.contains(point, margin: band) { continue }
                let direction = normalized(point - cameraCentre)
                let start = point - direction * band
                let steps = Int((2 * band / step).rounded(.up))
                var lastBlock = SIMD3<Int32>(Int32.min, Int32.min, Int32.min)
                for i in 0...steps {
                    let sample = start + direction * min(Float(i) * step, 2 * band)
                    let block = VoxelBlock.coordinate(of: sample, blockSize: blockSize)
                    if block == lastBlock { continue }
                    lastBlock = block
                    touch(block, into: &result, changed: &changed)
                }
            }
        }
        result.neighboursChanged = changed.sorted()
        return result
    }

    /// Allocates these blocks directly (tests, tools): the same bookkeeping as a frame's allocation.
    @discardableResult
    public mutating func insert(_ blocks: [SIMD3<Int32>]) -> Allocation {
        var result = Allocation()
        stamp &+= 1
        var changed = Set<Int32>()
        for block in blocks {
            touch(block, into: &result, changed: &changed)
        }
        result.neighboursChanged = changed.sorted()
        return result
    }

    /// Allocates (if needed) and records one block for this frame.
    private mutating func touch(_ block: SIMD3<Int32>, into result: inout Allocation, changed: inout Set<Int32>) {
        guard VoxelBlock.isRepresentable(block) else { return }
        let key = VoxelBlock.key(block)
        let index: Int32
        if let existing = indexByKey[key] {
            index = existing
        } else {
            guard !isFull else {
                result.dropped += 1
                return
            }
            index = Int32(coordinates.count)
            indexByKey[key] = index
            coordinates.append(block)
            visitStamp.append(0)
            neighbours.append(contentsOf: [index, -1, -1, -1, -1, -1, -1, -1])
            link(index, at: block, changed: &changed)
            result.created.append(index)
        }
        if visitStamp[Int(index)] != stamp {
            visitStamp[Int(index)] = stamp
            result.touched.append(index)
        }
    }

    /// Fills the new block's neighbour slots and points the blocks behind it at it.
    private mutating func link(_ index: Int32, at block: SIMD3<Int32>, changed: inout Set<Int32>) {
        changed.insert(index)
        for bits in 1..<VoxelBlock.neighbourSlots {
            let offset = SIMD3<Int32>(Int32(bits & 1), Int32((bits >> 1) & 1), Int32((bits >> 2) & 1))
            if let ahead = self.index(of: block &+ offset) {
                neighbours[Int(index) * VoxelBlock.neighbourSlots + bits] = Int32(ahead)
            }
            if let behind = self.index(of: block &- offset) {
                neighbours[behind * VoxelBlock.neighbourSlots + bits] = index
                changed.insert(Int32(behind))
            }
        }
    }

    /// The pool index of the block at `offsetBits` (see `VoxelBlock.neighbourSlots`) from `block`, or nil.
    @inline(__always)
    public func neighbour(of block: Int, offsetBits: Int) -> Int? {
        let value = neighbours[block * VoxelBlock.neighbourSlots + offsetBits]
        return value < 0 ? nil : Int(value)
    }

    /// The axis-aligned box of all allocated blocks, metres; nil when empty.
    public func bounds(blockSize: Float) -> FusionBounds? {
        guard var lower = coordinates.first else { return nil }
        var upper = lower
        for block in coordinates.dropFirst() {
            lower = pointwiseMin(lower, block)
            upper = pointwiseMax(upper, block)
        }
        return FusionBounds(
            min: SIMD3<Float>(lower) * blockSize,
            max: SIMD3<Float>(upper &+ 1) * blockSize)
    }
}
