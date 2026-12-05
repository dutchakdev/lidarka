import Foundation

/// Where a scan came from when it was not captured on this device: a model file imported from
/// Files (S28) or the built-in demo («Спробуй переглядач»). Captured scans have no origin
/// (`ScanManifest.origin == nil`).
///
/// Added within schema 1: older builds ignore the key. The kind is an open set of strings, so a
/// kind added by a newer build still decodes here instead of making the whole manifest unreadable.
public struct ScanOrigin: Codable, Equatable, Sendable {
    public struct Kind: RawRepresentable, Codable, Hashable, Sendable {
        public let rawValue: String

        public init(rawValue: String) {
            self.rawValue = rawValue
        }

        public init(from decoder: any Decoder) throws {
            rawValue = try decoder.singleValueContainer().decode(String.self)
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            try container.encode(rawValue)
        }

        /// A model file opened from Files, «Відкрити в…» or the document picker.
        public static let imported = Kind(rawValue: "imported")
        /// The procedural demo model of the empty library.
        public static let demo = Kind(rawValue: "demo")
    }

    public var kind: Kind
    /// The file the user picked, as they saw it (`chair_oak.zip`); nil for the demo.
    public var fileName: String?
    /// The format it was read as: an `ExportFormat` raw value (`usdz`, `obj`, `glb`, `ply`, `stl`).
    public var format: String?
    /// The imported file's size in bytes.
    public var fileBytes: Int64?

    public init(kind: Kind, fileName: String? = nil, format: String? = nil, fileBytes: Int64? = nil) {
        self.kind = kind
        self.fileName = fileName
        self.format = format
        self.fileBytes = fileBytes
    }

    public static func imported(fileName: String, format: String, fileBytes: Int64? = nil) -> ScanOrigin {
        ScanOrigin(kind: .imported, fileName: fileName, format: format, fileBytes: fileBytes)
    }

    public static let demo = ScanOrigin(kind: .demo)
}
