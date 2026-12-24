import Foundation

/// The manifest of a scan bundle, `<id>.scan/scan.json`. Files are the source of truth for a
/// scan; the library index is a cache rebuilt from these manifests.
///
/// Compatibility: a reader ignores keys it does not know (newer builds may add some within the
/// same `schemaVersion`); a manifest with a higher `schemaVersion` than this build knows is
/// refused rather than misread. Times are stored in ISO 8601, to the second.
public struct ScanManifest: Codable, Equatable, Sendable {
    /// The newest schema this build reads and writes.
    public static let currentSchemaVersion = 1
    /// The manifest's file name inside a scan bundle.
    public static let fileName = "scan.json"

    public var schemaVersion: Int
    public var id: UUID
    public var name: String
    public var createdAt: Date
    public var mode: CaptureMode
    public var device: CaptureDevice
    /// Where the scan is in its life; absent in early manifests, read as `.captured`.
    public var status: ScanStatus
    /// What the capture produced (frames, passes); nil until the capture ends.
    public var capture: CaptureStats?
    /// Why the last capture or processing failed; the raw data stays intact.
    public var failure: ScanFailure?
    /// Processed models, newest last. Paths are relative to the bundle root.
    public var models: [ModelEntry]
    /// Not captured here: imported from a file or the demo. Absent (nil) for captured scans.
    public var origin: ScanOrigin?
    /// The model the person chose as current («Версії моделі» in the details, `ModelVersions`): a
    /// path in `models`. Absent: the newest of the best quality (`currentModel(exists:)`). A new
    /// edit or AI version sets it to itself; a new reconstruction clears it.
    public var currentModelPath: String?
    /// What the photos of a `.photos` scan show; nil for every other mode.
    public var photoSubject: PhotoSubject?
    /// How many photos of a `.photos` scan carry the distances the app's camera measured (LiDAR): with
    /// enough of them the model comes out in its real size (`PhotoSet.knowsSize`).
    public var photosWithDepth: Int?

    public init(
        id: UUID = UUID(),
        name: String,
        createdAt: Date,
        mode: CaptureMode,
        device: CaptureDevice,
        status: ScanStatus = .captured,
        capture: CaptureStats? = nil,
        failure: ScanFailure? = nil,
        models: [ModelEntry] = [],
        origin: ScanOrigin? = nil,
        currentModelPath: String? = nil,
        photoSubject: PhotoSubject? = nil,
        photosWithDepth: Int? = nil
    ) {
        self.schemaVersion = Self.currentSchemaVersion
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.mode = mode
        self.device = device
        self.status = status
        self.capture = capture
        self.failure = failure
        self.models = models
        self.origin = origin
        self.currentModelPath = currentModelPath
        self.photoSubject = photoSubject
        self.photosWithDepth = photosWithDepth
    }

    enum CodingKeys: String, CodingKey {
        case schemaVersion, id, name, createdAt, mode, device, status, capture, failure, models, origin
        case currentModelPath = "currentModel"
        case photoSubject, photosWithDepth
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        mode = try container.decode(CaptureMode.self, forKey: .mode)
        device = try container.decode(CaptureDevice.self, forKey: .device)
        status = try container.decodeIfPresent(ScanStatus.self, forKey: .status) ?? .captured
        capture = try container.decodeIfPresent(CaptureStats.self, forKey: .capture)
        failure = try container.decodeIfPresent(ScanFailure.self, forKey: .failure)
        models = try container.decodeIfPresent([ModelEntry].self, forKey: .models) ?? []
        origin = try container.decodeIfPresent(ScanOrigin.self, forKey: .origin)
        currentModelPath = try container.decodeIfPresent(String.self, forKey: .currentModelPath)
        photoSubject = try container.decodeIfPresent(PhotoSubject.self, forKey: .photoSubject)
        photosWithDepth = try container.decodeIfPresent(Int.self, forKey: .photosWithDepth)
    }

    /// The newest model of the best quality available: `max` over `on-device` over `preview`.
    public var bestModel: ModelEntry? {
        models.enumerated().max { lhs, rhs in
            (lhs.element.quality.rank, lhs.offset) < (rhs.element.quality.rank, rhs.offset)
        }?.element
    }

    /// Encodes the manifest as stable, human-readable JSON (sorted keys).
    public func encoded() throws -> Data {
        try validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }

    /// Decodes and validates a manifest. Throws for a newer schema or an unsafe model path.
    public static func decode(from data: Data) throws -> ScanManifest {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let version = try decoder.decode(SchemaProbe.self, from: data).schemaVersion
        guard version >= 1, version <= currentSchemaVersion else {
            throw ScanManifestError.unsupportedSchemaVersion(version)
        }
        let manifest = try decoder.decode(ScanManifest.self, from: data)
        try manifest.validate()
        return manifest
    }

    /// A model path must stay inside the bundle: scan bundles arrive from other people
    /// (AirDrop, Files), so a path is never trusted to be relative.
    public func validate() throws {
        for model in models where !Self.isSafeRelativePath(model.path) {
            throw ScanManifestError.invalidModelPath(model.path)
        }
        if let currentModelPath, !Self.isSafeRelativePath(currentModelPath) {
            throw ScanManifestError.invalidModelPath(currentModelPath)
        }
    }

