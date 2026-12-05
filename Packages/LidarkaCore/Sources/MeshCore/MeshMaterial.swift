import Foundation

/// A mesh's material: what the scans need, a name and a base-colour (albedo) texture. Writers that
/// carry materials (OBJ+MTL, GLB) export it as a diffuse, non-metallic, fully rough surface.
public struct MeshMaterial: Equatable, Sendable {
    public var name: String
    public var baseColorTexture: MeshTexture?

    public init(name: String = "material", baseColorTexture: MeshTexture? = nil) {
        self.name = name
        self.baseColorTexture = baseColorTexture
    }
}

/// An encoded image (PNG or JPEG bytes, written to files as-is) and its pixel size. MeshCore never
/// decodes or resizes pixels: the Apple layer does that (see `ExportOptions.textureSize`).
public struct MeshTexture: Equatable, Sendable {
    public enum Format: String, CaseIterable, Sendable {
        case png, jpeg

        public var fileExtension: String {
            switch self {
            case .png: "png"
            case .jpeg: "jpg"
            }
        }

        public var mimeType: String {
            switch self {
            case .png: "image/png"
            case .jpeg: "image/jpeg"
            }
        }
    }

    public let data: Data
    public let format: Format
    public let pixelWidth: Int
    public let pixelHeight: Int

    /// Checks that `data` starts with the format's signature and the size is positive.
    public init(data: Data, format: Format, pixelWidth: Int, pixelHeight: Int) throws {
        guard Self.detectFormat(data) == format else { throw TextureError.signatureMismatch(format) }
        guard pixelWidth > 0, pixelHeight > 0 else {
            throw TextureError.invalidPixelSize(width: pixelWidth, height: pixelHeight)
        }
        self.data = data
        self.format = format
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
    }

    /// Detects the format and reads the pixel size from the PNG IHDR or the JPEG SOF segment.
    public init(encoded data: Data) throws {
        let bytes = [UInt8](data)
        switch Self.detectFormat(data) {
        case .png:
            // Signature (8), IHDR length (4), "IHDR" (4), width (4), height (4).
            guard bytes.count >= 24, bytes[12..<16].elementsEqual("IHDR".utf8) else {
                throw TextureError.unrecognizedImage
            }
            try self.init(
                data: data, format: .png,
                pixelWidth: Int(Self.bigEndian32(bytes, 16)), pixelHeight: Int(Self.bigEndian32(bytes, 20)))
        case .jpeg:
            guard let (width, height) = Self.jpegSize(bytes) else { throw TextureError.unrecognizedImage }
            try self.init(data: data, format: .jpeg, pixelWidth: width, pixelHeight: height)
        case nil:
            throw TextureError.unrecognizedImage
        }
    }

    public var maxPixelSide: Int { Swift.max(pixelWidth, pixelHeight) }

    static func detectFormat(_ data: Data) -> Format? {
        if data.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) { return .png }
        if data.starts(with: [0xFF, 0xD8, 0xFF]) { return .jpeg }
        return nil
    }

    private static func bigEndian32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        bytes[offset..<offset + 4].reduce(0) { $0 << 8 | UInt32($1) }
    }

    private static func bigEndian16(_ bytes: [UInt8], _ offset: Int) -> Int {
        Int(bytes[offset]) << 8 | Int(bytes[offset + 1])
    }

    /// Walks the JPEG segments up to the first start-of-frame (SOF0…SOF15 except DHT, JPG, DAC).
    private static func jpegSize(_ bytes: [UInt8]) -> (Int, Int)? {
        var offset = 2
        while offset + 4 <= bytes.count {
            guard bytes[offset] == 0xFF else { return nil }
            let marker = bytes[offset + 1]
            if marker == 0xFF { offset += 1; continue }  // fill byte
            if marker == 0x01 || (0xD0...0xD8).contains(marker) { offset += 2; continue }  // no length
            if marker == 0xD9 || marker == 0xDA { return nil }  // end of image / scan before a frame
            let length = bigEndian16(bytes, offset + 2)
            if (0xC0...0xCF).contains(marker), ![0xC4, 0xC8, 0xCC].contains(marker) {
                guard offset + 9 <= bytes.count else { return nil }
                return (bigEndian16(bytes, offset + 7), bigEndian16(bytes, offset + 5))
            }
            offset += 2 + length
        }
        return nil
    }
}

public enum TextureError: Error, Equatable {
    case unrecognizedImage
    case signatureMismatch(MeshTexture.Format)
    case invalidPixelSize(width: Int, height: Int)
}
