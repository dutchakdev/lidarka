import Foundation

/// Reads what is inside a USDZ without RealityKit: a USDZ is an uncompressed zip archive, so its
/// central directory lists the layers and textures, and each texture's header gives its size.
/// The lab uses it for Q4 (how many textures, at what resolution, how big).
enum USDZInspector {
    struct Entry: Equatable, Sendable {
        var name: String
        /// 0: stored (every USDZ entry must be), 8: deflated.
        var method: Int
        var compressedSize: Int64
        var uncompressedSize: Int64
        /// Where the entry's data starts in the archive.
        var dataOffset: Int
    }

    struct Contents: Equatable, Sendable {
        var entries: [Entry]
        var textures: [TextureInfo]
        /// `.usd`, `.usdc`, `.usda` entries.
        var layers: [String]
    }

    enum InspectionError: Error, Equatable {
        case notAZip
        case truncated
        case zip64Unsupported
    }

    static let textureExtensions: Set<String> = ["png", "jpg", "jpeg", "exr", "heic", "ktx", "ktx2", "avif"]
    static let layerExtensions: Set<String> = ["usd", "usdc", "usda"]

    static func inspect(_ data: Data) throws -> Contents {
        let entries = try self.entries(in: data)
        var textures: [TextureInfo] = []
        var layers: [String] = []
        for entry in entries {
            let ext = (entry.name as NSString).pathExtension.lowercased()
            if layerExtensions.contains(ext) { layers.append(entry.name) }
            guard textureExtensions.contains(ext) else { continue }
            var info = TextureInfo(name: entry.name, format: ext, bytes: entry.uncompressedSize)
            if entry.method == 0 {
                let end = min(data.count, entry.dataOffset + Int(min(entry.compressedSize, 1 << 20)))
                if entry.dataOffset < end, let size = TextureHeader.size(of: data.slice(entry.dataOffset, end)) {
                    info.width = size.width
                    info.height = size.height
                }
            }
            textures.append(info)
        }
        return Contents(entries: entries, textures: textures, layers: layers)
    }

    /// The archive's entries, from its central directory.
    static func entries(in data: Data) throws -> [Entry] {
        let eocd = try endOfCentralDirectory(in: data)
        let count = Int(try data.uint16(at: eocd + 10))
        let directoryOffset = try data.uint32(at: eocd + 16)
        guard count != 0xFFFF, directoryOffset != 0xFFFF_FFFF else { throw InspectionError.zip64Unsupported }

        var entries: [Entry] = []
        var cursor = Int(directoryOffset)
        for _ in 0..<count {
            guard try data.uint32(at: cursor) == 0x0201_4B50 else { throw InspectionError.notAZip }
            let method = Int(try data.uint16(at: cursor + 10))
            let compressed = try data.uint32(at: cursor + 20)
            let uncompressed = try data.uint32(at: cursor + 24)
            let nameLength = Int(try data.uint16(at: cursor + 28))
            let extraLength = Int(try data.uint16(at: cursor + 30))
            let commentLength = Int(try data.uint16(at: cursor + 32))
            let localOffset = try data.uint32(at: cursor + 42)
            guard compressed != 0xFFFF_FFFF, uncompressed != 0xFFFF_FFFF, localOffset != 0xFFFF_FFFF else {
                throw InspectionError.zip64Unsupported
            }
            guard cursor + 46 + nameLength <= data.count else { throw InspectionError.truncated }
            let name = String(decoding: data.slice(cursor + 46, cursor + 46 + nameLength), as: UTF8.self)

            let local = Int(localOffset)
            guard try data.uint32(at: local) == 0x0403_4B50 else { throw InspectionError.notAZip }
            let localName = Int(try data.uint16(at: local + 26))
            let localExtra = Int(try data.uint16(at: local + 28))
            entries.append(Entry(
                name: name, method: method, compressedSize: Int64(compressed),
                uncompressedSize: Int64(uncompressed), dataOffset: local + 30 + localName + localExtra))
            cursor += 46 + nameLength + extraLength + commentLength
        }
        return entries
    }

