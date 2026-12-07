import Foundation
import MeshCore
import Testing
@testable import FusionCore

/// A fresh temporary folder per test.
func temporaryCaptureDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("fusioncore-\(UUID().uuidString)", isDirectory: true)
        .appendingPathComponent("capture", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Suite("Raw capture format: capture/lidar and keyframes")
struct LidarCaptureFormatTests {
    static let scene = SyntheticScene([.sphere(center: SIMD3(0, 1, 0), radius: 0.2), .floor(height: 0.78)])

    @Test func depthRoundTripsInMillimetres() throws {
        var frame = Self.scene.depthFrame(intrinsics: .lidarDepth, cameraToWorld: .lookAt(eye: SIMD3(0, 1.3, 0.8), target: SIMD3(0, 1, 0)))
        frame.depth[0] = .nan
        frame.depth[1] = 0.12345
        frame.depth[2] = 70
        frame.confidence![3] = DepthFrame.Confidence.medium
        let data = LidarCaptureFormat.encodeDepth(frame)
        #expect(data.count == 256 * 192 * 3)
        let decoded = try #require(LidarCaptureFormat.decodeDepth(data, width: 256, height: 192))
        #expect(decoded.depth[0] == 0)
        #expect(decoded.depth[1] == 0.123)
        #expect(decoded.depth[2] == 65.535)
        #expect(decoded.confidence[3] == DepthFrame.Confidence.medium)
        // The floor reaches past 65.535 m at grazing angles: those clamp.
        for i in 4..<decoded.depth.count where frame.depth[i] > 0 && frame.depth[i] < 65 {
            #expect(abs(decoded.depth[i] - frame.depth[i]) <= 0.0005 + 1e-6)
        }
        #expect(LidarCaptureFormat.decodeDepth(data.prefix(100), width: 256, height: 192) == nil)
        #expect(LidarCaptureFormat.keyframeName(7) == "kf-000007.jpg")
    }

    static func writeSession(to directory: URL, poses: [RigidTransform]) throws -> LidarCaptureWriter {
        let info = LidarSessionInfo(depthWidth: 256, depthHeight: 192, imageWidth: 1920, imageHeight: 1440, voxelSize: 0.01, detail: .normal)
        let writer = try LidarCaptureWriter(captureDirectory: directory, info: info)
        for (i, pose) in poses.enumerated() {
            let frame = Self.scene.depthFrame(intrinsics: .lidarDepth, cameraToWorld: pose, timestamp: Double(i) * 0.1)
            let name: String? = i % 3 == 0 ? writer.nextKeyframeName : nil
            try writer.append(frame, colorIntrinsics: .wideColor, keyframeImage: name)
        }
        return writer
    }

    @Test func aWrittenSessionReadsBack() throws {
        let directory = try temporaryCaptureDirectory()
        let poses = SyntheticScene.orbit(target: SIMD3(0, 1, 0), radius: 0.8, height: 0.3, count: 7)
        let writer = try Self.writeSession(to: directory, poses: poses)
        #expect(writer.recorded == 7)
        #expect(writer.keyframes == 3)
        writer.close()

        let reader = try LidarCaptureReader(captureDirectory: directory)
        #expect(reader.info.formatVersion == LidarCaptureFormat.version)
        #expect(reader.records.count == 7)
        #expect(reader.records.map(\.index) == Array(1...7))
        #expect(reader.keyframeRecords.map(\.keyframe) == ["images/kf-000001.jpg", "images/kf-000002.jpg", "images/kf-000003.jpg"])
        #expect(reader.records[1].depthOffset == LidarCaptureFormat.recordSize(width: 256, height: 192))
        var count = 0
        try reader.forEachDepthFrame { record, frame in
            count += 1
            #expect(frame.cameraToWorld == poses[record.index - 1])
            let k = frame.intrinsics, expected = CameraIntrinsics.lidarDepth
            #expect(k.width == 256 && k.height == 192)
            #expect(abs(k.fx - expected.fx) < 1e-3 && abs(k.fy - expected.fy) < 1e-3)
            #expect(abs(k.cx - expected.cx) < 1e-3 && abs(k.cy - expected.cy) < 1e-3)
            #expect(frame.timestamp == Double(record.index - 1) * 0.1)
        }
        #expect(count == 7)
        let keyframes = try reader.textureKeyframes()
        #expect(keyframes.count == 3)
        #expect(keyframes[0].image.lastPathComponent == "kf-000001.jpg")
        #expect(keyframes[0].keyframe.intrinsics == .wideColor)
        #expect(keyframes[0].keyframe.depth != nil)
        let images = reader.keyframeImages
        #expect(images.map(\.image.lastPathComponent) == ["kf-000001.jpg", "kf-000002.jpg", "kf-000003.jpg"])
        #expect(images.map(\.cameraToWorld) == [poses[0], poses[3], poses[6]])
    }

    @Test func aReplacedKeyframeLosesItsPictureButKeepsItsDepth() throws {
        let directory = try temporaryCaptureDirectory()
        let info = LidarSessionInfo(depthWidth: 256, depthHeight: 192, imageWidth: 1920, imageHeight: 1440, voxelSize: 0.01, detail: .normal)
        let writer = try LidarCaptureWriter(captureDirectory: directory, info: info)
        let poses = SyntheticScene.orbit(target: SIMD3(0, 1, 0), radius: 0.8, height: 0.3, count: 4)
        var names: [String] = []
        for (i, pose) in poses.enumerated() {
            let name = writer.nextKeyframeName
            try Data([0xFF, 0xD8]).write(to: writer.imagesDirectory.appendingPathComponent(name))
            // The budget is full from the third keyframe on: it replaces the first.
            if i == 2 { try writer.dropKeyframe(names[0]) }
            try writer.append(Self.scene.depthFrame(intrinsics: .lidarDepth, cameraToWorld: pose, timestamp: Double(i)), colorIntrinsics: .wideColor, keyframeImage: name)
            names.append(name)
        }
        writer.close()
        // Names are never reused; the replaced picture is gone.
        #expect(names == ["kf-000001.jpg", "kf-000002.jpg", "kf-000003.jpg", "kf-000004.jpg"])
        #expect(writer.keyframes == 3 && writer.droppedKeyframes == 1)
        let images = try FileManager.default.contentsOfDirectory(atPath: writer.imagesDirectory.path).sorted()
        #expect(images == ["kf-000002.jpg", "kf-000003.jpg", "kf-000004.jpg"])
        let lines = try String(contentsOf: directory.appendingPathComponent("lidar/frames.jsonl"), encoding: .utf8)
        #expect(lines.contains("{\"dropped\":\"images/kf-000001.jpg\"}\n"))

        let reader = try LidarCaptureReader(captureDirectory: directory)
        #expect(reader.records.count == 4)
        #expect(reader.droppedKeyframes == 1)
        #expect(reader.records[0].keyframe == nil)
        #expect(reader.keyframeRecords.map(\.keyframe) == ["images/kf-000002.jpg", "images/kf-000003.jpg", "images/kf-000004.jpg"])
        #expect(try reader.textureKeyframes().count == 3)
        var frames = 0
        try reader.forEachDepthFrame { _, _ in frames += 1 }
        #expect(frames == 4)
    }

    @Test func aReplacedKeyframeAndAHeldFrameAreBothLeftOutOfTheTextureAndTheAccuracy() throws {
        // Format 2: one keyframe replaced by the budget, one frame held after a pose jump (a keyframe
        // the live capture would not take; an older capture replayed through the gate could have one).
        let directory = try temporaryCaptureDirectory()
        let info = LidarSessionInfo(depthWidth: 256, depthHeight: 192, imageWidth: 1920, imageHeight: 1440, voxelSize: 0.01, detail: .normal)
        #expect(info.formatVersion == 2)
        let writer = try LidarCaptureWriter(captureDirectory: directory, info: info)
        let poses = SyntheticScene.orbit(target: SIMD3(0, 1, 0), radius: 0.8, height: 0.3, count: 5)
        var names: [String] = []
        for (i, pose) in poses.enumerated() {
            let name = writer.nextKeyframeName
            try Data([0xFF, 0xD8]).write(to: writer.imagesDirectory.appendingPathComponent(name))
            if i == 2 { try writer.dropKeyframe(names[0]) }
            try writer.append(
                Self.scene.depthFrame(intrinsics: .lidarDepth, cameraToWorld: pose, timestamp: Double(i)), colorIntrinsics: .wideColor,
                keyframeImage: name, skipFusion: i == 3 ? LidarFrameRecord.heldAfterPoseJump : nil)
            names.append(name)
        }
        writer.close()

        let reader = try LidarCaptureReader(captureDirectory: directory)
        #expect(reader.records.count == 5)
        #expect(reader.droppedKeyframes == 1)
        #expect(reader.records[3].skipFusion == LidarFrameRecord.heldAfterPoseJump)
        let held = QuickLidarReplay.heldRecords(reader)
        #expect(held == [reader.records[3].index])
        // The texture: neither the replaced keyframe (no picture) nor the held one (its pose may be off).
        let keyframes = QuickLidarTexturing.keyframes(from: reader)
        #expect(keyframes.map(\.image.lastPathComponent) == ["kf-000002.jpg", "kf-000003.jpg", "kf-000005.jpg"])
        #expect(QuickLidarTexturing.keyframes(from: reader, skipping: []).count == 4)
        // The accuracy: every frame the fusion took, the replaced keyframe's depth included.
        let frames = DepthAgreement.frames(from: reader, count: 12, skipping: held)
        #expect(frames.map(\.timestamp) == [0, 1, 2, 4])
    }

    @Test func appendingResumesAfterReopening() throws {
        let directory = try temporaryCaptureDirectory()
        let poses = SyntheticScene.orbit(target: SIMD3(0, 1, 0), radius: 0.8, height: 0.3, count: 4)
        try Self.writeSession(to: directory, poses: Array(poses.prefix(2))).close()
        let again = try Self.writeSession(to: directory, poses: Array(poses.suffix(2)))
        again.close()
        let reader = try LidarCaptureReader(captureDirectory: directory)
        #expect(reader.records.count == 4)
        #expect(reader.records[2].depthOffset == 2 * LidarCaptureFormat.recordSize(width: 256, height: 192))
        var frames = 0
        try reader.forEachDepthFrame { _, _ in frames += 1 }
        #expect(frames == 4)
    }

    @Test func aCaptureCutShortStillReads() throws {
        let directory = try temporaryCaptureDirectory()
        let poses = SyntheticScene.orbit(target: SIMD3(0, 1, 0), radius: 0.8, height: 0.3, count: 3)
        try Self.writeSession(to: directory, poses: poses).close()
        let lidar = directory.appendingPathComponent("lidar")
        // The app was killed mid-write: half a JSON line and half a depth record.
        let frames = lidar.appendingPathComponent(LidarCaptureFormat.framesFile)
        var lines = try Data(contentsOf: frames)
        lines.append(Data("{\"index\":4,\"time\":0.3,\"po".utf8))
        try lines.write(to: frames)
        let depth = lidar.appendingPathComponent(LidarCaptureFormat.depthFile)
        var bytes = try Data(contentsOf: depth)
        bytes.removeLast(1000)
        try bytes.write(to: depth)

        let reader = try LidarCaptureReader(captureDirectory: directory)
        #expect(reader.records.count == 3)
        var read = 0
        try reader.forEachDepthFrame { _, _ in read += 1 }
        #expect(read == 2)
    }

    @Test func badSessionsAreRefused() throws {
        let directory = try temporaryCaptureDirectory()
        #expect(throws: LidarCaptureReader.ReadError.missingSession) { try LidarCaptureReader(captureDirectory: directory) }
        var info = LidarSessionInfo(depthWidth: 256, depthHeight: 192, imageWidth: 1920, imageHeight: 1440, voxelSize: 0.01, detail: .high)
        info.formatVersion = 99
        let lidar = directory.appendingPathComponent("lidar")
        try FileManager.default.createDirectory(at: lidar, withIntermediateDirectories: true)
        try JSONEncoder().encode(info).write(to: lidar.appendingPathComponent(LidarCaptureFormat.sessionFile))
        #expect(throws: LidarCaptureReader.ReadError.unsupportedVersion(99)) { try LidarCaptureReader(captureDirectory: directory) }
        info.formatVersion = 1
        info.depthWidth = 0
        try JSONEncoder().encode(info).write(to: lidar.appendingPathComponent(LidarCaptureFormat.sessionFile))
        #expect(throws: LidarCaptureReader.ReadError.invalidSizes) { try LidarCaptureReader(captureDirectory: directory) }
    }

    @Test func keyframePathsMustStayInsideTheCapture() {
        #expect(LidarCapturePaths.isSafe("images/kf-000001.jpg"))
        #expect(!LidarCapturePaths.isSafe("../secret.jpg"))
        #expect(!LidarCapturePaths.isSafe("/etc/passwd"))
        #expect(!LidarCapturePaths.isSafe("images//a.jpg"))
        #expect(!LidarCapturePaths.isSafe("images\\a.jpg"))
        #expect(!LidarCapturePaths.isSafe(""))
    }

    @Test func aReplayRebuildsTheScan() throws {
        let directory = try temporaryCaptureDirectory()
        let centre = SIMD3<Float>(0, 1, 0)
        let scene = SyntheticScene([.sphere(center: centre, radius: 0.2)])
        let info = LidarSessionInfo(depthWidth: 256, depthHeight: 192, imageWidth: 1920, imageHeight: 1440, voxelSize: 0.01, detail: .normal)
        let writer = try LidarCaptureWriter(captureDirectory: directory, info: info)
        for (i, pose) in FusionAccuracyTests.views(around: centre, radius: 0.7, perRing: 8).enumerated() {
            try writer.append(scene.depthFrame(intrinsics: .lidarDepth, cameraToWorld: pose, noise: 0.002, seed: UInt64(i + 1)), colorIntrinsics: .wideColor)
        }
        writer.close()

        let reader = try LidarCaptureReader(captureDirectory: directory)
        let parameters = QuickLidarReplay.parameters(for: reader.info, availableMemory: 1_000_000_000)
        #expect(parameters.voxelSize == 0.01)
        var reports: [Double] = []
        let volume = try QuickLidarReplay.fuse(reader, parameters: parameters, progress: { reports.append($0) })
        #expect(reports.last == 1)
        let (mesh, _) = QuickLidarReconstruction.geometry(from: volume.field, options: .init(targetTriangles: 100_000))
        let errors = mesh.positions.map { abs(length($0 - centre) - 0.2) }
        #expect(errors.reduce(0, +) / Float(errors.count) < 0.003)
        #expect(throws: CancellationError.self) {
            try QuickLidarReplay.fuse(reader, parameters: parameters, isCancelled: { true })
        }

        // The model's «точність»: the median |model − LiDAR| over frames spread over the recording.
        let frames = DepthAgreement.frames(from: reader, count: 12)
        #expect(frames.count == 12)
        #expect(frames.first?.timestamp == reader.records.first?.time && frames.last?.timestamp == reader.records.last?.time)
        #expect(DepthAgreement.frames(from: reader, count: 1000).count == reader.records.count)
        let own = try #require(DepthAgreement.measure(mesh, frames: frames))
        #expect(own.median < 0.003, "\(own.median)")
        #expect(own.frames == 12 && own.pixels > 10_000)
        // Grown by 5 % (1 cm on this sphere): the frames see it.
        let grown = try #require(DepthAgreement.measure(mesh.scaled(by: 1.05, about: centre), frames: frames))
        #expect(grown.median > 0.006, "\(grown.median)")
        #expect(DepthAgreement.measure(mesh, frames: []) == nil)
    }

    @Test func theMedianIsSelectedWithoutSorting() {
        var random = SplitMix64(seed: 3)
        for count in [1, 2, 3, 10, 101, 1000] {
            let values = (0..<count).map { _ in Float(random.next() % 50) / 7 }
            let sorted = values.sorted()
            for k in Set([0, count / 2, count - 1]) {
                var copy = values
                #expect(DepthAgreement.select(&copy, k) == sorted[k])
            }
        }
    }

    @Test func aBrokenVoxelSizeFallsBackToTheDetail() {
        var info = LidarSessionInfo(depthWidth: 256, depthHeight: 192, imageWidth: 1920, imageHeight: 1440, voxelSize: .nan, detail: .high)
        #expect(QuickLidarReplay.parameters(for: info, availableMemory: nil).voxelSize == QuickLidarPolicy.voxelSize(detail: .high, distance: nil))
        info.voxelSize = 5
        #expect(QuickLidarReplay.parameters(for: info, availableMemory: nil).voxelSize == QuickLidarPolicy.voxelSize(detail: .high, distance: nil))
    }
}
