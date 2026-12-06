import Dispatch
import Foundation
import FusionCore
import MeshCore

/// The A/B of spike S-AI-1: a capture fused from raw LiDAR frames, from refined keyframes, or from
/// both, and the numbers that tell the meshes apart (docs/spikes/s-ai-1-depth-refinement.md).
public enum FusionMode: String, CaseIterable, Sendable {
    /// Every recorded LiDAR frame, as «Обробити знову» does today.
    case raw
    /// Only the refined keyframes.
    case refined
    /// Every LiDAR frame, plus each refined keyframe right after its own frame with `weight`.
    case both
    /// As `both`, but the refined keyframe only where its LiDAR frame was weak (confidence below
    /// medium): it fills, it never overrides the LiDAR.
    case fill
}

public struct EvaluationRun: Sendable {
    public var mode: FusionMode
    public var alignment: RefinedAlignment
    public var voxelSize: Float
    public var weight: Float

    public init(mode: FusionMode, alignment: RefinedAlignment, voxelSize: Float, weight: Float) {
        self.mode = mode
        self.alignment = mode == .raw ? .none : alignment
        self.voxelSize = voxelSize
        self.weight = weight
    }

    /// `raw-15mm`, `refined+offset-8mm`, `both-w2-15mm`.
    public var name: String {
        var name = mode.rawValue
        if alignment != .none { name += "+" + alignment.rawValue }
        if (mode == .both || mode == .fill) && weight != 1 { name += "-w" + trimmed(weight) }
        return name + "-" + trimmed(voxelSize * 1000) + "mm"
    }
}

func trimmed(_ value: Float) -> String {
    value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)
}

/// What one run produced.
public struct RunResult: Sendable {
    public var run: EvaluationRun
    public var fusedFrames = 0
    public var blocks = 0
    public var droppedBlocks = 0
    public var fuseSeconds = 0.0
    public var finalizeSeconds = 0.0
    public var finalTriangles = 0
    /// Marching cubes + cleanup, before simplification: what the metrics look at.
    public var surface = SurfaceStats()
    public var planeNoise: [PlaneMetrics.Noise?] = []
    public var views = ViewAgreement()
    public var mesh: TriangleMesh?
}

/// Fuses and measures; the CLI (`lidarka-ml-eval`) prints and writes what this returns.
public struct Evaluation: Sendable {
    public let reader: LidarCaptureReader
    public let refined: RefinedDepthSet?
    /// The LiDAR frames recorded with the keyframes, by record index.
    public let lidar: [Int: DepthFrame]
    public var availableMemory: UInt64 = 4_000_000_000
    /// For the measured surface (the finalize-like model always uses the app's defaults).
    public var cleanup = MeshCleanup.Options()

    public init(capture: URL, refined: URL?) throws {
        reader = try LidarCaptureReader(captureDirectory: capture)
        if let refined {
            let set = try RefinedDepthSet(directory: refined)
            try set.validate(against: reader)
            self.refined = set
        } else {
            self.refined = nil
        }
        let handle = try FileHandle(forReadingFrom: reader.lidarDirectory.appendingPathComponent(LidarCaptureFormat.depthFile))
        defer { try? handle.close() }
        var lidar: [Int: DepthFrame] = [:]
        for record in reader.keyframeRecords {
            lidar[record.index] = reader.depthFrame(record, handle: handle)
        }
        self.lidar = lidar
    }

    public func parameters(voxelSize: Float) -> FusionParameters {
        var info = reader.info
        info.voxelSize = voxelSize
        return QuickLidarReplay.parameters(for: info, availableMemory: availableMemory)
    }

    /// Fuses one run and extracts its cleaned surface and the finalize-like model.
    public func fuse(_ run: EvaluationRun) throws -> RunResult {
        var result = RunResult(run: run)
        let parameters = parameters(voxelSize: run.voxelSize)
        let volume = EvalVolume(parameters: parameters)
        let refinedByIndex = Dictionary((refined?.frames ?? []).map { ($0.index, $0) }, uniquingKeysWith: { first, _ in first })
        if run.mode != .raw && refined == nil { throw RefinedDepthSet.ReadError.missingManifest }
        let clock = ContinuousClock()
        let start = clock.now
        switch run.mode {
        case .raw:
            try reader.forEachDepthFrame { _, frame in
                volume.integrate(frame)
                result.fusedFrames += 1
            }
        case .refined:
            for frame in refined?.frames ?? [] {
                volume.integrate(try refined!.depthFrame(frame, offset: run.alignment.offset(for: frame)), weight: 1)
                result.fusedFrames += 1
            }
        case .both, .fill:
            try reader.forEachDepthFrame { record, frame in
                volume.integrate(frame)
                result.fusedFrames += 1
                if let entry = refinedByIndex[record.index] {
                    let refinedFrame = try refined!.depthFrame(entry, offset: run.alignment.offset(for: entry), onlyWeak: run.mode == .fill)
                    volume.integrate(refinedFrame, weight: run.weight)
                    result.fusedFrames += 1
                }
            }
        }
        result.fuseSeconds = seconds(clock.now - start)
        result.blocks = volume.blocks.count
        result.droppedBlocks = volume.droppedBlocks

        let field = volume.field
        let finalizeStart = clock.now
        let geometry = QuickLidarReconstruction.geometry(from: field, options: .for(reader.info.detail))
        result.finalizeSeconds = seconds(clock.now - finalizeStart)
        result.finalTriangles = geometry.mesh.triangleCount

        let extracted = MarchingCubes.extract(field, options: .init(minWeight: QuickLidarPolicy.minExtractionWeight))
        let cleaned = MeshCleanup.withVertexNormals(MeshCleanup.clean(extracted, options: cleanup).mesh)
        result.surface = SurfaceStats(cleaned)
        result.mesh = cleaned
        return result
    }

