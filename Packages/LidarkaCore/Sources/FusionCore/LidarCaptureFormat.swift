import Foundation

/// Quick LiDAR's raw data inside a scan bundle, enough to fuse the scan again from scratch and to
/// export it for desktop tools (Nerfstudio, COLMAP). docs/dev/quick-lidar.md documents it.
///
///     capture/
///       images/kf-000001.jpg …     colour keyframes, full camera resolution, sensor orientation
///       lidar/session.json         LidarSessionInfo: format version, sizes, voxel size, detail, box
///       lidar/frames.jsonl         one LidarFrameRecord per line, in capture order (version 2:
///                                  frames the live fusion held after a pose jump say so)
///       lidar/depth.bin            per recorded frame: depth (UInt16 LE, millimetres, 0 = none)
///                                  then confidence (UInt8, ARKit levels), row-major, top row first
///
/// The raw export («Сирі дані») adds the cameras (`CameraExport`): Nerfstudio's `transforms.json`
/// and COLMAP's `sparse/0`, made from `frames.jsonl` when exported, not stored.
///
/// Appending a line and a record is crash-safe: a reader ignores a half-written last line and a
/// record whose bytes are not all there.
public enum LidarCaptureFormat {
    /// 2: `frames.jsonl` marks the frames the live fusion held back after a pose jump
    /// (`LidarFrameRecord.skipFusion`), and the replay leaves out exactly those. A version 1 capture
    /// has no marks: the replay runs the same gate over its recorded poses. Readers take both.
    public static let version = 2
    public static let folder = "lidar"
    public static let sessionFile = "session.json"
    public static let framesFile = "frames.jsonl"
    public static let depthFile = "depth.bin"
    public static let transformsFile = "transforms.json"

    /// `images/kf-000001.jpg`: relative to `capture/`.
    public static func keyframeName(_ index: Int) -> String {
        "kf-" + String(format: "%06d", index) + ".jpg"
    }

    /// Bytes of one depth record.
    public static func recordSize(width: Int, height: Int) -> Int {
        width * height * 3
    }

    /// Depth in metres → the stored millimetres (0 for no measurement; clamped to 65.535 m).
    public static func encodeDepth(_ frame: DepthFrame) -> Data {
        var bytes = [UInt8](repeating: 0, count: recordSize(width: frame.width, height: frame.height))
        let count = frame.depth.count
        for i in 0..<count {
            let metres = frame.depth[i]
            let millimetres = metres.isFinite && metres > 0 ? UInt16(min(65_535, (metres * 1000).rounded())) : 0
            bytes[i * 2] = UInt8(millimetres & 0xFF)
            bytes[i * 2 + 1] = UInt8(millimetres >> 8)
        }
        if let confidence = frame.confidence {
            for i in 0..<count { bytes[count * 2 + i] = confidence[i] }
        } else {
            for i in 0..<count { bytes[count * 2 + i] = DepthFrame.Confidence.high }
        }
        return Data(bytes)
    }

    /// The depth and confidence of one record, or nil when the bytes are short.
    public static func decodeDepth(_ data: Data, width: Int, height: Int) -> (depth: [Float], confidence: [UInt8])? {
        let count = width * height
        guard width > 0, height > 0, data.count >= recordSize(width: width, height: height) else { return nil }
        let bytes = [UInt8](data.prefix(recordSize(width: width, height: height)))
        var depth = [Float](repeating: 0, count: count)
        for i in 0..<count {
            depth[i] = Float(UInt16(bytes[i * 2]) | UInt16(bytes[i * 2 + 1]) << 8) / 1000
        }
        return (depth, Array(bytes[(count * 2)..<(count * 3)]))
    }
}

/// `lidar/session.json`.
public struct LidarSessionInfo: Codable, Equatable, Sendable {
    public var formatVersion: Int
    public var depthWidth: Int
    public var depthHeight: Int
    public var imageWidth: Int
    public var imageHeight: Int
    /// The parameters the live fusion used (a reprocess may choose others).
    public var voxelSize: Float
    public var detail: QuickLidarDetail
    public var bounds: FusionBounds?

    public init(
        depthWidth: Int, depthHeight: Int, imageWidth: Int, imageHeight: Int, voxelSize: Float,
        detail: QuickLidarDetail, bounds: FusionBounds? = nil
    ) {
        formatVersion = LidarCaptureFormat.version
        self.depthWidth = depthWidth
        self.depthHeight = depthHeight
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
        self.voxelSize = voxelSize
        self.detail = detail
        self.bounds = bounds
    }
}