    /// The end-of-central-directory record: the last 22 bytes, or earlier by a comment's length.
    private static func endOfCentralDirectory(in data: Data) throws -> Int {
        guard data.count >= 22 else { throw InspectionError.notAZip }
        let lowest = max(0, data.count - 22 - 0xFFFF)
        var offset = data.count - 22
        while offset >= lowest {
            if try data.uint32(at: offset) == 0x0605_4B50 { return offset }
            offset -= 1
        }
        throw InspectionError.notAZip
    }
}

/// Pixel sizes from image headers: PNG (IHDR) and JPEG (the first SOF marker).
enum TextureHeader {
    struct PixelSize: Equatable, Sendable {
        var width: Int
        var height: Int
    }

    static func size(of data: Data) -> PixelSize? {
        pngSize(data) ?? jpegSize(data)
    }

    static func pngSize(_ data: Data) -> PixelSize? {
        let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        guard data.count >= 24, Array(data.slice(0, 8)) == signature,
              let width = try? data.uint32BE(at: 16), let height = try? data.uint32BE(at: 20)
        else { return nil }
        return PixelSize(width: Int(width), height: Int(height))
    }

    static func jpegSize(_ data: Data) -> PixelSize? {
        guard data.count >= 4, data.byte(at: 0) == 0xFF, data.byte(at: 1) == 0xD8 else { return nil }
        // Start-of-frame markers; C4 (DHT), C8 (JPG) and CC (DAC) share the range but are not frames.
        let frames: Set<UInt8> = [0xC0, 0xC1, 0xC2, 0xC3, 0xC5, 0xC6, 0xC7, 0xC9, 0xCA, 0xCB, 0xCD, 0xCE, 0xCF]
        var offset = 2
        while offset + 4 <= data.count {
            guard data.byte(at: offset) == 0xFF else { return nil }
            let marker = data.byte(at: offset + 1)
            if marker == 0xFF { offset += 1; continue }
            if marker == 0x01 || (0xD0...0xD7).contains(marker) { offset += 2; continue }
            guard let length = try? data.uint16BE(at: offset + 2), length >= 2 else { return nil }
            if frames.contains(marker) {
                guard let height = try? data.uint16BE(at: offset + 5),
                      let width = try? data.uint16BE(at: offset + 7)
                else { return nil }
                return PixelSize(width: Int(width), height: Int(height))
            }
            offset += 2 + Int(length)
        }
        return nil
    }
}

// MARK: - Bounds-checked reads (offsets are from the start of the data, slices included)

extension Data {
    fileprivate func byte(at offset: Int) -> UInt8 {
        self[startIndex + offset]
    }

    fileprivate func slice(_ from: Int, _ to: Int) -> Data {
        self[(startIndex + from)..<(startIndex + to)]
    }

    fileprivate func checked(_ offset: Int, _ length: Int) throws {
        guard offset >= 0, offset + length <= count else { throw USDZInspector.InspectionError.truncated }
    }

    fileprivate func uint16(at offset: Int) throws -> UInt16 {
        try checked(offset, 2)
        return UInt16(byte(at: offset)) | UInt16(byte(at: offset + 1)) << 8
    }

    fileprivate func uint32(at offset: Int) throws -> UInt32 {
        try checked(offset, 4)
        return (0..<4).reduce(UInt32(0)) { $0 | UInt32(byte(at: offset + $1)) << (8 * UInt32($1)) }
    }

    fileprivate func uint16BE(at offset: Int) throws -> UInt16 {
        try checked(offset, 2)
        return UInt16(byte(at: offset)) << 8 | UInt16(byte(at: offset + 1))
    }

    fileprivate func uint32BE(at offset: Int) throws -> UInt32 {
        try checked(offset, 4)
        return (0..<4).reduce(UInt32(0)) { $0 << 8 | UInt32(byte(at: offset + $1)) }
    }
}
