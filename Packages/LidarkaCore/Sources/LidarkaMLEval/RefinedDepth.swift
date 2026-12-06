import Foundation
import FusionCore

/// Refined keyframe depth written by `tools/ml/refine.py` (spike S-AI-1, tools/ml/README.md):
///
///     <out>/refined.json       RefinedDepthManifest: size, model, one entry per keyframe
///     <out>/depth/kf-*.bin     per keyframe, the layout of a `depth.bin` record at width × height:
///                              UInt16 LE millimetres (0 = none), then UInt8 LiDAR confidence
///                              (the recorded frame's, upsampled to nearest)
///
/// Sensor orientation, like the keyframe image and the LiDAR frame; `intrinsics` are the colour
/// camera's scaled to width × height (`CameraIntrinsics.scaled`); `pose` is the frame's camera → world.
public struct RefinedDepthManifest: Codable, Equatable, Sendable {
    public static let format = "lidarka-refined-depth"
    public static let version = 1
    public static let fileName = "refined.json"

    public struct Agreement: Codable, Equatable, Sendable {
        public var highPixels: Int?
        public var weakShare: Double?
        public var medianAbsCm: Double?
        public var p90AbsCm: Double?
        public var medianSignedCm: Double?

        public init(medianSignedCm: Double? = nil) {
            self.medianSignedCm = medianSignedCm
        }
    }

    public struct Frame: Codable, Equatable, Sendable {
        /// The record's `index` in `frames.jsonl`.
        public var index: Int
        /// `images/kf-….jpg`, as in `frames.jsonl`.
        public var keyframe: String
        /// Relative to the refined folder.
        public var depthFile: String
        /// Camera → world, column-major (as `frames.jsonl`).
        public var pose: [Float]
        /// `fx, fy, cx, cy` at width × height.
        public var intrinsics: [Float]
        /// The model's time for this keyframe, seconds.
        public var seconds: Double?
        public var agreement: Agreement?

        public init(index: Int, keyframe: String, depthFile: String, pose: [Float], intrinsics: [Float], seconds: Double? = nil, agreement: Agreement? = nil) {
            self.index = index
            self.keyframe = keyframe
            self.depthFile = depthFile
            self.pose = pose
            self.intrinsics = intrinsics
            self.seconds = seconds
            self.agreement = agreement
        }

        /// `kf-000001`.
        public var name: String {
            ((keyframe as NSString).lastPathComponent as NSString).deletingPathExtension
        }
    }

    public struct Model: Codable, Equatable, Sendable {
        public var name: String?
        public var repo: String?
        public var revision: String?
        public var upstreamCommit: String?
        public var device: String?
        public var inputOrientation: String?

        public init(name: String? = nil) {
            self.name = name
        }
    }

    public var format: String
    public var formatVersion: Int
    public var width: Int
    public var height: Int
    public var orientation: String
    public var model: Model?
    public var frames: [Frame]

    public init(width: Int, height: Int, model: Model? = nil, frames: [Frame]) {
        format = Self.format
        formatVersion = Self.version
        self.width = width
        self.height = height
        orientation = "sensor"
        self.model = model
        self.frames = frames
    }
}

/// A refined-depth folder, read and checked against its capture.
public struct RefinedDepthSet: Sendable {
    public enum ReadError: Error, Equatable {
        case missingManifest
        case wrongFormat(String)
        case unsupportedVersion(Int)
        case invalidSize
        case notSensorOrientation(String)
        case unsafePath(String)
        case badFrame(String)
        case missingRecord(String)
        case intrinsicsMismatch(String)
        case shortRecord(String)
    }

    public let directory: URL
    public let manifest: RefinedDepthManifest

