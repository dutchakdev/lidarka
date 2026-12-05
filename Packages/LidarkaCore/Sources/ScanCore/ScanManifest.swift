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
    /// Processed models, newest last. Paths are relative to the bundle root.
    public var models: [ModelEntry]

    public init(
        id: UUID = UUID(),
        name: String,
        createdAt: Date,
        mode: CaptureMode,
        device: CaptureDevice,
        models: [ModelEntry] = []
    ) {
        self.schemaVersion = Self.currentSchemaVersion
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.mode = mode
        self.device = device
        self.models = models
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

/// A processed model inside the bundle.
public struct ModelEntry: Codable, Equatable, Sendable {
    /// Relative to the bundle root, e.g. `models/model.usdz`.
    public var path: String
    public var quality: ModelQuality
    /// The reconstruction pipeline that made it, so a scan can be reprocessed by a newer one.
    public var pipelineVersion: String
    public var createdAt: Date

    public init(path: String, quality: ModelQuality, pipelineVersion: String, createdAt: Date) {
        self.path = path
        self.quality = quality
        self.pipelineVersion = pipelineVersion
        self.createdAt = createdAt
    }
}

public enum ModelQuality: String, Codable, Sendable {
    /// Live preview while capturing (Quick LiDAR).
    case preview
    /// Reconstructed on the device.
    case onDevice = "on-device"
    /// Reconstructed on the user's Mac in full detail.
    case max
}