    /// The mesh seen from every keyframe on the LiDAR grid, on all cores, in keyframe order.
    public func lidarViews(_ mesh: TriangleMesh) -> [(record: LidarFrameRecord, view: MeshView)] {
        let records = reader.keyframeRecords.filter { lidar[$0.index] != nil }
        var views = [MeshView?](repeating: nil, count: records.count)
        let lidar = self.lidar
        views.withUnsafeMutableBufferPointer { buffer in
            guard buffer.count > 0 else { return }
            let slots = SharedBuffer(buffer)
            DispatchQueue.concurrentPerform(iterations: records.count) { i in
                let frame = lidar[records[i].index]!
                slots[i] = MeshRenderer.render(mesh, cameraToWorld: frame.cameraToWorld, intrinsics: frame.intrinsics)
            }
        }
        return zip(records, views).map { ($0, $1!) }
    }

    /// A keyframe's view at `width` × `height` (the colour intrinsics scaled), for pictures.
    public func picture(_ mesh: TriangleMesh, record: LidarFrameRecord, width: Int, height: Int) -> MeshView? {
        guard let pose = record.cameraToWorld,
              let color = record.colorIntrinsics(width: reader.info.imageWidth, height: reader.info.imageHeight)
        else { return nil }
        return MeshRenderer.render(mesh, cameraToWorld: pose, intrinsics: color.scaled(toWidth: width, height: height))
    }

    /// The cameras' mean position: plane normals face it.
    public var viewpoint: SIMD3<Float> {
        let positions = reader.keyframeRecords.compactMap { $0.cameraToWorld?.translation }
        guard !positions.isEmpty else { return .zero }
        return positions.reduce(.zero, +) / Float(positions.count)
    }

    // MARK: Refined depth against the LiDAR

    public struct RefinedAgreement: Sendable {
        /// Refined − LiDAR on high-confidence LiDAR pixels, metres.
        public var highSigned: [Float] = []
        /// Pixels the LiDAR left weak (low confidence or none) within the image.
        public var weak = 0
        /// …of which the reference mesh (all raw frames) has a surface: |refined − reference|, metres.
        public var weakAgainstReference: [Float] = []
        /// The same on weak pixels away from depth edges (the reference's depth varies < 5 cm in the
        /// 5×5 pixels around): dark or glossy surfaces rather than silhouettes.
        public var weakFlatAgainstReference: [Float] = []
        /// The baseline for both: the weak LiDAR value itself (where it has one) against the reference.
        public var weakLidarAgainstReference: [Float] = []
        public var weakFlatLidarAgainstReference: [Float] = []
        /// Pixels in all.
        public var pixels = 0
        /// The model's seconds per keyframe (refine.py).
        public var seconds: [Double] = []
    }

    /// Refined depth sampled at each LiDAR pixel centre (nearest refined pixel) against the LiDAR on
    /// high-confidence pixels, and against `reference` views (the raw mesh) where the LiDAR is weak.
    public func refinedAgreement(reference: [Int: MeshView], alignment: RefinedAlignment) throws -> RefinedAgreement {
        var result = RefinedAgreement()
        guard let refined else { return result }
        let parameters = FusionParameters.default
        for entry in refined.frames {
            guard let lidar = lidar[entry.index] else { continue }
            let frame = try refined.depthFrame(entry, offset: alignment.offset(for: entry))
            if let seconds = entry.seconds { result.seconds.append(seconds) }
            let view = reference[entry.index]
            let sx = Float(frame.width) / Float(lidar.width), sy = Float(frame.height) / Float(lidar.height)
            for v in 0..<lidar.height {
                let ry = Swift.min(frame.height - 1, Int((Float(v) + 0.5) * sy))
                for u in 0..<lidar.width {
                    let rx = Swift.min(frame.width - 1, Int((Float(u) + 0.5) * sx))
                    let value = frame.depth[ry * frame.width + rx]
                    guard value > 0 else { continue }
                    let i = v * lidar.width + u
                    result.pixels += 1
                    let level = lidar.confidence?[i] ?? DepthFrame.Confidence.high
                    let measured = lidar.depth[i]
                    if measured > parameters.minDepth && measured < parameters.maxDepth && level >= DepthFrame.Confidence.medium {
                        if level >= DepthFrame.Confidence.high { result.highSigned.append(value - measured) }
                    } else {
                        result.weak += 1
                        if let view, view.depth[i] > 0 {
                            let flat = Self.isFlat(view, u: u, v: v)
                            result.weakAgainstReference.append(abs(value - view.depth[i]))
                            if flat { result.weakFlatAgainstReference.append(abs(value - view.depth[i])) }
                            if measured > 0 {
                                result.weakLidarAgainstReference.append(abs(measured - view.depth[i]))
                                if flat { result.weakFlatLidarAgainstReference.append(abs(measured - view.depth[i])) }
                            }
                        }
                    }
                }
            }
        }
        return result
    }
}

extension Evaluation {
    /// Every pixel of the 5×5 window has a surface within 5 cm of the centre's.
    static func isFlat(_ view: MeshView, u: Int, v: Int) -> Bool {
        let centre = view.depth[v * view.width + u]
        for y in Swift.max(0, v - 2)...Swift.min(view.height - 1, v + 2) {
            for x in Swift.max(0, u - 2)...Swift.min(view.width - 1, u + 2) {
                let depth = view.depth[y * view.width + x]
                if depth == 0 || abs(depth - centre) > 0.05 { return false }
            }
        }
        return true
    }
}

func seconds(_ duration: Duration) -> Double {
    Double(duration.components.seconds) + Double(duration.components.attoseconds) * 1e-18
}
