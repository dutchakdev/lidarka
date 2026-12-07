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
        /// Recorded frames left out of the fusion: held while the poses settled after a jump
        /// (`QuickLidarReplay.heldRecords`); `heldFromMarks`: the capture's own marks said so (version 2),
        /// not the gate run here over the recorded poses.
        public var heldFrames = 0
        public var heldFromMarks = false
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
        public var seconds: (fuse: Double, extract: Double, geometry: Double, accuracy: Double) = (0, 0, 0, 0)
        /// The finalize's texture plan on the final mesh (nil without keyframes or when not asked for).
        public var texture: Texture?
        /// The final mesh against the recording's LiDAR, as the finalize measures the model's
        /// `accuracyMillimetres` (nil without common pixels).
        public var accuracy: DepthAgreement.Measurement?
    }

    /// What the finalize's texture plan does with this capture: which keyframes, how much of the
    /// model gets no picture and why. The bake needs the JPEGs decoded (ImageIO, the app's job): here
    /// it copies from the pictures a caller decoded (`lidarka-replay --pictures`), or else from a flat
    /// stand-in picture of the keyframe's decoded size, for its time only (the colour step then has
    /// nothing to correct).
    public struct Texture: Sendable {
        /// Keyframes the capture has (with their image), and how many it named but no longer has
        /// (replaced by the capture's keyframe budget, or missing).
        public var captureKeyframes = 0
        public var droppedKeyframes = 0
        public var stats = TextureStats()
        public var charts = 0
        /// Atlas texels per keyframe pixel.
        public var scale: Float = 0
        public var atlasSize = 0
        /// The plan, the bake, the colour step and the diffusion, seconds.
        public var seconds: (plan: Double, bake: Double, colour: Double, fill: Double) = (0, 0, 0, 0)
        /// The bake read real pictures, not stand-ins.
        public var pictures = 0
        /// The colour step's numbers (nil when it did not run).
        public var colour: TextureColourStats?
        /// The baked atlas and the textured model, when asked for.
        public var atlas: RGBAImage?
        public var model: TriangleMesh?
        /// The final mesh's triangles without a picture (diffused or neutral).
        public var untextured: TriangleMesh?
    }

    /// Fuses the frames of `capture` (a `capture/` folder) with the live session's voxel size, or
    /// `voxelSize` when given, leaving out those held after a pose jump unless `holdAfterJumps` is
    /// false. Recorded frames are a subset of the live ones (≤ 10 Hz): the jumps found here are
    /// between recorded frames.
    public static func run(
        capture: URL, voxelSize: Float? = nil, availableMemory: UInt64? = 4_000_000_000,
        thresholds: PoseJumpDetector.Thresholds = .init(), mirrors: MirrorPolicy? = QuickLidarPolicy.mirrors,
        holdAfterJumps: Bool = true, texture: Bool = true, everyFrame: Bool = false,
        pictures: (@Sendable (URL) -> RGBAImage?)? = nil, harmonizesColour: Bool = true, keepsAtlas: Bool = false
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

        let held = holdAfterJumps ? QuickLidarReplay.heldRecords(reader) : []
        result.heldFrames = held.count
        result.heldFromMarks = holdAfterJumps && reader.marksHeldFrames

        let clock = ContinuousClock()
        var start = clock.now
        let volume = TSDFVolume(parameters: parameters)
        try reader.forEachDepthFrame { record, frame in
            guard !held.contains(record.index) else { return }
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

        start = clock.now
        result.accuracy = DepthAgreement.measure(
            geometry.mesh, frames: DepthAgreement.frames(from: reader, count: QuickLidarPolicy.accuracyFrames, skipping: held))
        result.seconds.accuracy = seconds(clock.now - start)

        if texture, geometry.mesh.triangleCount > 0 {
            result.texture = plan(
                geometry.mesh, reader: reader, detail: info.detail, bake: !everyFrame, everyFrame: everyFrame, held: held,
                pictures: pictures, harmonizesColour: harmonizesColour, keepsAtlas: keepsAtlas)
        }
        return result
    }

    /// The finalize's texture plan for `mesh`, as `QuickLidarModelWriter` makes it; nil without keyframes.
    /// `everyFrame`: every recorded depth frame counts as a keyframe (poses only, no pictures, no
    /// budget): what the texture could reach had the capture kept a picture of each. `held`: frames
    /// left out of the fusion after a pose jump (by default `QuickLidarReplay.heldRecords`), never
    /// keyframes. `pictures`: a keyframe's decoded picture from its image's URL (nil: a flat stand-in).
    public static func plan(
        _ mesh: TriangleMesh, reader: LidarCaptureReader, detail: QuickLidarDetail, bake: Bool = true, everyFrame: Bool = false,
        held: Set<Int>? = nil, pictures: (@Sendable (URL) -> RGBAImage?)? = nil, harmonizesColour: Bool = true,
        keepsAtlas: Bool = false
    ) -> Texture? {
        let clock = ContinuousClock()
        var start = clock.now
        let held = held ?? QuickLidarReplay.heldRecords(reader)
        var keyframes = QuickLidarTexturing.keyframes(from: reader, skipping: held)
        var options = QuickLidarTexturing.options(detail)
        options.harmonizesColour = harmonizesColour
        if everyFrame {
            keyframes = []
            if let handle = try? FileHandle(forReadingFrom: reader.lidarDirectory.appendingPathComponent(LidarCaptureFormat.depthFile)) {
                defer { try? handle.close() }
                for record in reader.records where !held.contains(record.index) {
                    guard let pose = record.cameraToWorld,
                          let intrinsics = record.colorIntrinsics(width: reader.info.imageWidth, height: reader.info.imageHeight)
                    else { continue }
                    let keyframe = TextureKeyframe(intrinsics: intrinsics, cameraToWorld: pose, depth: reader.depthFrame(record, handle: handle))
                    keyframes.append((keyframe, reader.captureDirectory))
                }
            }
            options.maxKeyframes = .max
        }
        guard !keyframes.isEmpty else { return nil }
        var plan = TextureAtlas.plan(mesh, keyframes: keyframes.map(\.keyframe), options: options)
        var texture = Texture()
        texture.seconds.plan = seconds(clock.now - start)
        texture.captureKeyframes = reader.keyframeRecords.count
        texture.droppedKeyframes = reader.droppedKeyframes
        texture.charts = plan.charts.count
        texture.scale = plan.scale
        texture.atlasSize = plan.atlasSize
        if bake {
            start = clock.now
            var atlas = TextureAtlas.emptyAtlas(for: plan, options: options)
            let side = QuickLidarPolicy.keyframeDecodeSize(detail)
            for index in plan.usedKeyframes {
                let full = keyframes[index].keyframe.intrinsics
                let image: RGBAImage
                if let picture = pictures?(keyframes[index].image) {
                    image = picture
                    texture.pictures += 1
                } else {
                    let height = max(1, side * full.height / max(1, full.width))
                    image = RGBAImage(width: side, height: height, fill: SIMD3(128, 128, 128))
                }
                TextureAtlas.bake(&plan, keyframe: index, image: image, fullWidth: full.width, into: &atlas)
            }
            texture.seconds.bake = seconds(clock.now - start)
            start = clock.now
            TextureAtlas.harmonize(&plan, atlas: &atlas)
            texture.colour = plan.colour
            texture.seconds.colour = seconds(clock.now - start)
            start = clock.now
            TextureAtlas.fill(&plan, atlas: &atlas)
            texture.seconds.fill = seconds(clock.now - start)
            if keepsAtlas {
                texture.atlas = atlas
                texture.model = plan.mesh
            }
        }
        texture.stats = plan.stats
        var indices: [UInt32] = []
        for t in 0..<mesh.triangleCount where plan.chartOf[t] < 0 {
            indices.append(contentsOf: mesh.indices[(t * 3)..<(t * 3 + 3)])
        }
        texture.untextured = (try? TriangleMesh(positions: mesh.positions, indices: indices))?.compacted()
        return texture
    }

    static func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) * 1e-18
    }
}