    public init(directory: URL) throws {
        self.directory = directory
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(RefinedDepthManifest.fileName)) else {
            throw ReadError.missingManifest
        }
        let manifest = try JSONDecoder().decode(RefinedDepthManifest.self, from: data)
        guard manifest.format == RefinedDepthManifest.format else { throw ReadError.wrongFormat(manifest.format) }
        guard manifest.formatVersion <= RefinedDepthManifest.version else { throw ReadError.unsupportedVersion(manifest.formatVersion) }
        guard (1...8192).contains(manifest.width), (1...8192).contains(manifest.height) else { throw ReadError.invalidSize }
        guard manifest.orientation == "sensor" else { throw ReadError.notSensorOrientation(manifest.orientation) }
        for frame in manifest.frames {
            guard Self.isSafe(frame.depthFile) else { throw ReadError.unsafePath(frame.depthFile) }
            guard frame.pose.count == 16, frame.intrinsics.count == 4, frame.intrinsics.allSatisfy(\.isFinite),
                  frame.intrinsics[0] > 0, frame.intrinsics[1] > 0
            else { throw ReadError.badFrame(frame.keyframe) }
        }
        self.manifest = manifest
    }

    public var frames: [RefinedDepthManifest.Frame] { manifest.frames }

    /// The intrinsics a refined frame must have: its record's colour intrinsics scaled to the refined size.
    public func expectedIntrinsics(for record: LidarFrameRecord, info: LidarSessionInfo) -> CameraIntrinsics? {
        record.colorIntrinsics(width: info.imageWidth, height: info.imageHeight)?
            .scaled(toWidth: manifest.width, height: manifest.height)
    }

    /// Every frame must match a keyframe record of the capture (same index, image, pose) and carry
    /// the record's intrinsics scaled to the refined size (within `tolerance` pixels).
    public func validate(against reader: LidarCaptureReader, tolerance: Float = 0.01) throws {
        let records = Dictionary(reader.records.map { ($0.index, $0) }, uniquingKeysWith: { first, _ in first })
        for frame in manifest.frames {
            guard let record = records[frame.index], record.keyframe == frame.keyframe else {
                throw ReadError.missingRecord(frame.keyframe)
            }
            guard zip(record.pose, frame.pose).allSatisfy({ abs($0 - $1) <= 1e-5 }) else { throw ReadError.badFrame(frame.keyframe) }
            guard let expected = expectedIntrinsics(for: record, info: reader.info) else { throw ReadError.badFrame(frame.keyframe) }
            let actual = [expected.fx, expected.fy, expected.cx, expected.cy]
            guard zip(actual, frame.intrinsics).allSatisfy({ abs($0 - $1) <= tolerance }) else {
                throw ReadError.intrinsicsMismatch(frame.keyframe)
            }
        }
    }

    /// A frame's depth as fusion input. `confidence` replaces the stored LiDAR confidence for every
    /// pixel when given; `offset` (metres) is subtracted from every measured depth (see
    /// `RefinedAlignment`); `onlyWeak` keeps only the pixels the LiDAR left below medium confidence.
    public func depthFrame(_ frame: RefinedDepthManifest.Frame, confidence: UInt8? = nil, offset: Float = 0, onlyWeak: Bool = false) throws -> DepthFrame {
        guard let pose = RigidTransform(columnMajor: frame.pose) else { throw ReadError.badFrame(frame.keyframe) }
        let url = directory.appendingPathComponent(frame.depthFile)
        guard let data = try? Data(contentsOf: url),
              let decoded = LidarCaptureFormat.decodeDepth(data, width: manifest.width, height: manifest.height)
        else { throw ReadError.shortRecord(frame.depthFile) }
        var depth = decoded.depth
        if offset != 0 {
            for i in depth.indices where depth[i] > 0 { depth[i] = max(0, depth[i] - offset) }
        }
        if onlyWeak {
            for i in depth.indices where decoded.confidence[i] >= DepthFrame.Confidence.medium { depth[i] = 0 }
        }
        let intrinsics = CameraIntrinsics(
            fx: frame.intrinsics[0], fy: frame.intrinsics[1], cx: frame.intrinsics[2], cy: frame.intrinsics[3],
            width: manifest.width, height: manifest.height)
        let levels = confidence.map { [UInt8](repeating: $0, count: depth.count) } ?? decoded.confidence
        return DepthFrame(intrinsics: intrinsics, cameraToWorld: pose, depth: depth, confidence: levels)
    }

    /// Relative, inside the folder, no `..`.
    static func isSafe(_ path: String) -> Bool {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\\") else { return false }
        return path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }
}

/// How refined depth is brought onto the LiDAR before fusion.
public enum RefinedAlignment: String, CaseIterable, Sendable {
    /// The model's metres as they are.
    case none
    /// Minus the keyframe's median signed difference to its LiDAR frame on high-confidence pixels
    /// (`agreement.medianSignedCm`, refine.py): removes a constant per-frame offset.
    case offset

    public func offset(for frame: RefinedDepthManifest.Frame) -> Float {
        switch self {
        case .none: return 0
        case .offset: return Float(frame.agreement?.medianSignedCm ?? 0) / 100
        }
    }
}