/// One line of `lidar/frames.jsonl`: a frame whose depth was recorded, and its keyframe image if
/// it became one.
public struct LidarFrameRecord: Codable, Equatable, Sendable {
    /// 1, 2, 3… in capture order.
    public var index: Int
    /// ARKit's timestamp, seconds.
    public var time: Double
    /// Camera-to-world, column-major 4×4 (`simd_float4x4` layout), ARKit camera axes.
    public var pose: [Float]
    /// `fx, fy, cx, cy` at the colour image's resolution (`LidarSessionInfo.imageWidth/Height`).
    public var intrinsics: [Float]
    /// The record's byte offset in `depth.bin`.
    public var depthOffset: Int
    /// `images/kf-000001.jpg` when this frame is a keyframe.
    public var keyframe: String?
    /// Why the live fusion left this frame out, when it did (version 2): `pose_jump`, the poses were
    /// settling after a jump (`PoseJumpGate`). The replay leaves it out too; the export keeps it.
    public var skipFusion: String?

    /// `skipFusion` for a frame held after a pose jump.
    public static let heldAfterPoseJump = "pose_jump"

    public init(
        index: Int, time: Double, pose: RigidTransform, intrinsics: CameraIntrinsics, depthOffset: Int, keyframe: String? = nil,
        skipFusion: String? = nil
    ) {
        self.index = index
        self.time = time
        self.pose = pose.columnMajor
        self.intrinsics = [intrinsics.fx, intrinsics.fy, intrinsics.cx, intrinsics.cy]
        self.depthOffset = depthOffset
        self.keyframe = keyframe
        self.skipFusion = skipFusion
    }

    public var cameraToWorld: RigidTransform? { RigidTransform(columnMajor: pose) }

    public func colorIntrinsics(width: Int, height: Int) -> CameraIntrinsics? {
        guard intrinsics.count == 4, intrinsics.allSatisfy(\.isFinite), intrinsics[0] > 0, intrinsics[1] > 0 else { return nil }
        return CameraIntrinsics(fx: intrinsics[0], fy: intrinsics[1], cx: intrinsics[2], cy: intrinsics[3], width: width, height: height)
    }

    /// One JSON line, keys sorted, with the trailing newline.
    public func line() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var data = try encoder.encode(self)
        data.append(0x0A)
        return data
    }
}

/// A line of `lidar/frames.jsonl` that is not a frame: the capture's keyframe budget
/// (`KeyframeSelector`) replaced the keyframe `dropped` (`images/kf-….jpg`) and its image is deleted.
/// Readers older than it skip the line (it is not a `LidarFrameRecord`), so the format stays 1.
public struct LidarDroppedKeyframe: Codable, Equatable, Sendable {
    public var dropped: String

    public init(dropped: String) {
        self.dropped = dropped
    }
}

/// Appends raw frames to a bundle's `capture/` while capturing. Not thread-safe: one writer, one queue.
public final class LidarCaptureWriter: @unchecked Sendable {
    public let captureDirectory: URL
    public private(set) var info: LidarSessionInfo
    public private(set) var recorded = 0
    /// Keyframe images in `images/` now, and how many the budget replaced (`dropKeyframe`).
    public private(set) var keyframes = 0
    public private(set) var droppedKeyframes = 0
    /// Keyframe names handed out: a replaced keyframe's name is never reused.
    private var keyframeSerial = 0
    private var frames: FileHandle?
    private var depth: FileHandle?
    private var depthOffset = 0

    public var lidarDirectory: URL { captureDirectory.appendingPathComponent(LidarCaptureFormat.folder, isDirectory: true) }
    public var imagesDirectory: URL { captureDirectory.appendingPathComponent("images", isDirectory: true) }

    /// Creates `lidar/` and writes `session.json`; existing frames are kept (appending resumes).
    public init(captureDirectory: URL, info: LidarSessionInfo, fileManager: FileManager = .default) throws {
        self.captureDirectory = captureDirectory
        self.info = info
        try fileManager.createDirectory(at: lidarDirectory, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: imagesDirectory, withIntermediateDirectories: true)
        try Self.encoder.encode(info).write(to: lidarDirectory.appendingPathComponent(LidarCaptureFormat.sessionFile), options: .atomic)
        let framesURL = lidarDirectory.appendingPathComponent(LidarCaptureFormat.framesFile)
        let depthURL = lidarDirectory.appendingPathComponent(LidarCaptureFormat.depthFile)
        for url in [framesURL, depthURL] where !fileManager.fileExists(atPath: url.path) {
            _ = fileManager.createFile(atPath: url.path, contents: nil)
        }
        frames = try FileHandle(forWritingTo: framesURL)
        depth = try FileHandle(forWritingTo: depthURL)
        try frames?.seekToEnd()
        depthOffset = Int(try depth?.seekToEnd() ?? 0)
    }

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()

