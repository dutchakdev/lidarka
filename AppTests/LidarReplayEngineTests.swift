import Foundation
import FusionCore
import MeshCore
import Synchronization
import Testing
@testable import Lidarka

/// «Обробити знову» for Quick LiDAR: raw depth, poses and keyframes in `capture/` become a textured
/// USDZ that RealityKit opens, on the CPU (no camera, no GPU needed).
@MainActor
@Suite("Quick LiDAR: reprocess from raw data")
struct LidarReplayEngineTests {
    /// Twelve depth frames around the box, every third with a JPEG keyframe.
    nonisolated static func writeCapture(into capture: URL, frames: Int = 12) throws {
        let colour = QuickLidarFixtures.colour
        let info = LidarSessionInfo(
            depthWidth: 256, depthHeight: 192, imageWidth: colour.width, imageHeight: colour.height,
            voxelSize: 0.01, detail: .normal)
        let writer = try LidarCaptureWriter(captureDirectory: capture, info: info)
        defer { writer.close() }
        let poses = SyntheticScene.orbit(target: QuickLidarFixtures.target, radius: 0.7, height: 0.35, count: frames)
        for (i, pose) in poses.enumerated() {
            let depth = QuickLidarFixtures.scene.depthFrame(intrinsics: .lidarDepth, cameraToWorld: pose, timestamp: Double(i) * 0.2)
            var name: String?
            if i % 3 == 0 {
                let image = QuickLidarFixtures.scene.colorImage(intrinsics: colour, cameraToWorld: pose)
                let data = try #require(ImageCoding.cgImage(image).flatMap { ImageCoding.encode($0, as: .jpeg, quality: 0.9) })
                name = writer.nextKeyframeName
                try data.write(to: writer.imagesDirectory.appendingPathComponent(name!))
            }
            try writer.append(depth, colorIntrinsics: colour, keyframeImage: name)
        }
    }

    static func request(_ root: URL, capture: URL?) -> ReconstructionRequest {
        let bundleCapture = root.appending(path: "capture", directoryHint: .isDirectory)
        return ReconstructionRequest(
            images: bundleCapture.appending(path: "images"), checkpoint: bundleCapture.appending(path: "checkpoint"),
            output: root.appending(path: "models/on-device.usdz"), objectMasking: false, capture: capture, name: "Box")
    }

    @Test func aRawCaptureBecomesATexturedModel() async throws {
        let root = QuickLidarFixtures.temporaryDirectory("lidar-replay")
        defer { try? FileManager.default.removeItem(at: root) }
        let capture = root.appending(path: "capture", directoryHint: .isDirectory)
        try Self.writeCapture(into: capture)
        let request = Self.request(root, capture: capture)
        let updates = Mutex<[ReconstructionUpdate]>([])

        let result = await LidarReplayEngine(availableMemory: { 1_000_000_000 }).reconstruct(request) { update in
            updates.withLock { $0.append(update) }
        }

        #expect(result == .completed)
        let bytes = try request.output.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        #expect(bytes > 10_000)
        #expect(updates.withLock { $0.contains(.inputComplete) })
        #expect(updates.withLock { $0.contains(.progress(1)) })
        // The model's «точність» against its own LiDAR goes to the runner for the model entry.
        let accuracy = updates.withLock { $0.compactMap { update -> Double? in
            if case .measured(let millimetres) = update { return millimetres }
            return nil
        } }
        #expect(accuracy.count == 1 && accuracy[0] > 0 && accuracy[0] < 10, "\(accuracy)")
        // The texture is in the package at the normal detail's atlas size…
        let metrics = await USDZModelInspector().inspect(request.output)
        #expect(metrics.largestTextureSide == QuickLidarPolicy.atlasSize(.normal))
        // …and Model I/O reads it back the way the export and the editor do.
        let loaded = try ModelFileLoader.load(request.output, workDirectory: root)
        guard case .mesh(let mesh) = loaded.geometry else {
            Issue.record("the model loads as a mesh")
            return
        }
        #expect(mesh.triangleCount > 1_000)
        #expect(mesh.material?.baseColorTexture != nil)
        let size = try #require(mesh.bounds?.size)
        // The 30 cm box stands on a patch of floor.
        #expect(size.y > 0.25 && size.y < 0.45, "\(size)")
        #expect(size.x > 0.3 && size.z > 0.3, "\(size)")
    }