    static func isSafeRelativePath(_ path: String) -> Bool {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.hasPrefix("~"), !path.contains("\\") else {
            return false
        }
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        return components.allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    private struct SchemaProbe: Decodable {
        let schemaVersion: Int
    }
}

public enum ScanManifestError: Error, Equatable {
    case unsupportedSchemaVersion(Int)
    case invalidModelPath(String)
}

/// How a scan was captured (product plan §4).
public enum CaptureMode: String, Codable, Sendable, CaseIterable {
    case object
    case quickLidar = "quick-lidar"
    case area
    case room
    /// Made from photos the person picked (`PhotoSet`), taken with any camera.
    case photos
}

/// The device a scan was captured on.
public struct CaptureDevice: Codable, Equatable, Sendable {
    /// The hardware model identifier, e.g. `iPhone19,2`.
    public var model: String
    public var systemVersion: String
    public var tier: DeviceTier

    public init(model: String, systemVersion: String, tier: DeviceTier) {
        self.model = model
        self.systemVersion = systemVersion
        self.tier = tier
    }
}

/// A processed model inside the bundle. The measurements are optional: they are filled in when
/// the model is inspected after reconstruction.
public struct ModelEntry: Codable, Equatable, Sendable {
    /// Relative to the bundle root, e.g. `models/on-device.usdz`.
    public var path: String
    public var quality: ModelQuality
    /// The reconstruction pipeline that made it, so a scan can be reprocessed by a newer one.
    public var pipelineVersion: String
    public var createdAt: Date
    public var triangles: Int?
    /// The bounding box in millimetres (x, y, z), in the model's own axes.
    public var dimensionsMillimetres: Dimensions?
    /// The estimated accuracy, ± millimetres.
    public var accuracyMillimetres: Double?
    /// The largest texture side in pixels (e.g. 4096).
    public var textureSize: Int?
    /// Whether the model's size is real. nil: it is (LiDAR, or the units of an imported file).
    public var scale: ModelScale?

    /// The size in millimetres means something: it was measured, or set in the editor.
    public var hasRealSize: Bool { scale != .unknown }

    public init(
        path: String,
        quality: ModelQuality,
        pipelineVersion: String,
        createdAt: Date,
        triangles: Int? = nil,
        dimensionsMillimetres: Dimensions? = nil,
        accuracyMillimetres: Double? = nil,
        textureSize: Int? = nil,
        scale: ModelScale? = nil
    ) {
        self.path = path
        self.quality = quality
        self.pipelineVersion = pipelineVersion
        self.createdAt = createdAt
        self.triangles = triangles
        self.dimensionsMillimetres = dimensionsMillimetres
        self.accuracyMillimetres = accuracyMillimetres
        self.textureSize = textureSize
        self.scale = scale
    }
}

/// Where a model's size comes from, when it is not the sensor's or the file's.
public enum ModelScale: String, Codable, Sendable, CaseIterable {
    /// Photos alone don't say how big a thing is: the model's shape is right, its size is not, and
    /// no millimetres are shown for it until the person sets one real distance.
    case unknown
    /// Set in the editor from a real distance.
    case reference
}

/// A size in millimetres along x, y and z.
public struct Dimensions: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var z: Double

    public init(x: Double, y: Double, z: Double) {
        self.x = x
        self.y = y
        self.z = z
    }
}

/// Where a scan is in its life (the library's badges and actions follow it).
public enum ScanStatus: String, Codable, Sendable, CaseIterable {
    /// The capture is running, or the app died during it (recoverable: the frames are on disk).
    case capturing
    /// The capture ended; only raw data, no model yet.
    case captured
    /// Waiting for or running a reconstruction (on the device or on a Mac).
    case processing
    /// At least one model exists.
    case ready
    /// The last capture or processing failed; see `failure`. Raw data is kept.
    case failed
}

/// What a capture produced.
public struct CaptureStats: Codable, Equatable, Sendable {
    public var frames: Int
    public var passes: Int
    public var durationSeconds: Double?

    public init(frames: Int, passes: Int, durationSeconds: Double? = nil) {
        self.frames = frames
        self.passes = passes
        self.durationSeconds = durationSeconds
    }
}

/// Why something failed: a stable code for the UI's copy, and the system's message for support.
public struct ScanFailure: Codable, Equatable, Sendable {
    /// A stable identifier, e.g. `reconstruction-failed`, `capture-interrupted`.
    public var code: String
    /// The underlying error's description, verbatim (not shown as UI copy).
    public var message: String?
    public var at: Date

    public init(code: String, message: String? = nil, at: Date) {
        self.code = code
        self.message = message
        self.at = at
    }
}

public enum ModelQuality: String, Codable, Sendable, CaseIterable {
    /// Live preview while capturing (Quick LiDAR).
    case preview
    /// Reconstructed on the device.
    case onDevice = "on-device"
    /// Reconstructed on the user's Mac in full detail.
    case max

    /// Higher is better; used to pick the model to show.
    var rank: Int {
        switch self {
        case .preview: 0
        case .onDevice: 1
        case .max: 2
        }
    }
}