    /// The session's settings changed before the first frame (the voxel size is chosen on «Запис»).
    public func update(_ info: LidarSessionInfo) throws {
        self.info = info
        try Self.encoder.encode(info).write(to: lidarDirectory.appendingPathComponent(LidarCaptureFormat.sessionFile), options: .atomic)
    }

    /// Appends a depth frame (and names its keyframe image, which the caller writes to
    /// `imagesDirectory` itself). `skipFusion`: the live fusion left the frame out, and why
    /// (`LidarFrameRecord.heldAfterPoseJump`). Returns the record.
    @discardableResult
    public func append(
        _ frame: DepthFrame, colorIntrinsics: CameraIntrinsics, keyframeImage: String? = nil, skipFusion: String? = nil
    ) throws -> LidarFrameRecord {
        guard let frames, let depth else { throw CocoaError(.fileWriteUnknown) }
        let bytes = LidarCaptureFormat.encodeDepth(frame)
        try depth.write(contentsOf: bytes)
        recorded += 1
        if keyframeImage != nil {
            keyframes += 1
            keyframeSerial += 1
        }
        let record = LidarFrameRecord(
            index: recorded, time: frame.timestamp, pose: frame.cameraToWorld, intrinsics: colorIntrinsics,
            depthOffset: depthOffset, keyframe: keyframeImage.map { "images/" + $0 }, skipFusion: skipFusion)
        depthOffset += bytes.count
        try frames.write(contentsOf: record.line())
        return record
    }

    /// The next keyframe's file name.
    public var nextKeyframeName: String { LidarCaptureFormat.keyframeName(keyframeSerial + 1) }

    /// The keyframe budget replaced the keyframe `name` (as passed to `append`): a line says so, then
    /// its image goes (a crash in between leaves an unused image, never a keyframe without one).
    public func dropKeyframe(_ name: String, fileManager: FileManager = .default) throws {
        guard let frames else { throw CocoaError(.fileWriteUnknown) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var line = try encoder.encode(LidarDroppedKeyframe(dropped: "images/" + name))
        line.append(0x0A)
        try frames.write(contentsOf: line)
        try? fileManager.removeItem(at: imagesDirectory.appendingPathComponent(name))
        keyframes -= 1
        droppedKeyframes += 1
    }

    public func close() {
        try? frames?.synchronize()
        try? depth?.synchronize()
        try? frames?.close()
        try? depth?.close()
        frames = nil
        depth = nil
    }

    deinit { close() }
}

/// Reads a bundle's raw Quick LiDAR data back (reprocessing, export). Tolerant of a capture cut
/// short: broken lines and short records are skipped. A frame whose keyframe the capture's budget
/// replaced later (`LidarDroppedKeyframe`) reads as a plain depth frame.
public struct LidarCaptureReader: Sendable {
    public let captureDirectory: URL
    public let info: LidarSessionInfo
    public let records: [LidarFrameRecord]
    /// Keyframes the capture's budget replaced (their images are gone; their lines read as plain
    /// depth frames).
    public let droppedKeyframes: Int

    public enum ReadError: Error, Equatable {
        case missingSession
        case unsupportedVersion(Int)
        case invalidSizes
    }

    public init(captureDirectory: URL) throws {
        self.captureDirectory = captureDirectory
        let lidar = captureDirectory.appendingPathComponent(LidarCaptureFormat.folder, isDirectory: true)
        guard let data = try? Data(contentsOf: lidar.appendingPathComponent(LidarCaptureFormat.sessionFile)),
              let info = try? JSONDecoder().decode(LidarSessionInfo.self, from: data)
        else { throw ReadError.missingSession }
        guard info.formatVersion <= LidarCaptureFormat.version else { throw ReadError.unsupportedVersion(info.formatVersion) }
        guard (1...4096).contains(info.depthWidth), (1...4096).contains(info.depthHeight),
              (1...16384).contains(info.imageWidth), (1...16384).contains(info.imageHeight)
        else { throw ReadError.invalidSizes }
        self.info = info
        let lines = (try? Data(contentsOf: lidar.appendingPathComponent(LidarCaptureFormat.framesFile))) ?? Data()
        let decoder = JSONDecoder()
        var records: [LidarFrameRecord] = []
        var dropped = Set<String>()
        for line in lines.split(separator: 0x0A) {
            if let record = try? decoder.decode(LidarFrameRecord.self, from: Data(line)) {
                if record.cameraToWorld != nil && record.depthOffset >= 0 { records.append(record) }
            } else if let marker = try? decoder.decode(LidarDroppedKeyframe.self, from: Data(line)) {
                dropped.insert(marker.dropped)
            }
        }
        var count = 0
        for i in records.indices {
            guard let name = records[i].keyframe, dropped.contains(name) else { continue }
            records[i].keyframe = nil
            count += 1
        }
        self.records = records
        droppedKeyframes = count
    }

