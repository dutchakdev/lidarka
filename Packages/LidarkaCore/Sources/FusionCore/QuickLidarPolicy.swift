import Foundation

/// S12's detail switch («Звичайна · Висока»): the voxel size, the triangle budget and the texture.
public enum QuickLidarDetail: String, Codable, CaseIterable, Sendable {
    case normal
    case high
}

/// The numbers Quick LiDAR runs on (product plan §7.4, §8), in one place and tested.
public enum QuickLidarPolicy {
    /// The pipeline version written into the model's `ModelEntry.pipelineVersion`.
    public static let pipelineVersion = "lidar-tsdf-1"

    // MARK: Voxels and memory

    /// The voxel edge for a scan, chosen when recording starts from the detail and the distance to
    /// what the camera looks at: near things get finer voxels (the LiDAR's footprint is ~5 mm per
    /// pixel at 1 m), rooms coarser ones. Unknown distance counts as 1.5 m.
    public static func voxelSize(detail: QuickLidarDetail, distance: Float?) -> Float {
        let d = distance ?? 1.5
        switch detail {
        case .normal: return d <= 1.0 ? 0.01 : d <= 2.0 ? 0.015 : 0.02
        case .high: return d <= 1.0 ? 0.005 : d <= 2.0 ? 0.0075 : 0.01
        }
    }

    /// Bytes a block takes on the GPU: 512 voxels of two half floats.
    public static let bytesPerBlock = VoxelBlock.voxelCount * 4

    /// The block pool for the memory the process may still use (`os_proc_available_memory`): about
    /// a quarter of it, at most 384 MB, at least 8 192 blocks (16 MB). 6 GB devices get roughly
    /// 300–380 MB, enough for ~150–190 thousand blocks (hundreds of square metres at 1 cm).
    public static func blockCapacity(availableMemory: UInt64?) -> Int {
        let available = availableMemory.map { Double($0) } ?? 1_500_000_000
        let budget = min(available * 0.25, 384 * 1_048_576)
        return max(8_192, Int(budget) / bytesPerBlock)
    }

    /// The fusion parameters for a scan.
    public static func parameters(detail: QuickLidarDetail, distance: Float?, availableMemory: UInt64?, bounds: FusionBounds? = nil) -> FusionParameters {
        FusionParameters(
            voxelSize: voxelSize(detail: detail, distance: distance),
            blockCapacity: blockCapacity(availableMemory: availableMemory),
            bounds: bounds)
    }

    /// The pool is nearly full: the HUD says «scene limit» before new surface stops fusing.
    public static func isNearCapacity(used: Int, capacity: Int) -> Bool {
        capacity > 0 && Double(used) >= Double(capacity) * 0.95
    }

    // MARK: Output

    /// The final model's triangle budget (after simplification).
    public static func targetTriangles(_ detail: QuickLidarDetail) -> Int {
        detail == .high ? 300_000 : 150_000
    }

    /// The texture atlas side.
    public static func atlasSize(_ detail: QuickLidarDetail) -> Int {
        detail == .high ? 4096 : 2048
    }

    /// Keyframes are decoded at most this large for the bake (memory: one at a time).
    public static func keyframeDecodeSize(_ detail: QuickLidarDetail) -> Int {
        detail == .high ? 1920 : 1280
    }

    /// Cubes need at least this weight to make a surface (one high-confidence observation).
    public static let minExtractionWeight: Float = 1
    /// The live mesh's «знято» (sheet 11 legend): every corner of the cube seen this much (about
    /// half a second of steady looking at 30 Hz); below it the surface is «частково».
    public static let goodCoverageWeight: Float = 12
    /// The finalize's mirror filter (`MirrorFilter`, docs/dev/quick-lidar.md «Дзеркала»).
    public static let mirrors = MirrorPolicy()
    /// Texture keyframes the finalize uses at most, chosen from the capture's for coverage
    /// (`TextureAtlas.choose`). The bake decodes each one, one at a time: ~14 ms on an iPhone 18 Pro
    /// Max at 1280 px (normal), ~2.25× the pixels at 1920 px (high). 120 × 14 ms ≈ 1.7 s and
    /// 96 × ~32 ms ≈ 3 s keep the bake within the 5-second finalize (product plan §8); the greedy
    /// choice usually stops earlier, when another keyframe adds nothing.
    public static func maxTextureKeyframes(_ detail: QuickLidarDetail) -> Int {
        detail == .high ? 96 : 120
    }
    /// Keyframes the finalize scores at most (evenly spread when a capture has more): the plan's
    /// cost grows with triangles × keyframes. The capture keeps `KeyframeSelector.Rules.maxKeyframes`.
    public static let maxScoredKeyframes = 160
    /// Depth frames the finalize compares the model with (`DepthAgreement`, the model's
    /// `accuracyMillimetres`), evenly spread over the recording: ~20 ms each on the CPU.
    public static let accuracyFrames = 12

    // MARK: Live

    /// The live mesh is re-extracted at this rate (product plan §8: ≥ 10 Hz)…
    public static let previewInterval: Double = 0.1
    /// …and half as often when the device is hot (`.serious`), when fusion also skips every other frame.
    public static let hotPreviewInterval: Double = 0.2
    /// Depth frames fused per second at most (ARKit delivers 60).
    public static let maxIntegrationRate: Double = 30
    public static let hotIntegrationRate: Double = 15

    /// The live mesh's capacity in triangles (GPU buffer); past it the preview is incomplete, the
    /// final model is not.
    public static let previewTriangleCapacity = 400_000

    /// «Обмежити»: the box's side around the point at the screen's centre, metres.
    public static let limitBoxSize: Float = 2.0
}

/// The distance hint in S12's top-left chip: «1,8 м · добре», «Ближче», «Далі».
public enum DistanceHint: Equatable, Sendable {
    case tooClose(Float)
    case good(Float)
    case tooFar(Float)
    /// No depth at the centre (sky, glass, too far for the LiDAR).
    case unknown

    /// The LiDAR works best between 0.3 and 3 m (brief S12).
    public static let range: ClosedRange<Float> = 0.3...3.0

    public init(distance: Float?) {
        guard let distance, distance.isFinite, distance > 0 else {
            self = .unknown
            return
        }
        if distance < Self.range.lowerBound {
            self = .tooClose(distance)
        } else if distance > Self.range.upperBound {
            self = .tooFar(distance)
        } else {
            self = .good(distance)
        }
    }

    public var distance: Float? {
        switch self {
        case .tooClose(let d), .good(let d), .tooFar(let d): d
        case .unknown: nil
        }
    }

    public var isGood: Bool {
        if case .good = self { return true }
        return false
    }
}

/// Live feedback rules for Quick LiDAR, mapped onto the capture chips.
public enum QuickLidarFeedback {
    /// «Повільніше» above these speeds (blur, tracking loss and holes in the depth).
    public static let maxLinearSpeed: Float = 0.6
    public static let maxAngularSpeed: Float = 70 * .pi / 180

    public static func isMovingTooFast(_ motion: MotionEstimate) -> Bool {
        motion.linearSpeed > maxLinearSpeed || motion.angularSpeed > maxAngularSpeed
    }
}