    /// The finalize reads the capture's camera poses for the mirror filter (without them it would not
    /// run) and logs what it found.
    @Test(.timeLimit(.minutes(2))) func theWriterChecksForMirrorsWithTheCapturesCameras() async throws {
        let root = QuickLidarFixtures.temporaryDirectory("lidar-replay-mirrors")
        defer { try? FileManager.default.removeItem(at: root) }
        let capture = root.appending(path: "capture", directoryHint: .isDirectory)
        try Self.writeCapture(into: capture)
        let output = root.appending(path: "models/on-device.usdz")

        let report = try await Task.detached {
            let reader = try LidarCaptureReader(captureDirectory: capture)
            let parameters = QuickLidarReplay.parameters(for: reader.info, availableMemory: 1_000_000_000)
            let volume = try QuickLidarReplay.fuse(reader, parameters: parameters)
            return try QuickLidarModelWriter.write(field: volume.field, capture: capture, detail: reader.info.detail, name: "Box", to: output)
        }.value

        #expect(report.geometry.mirrorSeconds > 0)
        // A box on a patch of floor: nothing to reflect.
        #expect(report.geometry.mirrors.mirrors.isEmpty)
        #expect(report.mirrorFields["mirrors"] == .int(0))
        #expect(report.mirrorFields["mirror_removed_tri"] == .int(0))
        #expect(report.mirrorFields["mirror_s"] != nil)
        // The texture's and the accuracy's fields of the finalize's log line.
        let texture = try #require(report.texture)
        #expect(report.textureFields["keyframes"] == .int(4))
        #expect(report.textureFields["capture_kf"] == .int(4))
        #expect(report.textureFields["kf_dropped"] == .int(0))
        #expect(report.textureFields["texture_kf"] == .int(texture.usedKeyframes))
        #expect(report.textureFields["kf_budget_hit"] == .bool(false))
        #expect(report.textureFields["unseen_tri"] == .int(texture.unseenTriangles))
        #expect(texture.texturedTriangles + texture.fallbackTriangles + texture.unseenTriangles == texture.triangles)
        let millimetres = try #require(report.metrics.accuracyMillimetres)
        #expect(millimetres > 0 && millimetres < 10)
        #expect(report.textureFields["accuracy_mm"] == .double(millimetres))
        #expect(report.stageSeconds["accuracy"] != nil && report.stageSeconds["fill"] != nil)
        // The colour step ran between the bake and the diffusion, and logs its seams.
        let colour = try #require(report.colour)
        #expect(report.stageSeconds["colour"] != nil)
        #expect(report.textureFields["seam_edges"] == .int(colour.seamEdges))
        #expect(report.textureFields["gain_kf"] == .int(colour.solvedKeyframes))
        #expect(report.textureFields["seam_err_after"] != nil)
    }

    @Test func noCaptureFolderIsRefused() async {
        let root = QuickLidarFixtures.temporaryDirectory("lidar-replay-none")
        let result = await LidarReplayEngine().reconstruct(Self.request(root, capture: nil)) { _ in }
        guard case .failed(let kind, _) = result else {
            Issue.record("expected a failure, got \(result)")
            return
        }
        #expect(kind == .invalidImages)
    }

    @Test func aCaptureWithoutFramesIsRefused() async throws {
        let root = QuickLidarFixtures.temporaryDirectory("lidar-replay-empty")
        defer { try? FileManager.default.removeItem(at: root) }
        let capture = root.appending(path: "capture", directoryHint: .isDirectory)
        try Self.writeCapture(into: capture, frames: 0)
        let result = await LidarReplayEngine().reconstruct(Self.request(root, capture: capture)) { _ in }
        guard case .failed(let kind, _) = result else {
            Issue.record("expected a failure, got \(result)")
            return
        }
        #expect(kind == .invalidImages)
    }
}
