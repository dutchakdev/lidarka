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