    public var lidarDirectory: URL { captureDirectory.appendingPathComponent(LidarCaptureFormat.folder, isDirectory: true) }

    public var keyframeRecords: [LidarFrameRecord] { records.filter { $0.keyframe != nil } }

    /// The live fusion's verdict is in the frames (`LidarFrameRecord.skipFusion`, version 2+).
    public var marksHeldFrames: Bool { info.formatVersion >= 2 }

    /// The camera of every recorded frame the fusion took (camera to world): the mirror filter's
    /// viewpoints. A frame held after a pose jump is left out, its pose may be off.
    public var cameraPoses: [RigidTransform] { records.filter { $0.skipFusion == nil }.compactMap(\.cameraToWorld) }

    /// The keyframes' images and poses in capture order, without their depth (the thumbnail).
    public var keyframeImages: [(image: URL, cameraToWorld: RigidTransform)] {
        keyframeRecords.compactMap { record in
            guard let name = record.keyframe, LidarCapturePaths.isSafe(name), let pose = record.cameraToWorld else { return nil }
            return (captureDirectory.appendingPathComponent(name), pose)
        }
    }

    /// The depth frame of a record, read from `depth.bin`; nil when its bytes are missing.
    public func depthFrame(_ record: LidarFrameRecord, handle: FileHandle) -> DepthFrame? {
        let size = LidarCaptureFormat.recordSize(width: info.depthWidth, height: info.depthHeight)
        guard let pose = record.cameraToWorld,
              let color = record.colorIntrinsics(width: info.imageWidth, height: info.imageHeight),
              (try? handle.seek(toOffset: UInt64(record.depthOffset))) != nil,
              let data = try? handle.read(upToCount: size),
              let decoded = LidarCaptureFormat.decodeDepth(data, width: info.depthWidth, height: info.depthHeight)
        else { return nil }
        return DepthFrame(
            intrinsics: color.scaled(toWidth: info.depthWidth, height: info.depthHeight), cameraToWorld: pose,
            depth: decoded.depth, confidence: decoded.confidence, timestamp: record.time)
    }

    /// Every recorded depth frame in order, read one at a time.
    public func forEachDepthFrame(_ body: (LidarFrameRecord, DepthFrame) throws -> Void) throws {
        let handle = try FileHandle(forReadingFrom: lidarDirectory.appendingPathComponent(LidarCaptureFormat.depthFile))
        defer { try? handle.close() }
        for record in records {
            if let frame = depthFrame(record, handle: handle) {
                try body(record, frame)
            }
        }
    }

    /// The texture keyframes (with their depth for the occlusion test) and their image URLs; at most
    /// `limit`, evenly spread over the capture (only those have their depth read), none of the
    /// `held` records (`QuickLidarReplay.heldRecords`).
    public func textureKeyframes(limit: Int = .max, skipping held: Set<Int> = []) throws -> [(keyframe: TextureKeyframe, image: URL)] {
        let handle = try FileHandle(forReadingFrom: lidarDirectory.appendingPathComponent(LidarCaptureFormat.depthFile))
        defer { try? handle.close() }
        let usable = keyframeRecords.filter { record in
            !held.contains(record.index) && record.keyframe.map(LidarCapturePaths.isSafe) == true
                && record.colorIntrinsics(width: info.imageWidth, height: info.imageHeight) != nil
        }
        let picked = usable.count > limit ? (0..<max(0, limit)).map { usable[$0 * usable.count / limit] } : usable
        return picked.compactMap { record in
            guard let name = record.keyframe, LidarCapturePaths.isSafe(name),
                  let pose = record.cameraToWorld,
                  let intrinsics = record.colorIntrinsics(width: info.imageWidth, height: info.imageHeight)
            else { return nil }
            return (TextureKeyframe(intrinsics: intrinsics, cameraToWorld: pose, depth: depthFrame(record, handle: handle)),
                    captureDirectory.appendingPathComponent(name))
        }
    }
}

enum LidarCapturePaths {
    /// Relative, inside `capture/`, no `..`: bundles arrive from other people.
    static func isSafe(_ path: String) -> Bool {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\\") else { return false }
        return path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }
}
