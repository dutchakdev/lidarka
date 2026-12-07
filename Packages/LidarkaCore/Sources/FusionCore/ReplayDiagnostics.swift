import Foundation
import MeshCore

/// Numbers that tell a healthy mesh from a broken one: size, bounds, long edges (streaks are long thin
/// triangles), non-finite vertices. `lidarka-replay` prints them for a capture from a report.
public struct MeshStats: Equatable, Sendable {
    public var vertices = 0
    public var triangles = 0
    public var bounds: BoundingBox?
    public var longestEdge: Float = 0
    /// Triangles with an edge longer than the `longEdge` the stats were taken with.
    public var longEdgeTriangles = 0
    /// Vertices with a NaN or infinite coordinate.
    public var nonFiniteVertices = 0
    /// Triangles with a repeated or out-of-range index, or zero area.
    public var degenerateTriangles = 0

    public init() {}

    public init(_ mesh: TriangleMesh, longEdge: Float) {
        vertices = mesh.vertexCount
        triangles = mesh.triangleCount
        nonFiniteVertices = mesh.positions.filter { !($0.x.isFinite && $0.y.isFinite && $0.z.isFinite) }.count
        bounds = BoundingBox(enclosing: mesh.positions.filter { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite })
        let count = UInt32(mesh.positions.count)
        for t in 0..<mesh.triangleCount {
            let i = mesh.indices[3 * t], j = mesh.indices[3 * t + 1], k = mesh.indices[3 * t + 2]
            guard i < count, j < count, k < count, i != j, j != k, i != k else {
                degenerateTriangles += 1
                continue
            }
            let a = mesh.positions[Int(i)], b = mesh.positions[Int(j)], c = mesh.positions[Int(k)]
            let edge = Swift.max(length(b - a), length(c - b), length(a - c))
            if edge.isFinite {
                longestEdge = Swift.max(longestEdge, edge)
                if edge > longEdge { longEdgeTriangles += 1 }
            }
            if length(cross(b - a, c - a)) <= 1e-12 { degenerateTriangles += 1 }
        }
    }
}

/// A replay of a recorded Quick LiDAR capture on the CPU reference, step by step, for the Linux
/// side of a report (`lidarka-replay`): the poses' jumps, the fused volume, the raw and the final mesh.
public enum QuickLidarReplayReport {
    public struct Result: Sendable {
        public var info: LidarSessionInfo
        public var parameters: FusionParameters
        public var frames = 0
        public var keyframes = 0
        /// Seconds between the first and the last recorded frame.
        public var duration: Double = 0
        public var jumps: [(index: Int, jump: PoseJump)] = []
        public var blocks = 0
        public var droppedBlocks = 0
        /// Voxels whose TSDF or weight is NaN or infinite (should be none).
        public var nonFiniteVoxels = 0
        /// Marching cubes straight from the volume (what the live mesh shows).
        public var raw = MeshStats()
        /// After cleanup, the mirror filter and simplification (what the model gets).
        public var final = MeshStats()
        /// The final geometry's own report: cleanup, mirrors, simplification.
        public var geometry = QuickLidarReconstruction.GeometryReport()
        /// The camera poses of the recorded frames.
        public var cameras: [RigidTransform] = []
        public var rawMesh: TriangleMesh?
        public var finalMesh: TriangleMesh?
        public var seconds: (fuse: Double, extract: Double, geometry: Double) = (0, 0, 0)
        /// The finalize's texture plan on the final mesh (nil without keyframes or when not asked for).
        public var texture: Texture?
    }

    /// What the finalize's texture plan does with this capture: which keyframes, how much of the
    /// model gets no picture. The bake itself needs the JPEGs decoded (ImageIO, the app's job).
    public struct Texture: Sendable {
        /// Keyframes the capture has, and the ones the plan scored.
        public var captureKeyframes = 0
        public var scoredKeyframes = 0
        /// Keyframes some chart uses (the ones the bake decodes).
        public var usedKeyframes = 0
        public var charts = 0
        public var triangles = 0
        public var unseenTriangles = 0
        /// Atlas texels per keyframe pixel.
        public var scale: Float = 0
        public var atlasSize = 0
        public var seconds: Double = 0

