import Foundation

/// One LiDAR depth map with its camera: what ARKit's `sceneDepth` gives per frame.
///
/// - `depth`: metres along the camera's view direction (not along the ray), row-major, top row
///   first; 0, negative or non-finite means no measurement.
/// - `confidence`: ARKit's `ARConfidenceLevel` raw value per pixel (0 low, 1 medium, 2 high), or nil
///   when unknown (treated as high).
/// - `intrinsics` are at the depth map's resolution (`CameraIntrinsics.scaled`).
/// - `cameraToWorld` is ARKit's `camera.transform`.
public struct DepthFrame: Sendable {
    public var intrinsics: CameraIntrinsics
    public var cameraToWorld: RigidTransform
    public var depth: [Float]
    public var confidence: [UInt8]?
    /// Seconds, ARKit's `frame.timestamp` (only differences matter).
    public var timestamp: Double

    public init(
        intrinsics: CameraIntrinsics, cameraToWorld: RigidTransform, depth: [Float],
        confidence: [UInt8]? = nil, timestamp: Double = 0
    ) {
        precondition(depth.count == intrinsics.width * intrinsics.height, "depth size")
        precondition(confidence.map { $0.count == depth.count } ?? true, "confidence size")
        self.intrinsics = intrinsics
        self.cameraToWorld = cameraToWorld
        self.depth = depth
        self.confidence = confidence
        self.timestamp = timestamp
    }

    public var width: Int { intrinsics.width }
    public var height: Int { intrinsics.height }

    /// ARKit's confidence levels.
    public enum Confidence {
        public static let low: UInt8 = 0
        public static let medium: UInt8 = 1
        public static let high: UInt8 = 2
    }

    /// The depth at a pixel when it is a usable measurement for these parameters, else nil.
    @inline(__always)
    public func measurement(at index: Int, parameters: FusionParameters) -> (depth: Float, weight: Float)? {
        let value = depth[index]
        guard value.isFinite, value > parameters.minDepth, value < parameters.maxDepth else { return nil }
        let level = confidence?[index] ?? Confidence.high
        guard level >= parameters.minConfidence else { return nil }
        return (value, level >= Confidence.high ? 1 : parameters.mediumConfidenceWeight)
    }

    /// The median of valid depths in the central window (a fraction of each side), or nil.
    /// Drives the distance hint and the voxel size.
    public func centralMedianDepth(window: Float = 0.2, parameters: FusionParameters = .default) -> Float? {
        let halfWidth = max(1, Int(Float(width) * window / 2))
        let halfHeight = max(1, Int(Float(height) * window / 2))
        var values: [Float] = []
        for y in max(0, height / 2 - halfHeight)..<min(height, height / 2 + halfHeight) {
            for x in max(0, width / 2 - halfWidth)..<min(width, width / 2 + halfWidth) {
                if let sample = measurement(at: y * width + x, parameters: parameters) {
                    values.append(sample.depth)
                }
            }
        }
        guard !values.isEmpty else { return nil }
        values.sort()
        return values[values.count / 2]
    }
}

/// An axis-aligned box in world coordinates (S12 «Обмежити»): fusion ignores everything outside.
public struct FusionBounds: Codable, Equatable, Sendable {
    public var min: SIMD3<Float>
    public var max: SIMD3<Float>

    public init(min: SIMD3<Float>, max: SIMD3<Float>) {
        self.min = min
        self.max = max
    }

    /// A cube of side `size` centred on `center`.
    public init(center: SIMD3<Float>, size: Float) {
        let half = SIMD3<Float>(repeating: size / 2)
        self.init(min: center - half, max: center + half)
    }

    @inline(__always)
    public func contains(_ point: SIMD3<Float>, margin: Float = 0) -> Bool {
        point.x >= min.x - margin && point.y >= min.y - margin && point.z >= min.z - margin
            && point.x <= max.x + margin && point.y <= max.y + margin && point.z <= max.z + margin
    }
}

/// How depth becomes a TSDF. The CPU reference (`TSDFVolume`) and the app's Metal kernels follow
/// these numbers exactly.
public struct FusionParameters: Codable, Equatable, Sendable {
    /// The edge of a voxel, metres.
    public var voxelSize: Float
    /// The truncation band, in voxels: the signed distance is clamped to ±truncation.
    public var truncationVoxels: Float
    /// How far behind the measured surface a depth still updates voxels, in voxels. Weight is full to
    /// one voxel behind, then fades linearly to zero here. A short, fading back band keeps a
    /// surface's zero crossing sharp while views that graze one face of an edge cannot swell the
    /// neighbouring face outward (projective TSDF's corner bulge).
    public var behindVoxels: Float
    /// Each voxel's weight stops growing here, so it still follows a changing scene.
    public var maxWeight: Float
    /// Depths outside (minDepth, maxDepth) are ignored: too close for the LiDAR, or too noisy.
    public var minDepth: Float
    public var maxDepth: Float
    /// Pixels below this ARKit confidence are ignored.
    public var minConfidence: UInt8
    /// The weight of a medium-confidence pixel (a high one weighs 1).
    public var mediumConfidenceWeight: Float
    /// Every `allocationStride`-th pixel in each direction allocates blocks (blocks are much larger
    /// than a pixel's footprint, so all pixels are not needed).
    public var allocationStride: Int
    /// The block pool's size; once full, new surface is not fused (`IntegrationReport.droppedBlocks`).
    public var blockCapacity: Int
    /// Only this box is fused (S12 «Обмежити»), or everything.
    public var bounds: FusionBounds?

    public init(
        voxelSize: Float,
        truncationVoxels: Float = 4,
        behindVoxels: Float = 2,
        maxWeight: Float = 64,
        minDepth: Float = 0.15,
        maxDepth: Float = 4.5,
        minConfidence: UInt8 = DepthFrame.Confidence.medium,
        mediumConfidenceWeight: Float = 0.5,
        allocationStride: Int = 2,
        blockCapacity: Int = 65_536,
        bounds: FusionBounds? = nil
    ) {
        self.voxelSize = voxelSize
        self.truncationVoxels = truncationVoxels
        self.behindVoxels = behindVoxels
        self.maxWeight = maxWeight
        self.minDepth = minDepth
        self.maxDepth = maxDepth
        self.minConfidence = minConfidence
        self.mediumConfidenceWeight = mediumConfidenceWeight
        self.allocationStride = allocationStride
        self.blockCapacity = blockCapacity
        self.bounds = bounds
    }

    public static let `default` = FusionParameters(voxelSize: 0.01)

    /// The truncation distance in metres.
    public var truncation: Float { voxelSize * truncationVoxels }
    /// The back band in metres (never more than the truncation).
    public var behind: Float { voxelSize * min(behindVoxels, truncationVoxels) }
    /// The edge of a block, metres.
    public var blockSize: Float { voxelSize * Float(VoxelBlock.side) }
}