        public var unseenShare: Double { triangles > 0 ? Double(unseenTriangles) / Double(triangles) : 0 }
    }

    /// Fuses every frame of `capture` (a `capture/` folder) with the live session's voxel size, or
    /// `voxelSize` when given. Recorded frames are a subset of the live ones (≤ 10 Hz): the jumps
    /// found here are between recorded frames.
    public static func run(
        capture: URL, voxelSize: Float? = nil, availableMemory: UInt64? = 4_000_000_000,
        thresholds: PoseJumpDetector.Thresholds = .init(), mirrors: MirrorPolicy? = QuickLidarPolicy.mirrors,
        texture: Bool = true
    ) throws -> Result {
        let reader = try LidarCaptureReader(captureDirectory: capture)
        var info = reader.info
        if let voxelSize { info.voxelSize = voxelSize }
        let parameters = QuickLidarReplay.parameters(for: info, availableMemory: availableMemory)
        var result = Result(info: reader.info, parameters: parameters)
        result.frames = reader.records.count
        result.cameras = reader.cameraPoses
        result.keyframes = reader.keyframeRecords.count
        if let first = reader.records.first, let last = reader.records.last { result.duration = last.time - first.time }
        var detector = PoseJumpDetector(thresholds: thresholds)
        for record in reader.records {
            guard let pose = record.cameraToWorld else { continue }
            if let jump = detector.update(pose: pose, timestamp: record.time) {
                result.jumps.append((record.index, jump))
            }
        }

        let clock = ContinuousClock()
        var start = clock.now
        let volume = TSDFVolume(parameters: parameters)
        try reader.forEachDepthFrame { _, frame in
            result.droppedBlocks += volume.integrate(frame).droppedBlocks
        }
        result.blocks = volume.blocks.count
        result.nonFiniteVoxels = volume.voxels.filter { !($0.tsdf.isFinite && $0.weight.isFinite) }.count
        result.seconds.fuse = seconds(clock.now - start)

        start = clock.now
        let field = volume.field
        let longEdge = parameters.voxelSize * 4
        let raw = MarchingCubes.extract(field, options: .init(minWeight: QuickLidarPolicy.minExtractionWeight))
        result.rawMesh = raw
        result.raw = MeshStats(raw, longEdge: longEdge)
        result.seconds.extract = seconds(clock.now - start)

        start = clock.now
        var options = QuickLidarReconstruction.GeometryOptions.for(info.detail)
        options.mirrors = mirrors
        let geometry = QuickLidarReconstruction.geometry(from: field, options: options, cameras: result.cameras)
        result.geometry = geometry.report
        result.finalMesh = geometry.mesh
        result.final = MeshStats(geometry.mesh, longEdge: longEdge)
        result.seconds.geometry = seconds(clock.now - start)

        if texture, geometry.mesh.triangleCount > 0 {
            result.texture = plan(geometry.mesh, reader: reader, detail: info.detail)
        }
        return result
    }

    /// The finalize's texture plan for `mesh`, as `QuickLidarModelWriter` makes it; nil without keyframes.
    public static func plan(_ mesh: TriangleMesh, reader: LidarCaptureReader, detail: QuickLidarDetail) -> Texture? {
        let clock = ContinuousClock()
        let start = clock.now
        let keyframes = QuickLidarTexturing.keyframes(from: reader)
        guard !keyframes.isEmpty else { return nil }
        let options = QuickLidarTexturing.options(detail)
        let plan = TextureAtlas.plan(mesh, keyframes: keyframes.map(\.keyframe), options: options)
        var texture = Texture()
        texture.seconds = seconds(clock.now - start)
        texture.captureKeyframes = reader.keyframeRecords.count
        texture.scoredKeyframes = keyframes.count
        texture.usedKeyframes = plan.usedKeyframes.count
        texture.charts = plan.charts.count
        texture.triangles = mesh.triangleCount
        texture.unseenTriangles = plan.unseenTriangles
        texture.scale = plan.scale
        texture.atlasSize = plan.atlasSize
        return texture
    }

    static func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) * 1e-18
    }
}
