import Foundation

/// Reads ZIP archives: OBJ with its MTL and textures as shared from Files, Finder or Windows, and
/// our own `ZipArchive.stored` output. Stored and deflate entries; the central directory is the
/// source of truth (local headers with data descriptors, flag bit 3, carry no sizes).
///
/// Not read: ZIP64, multi-disk archives, encryption, methods other than stored and deflate (each
/// throws `ModelReadError.unsupported`). Names are decoded as UTF-8 (the flag bit 11 encoding,
/// and what macOS writes without the flag); legacy CP437 names with non-ASCII bytes come out with
/// replacement characters.
public enum ZipReader {
    public struct Entry: Equatable, Sendable {
        /// As stored, `/`-separated.
        public var path: String
        /// 0 stored, 8 deflate.
        public var method: UInt16
        public var compressedSize: Int
        public var uncompressedSize: Int
        public var crc32: UInt32
        public var localHeaderOffset: Int
        /// The general-purpose flags (bit 0: encrypted, bit 3: data descriptor, bit 11: UTF-8).
        public var flags: UInt16

        public var isDirectory: Bool { path.hasSuffix("/") }
        public var isEncrypted: Bool { flags & 1 != 0 }

        public init(
            path: String, method: UInt16, compressedSize: Int, uncompressedSize: Int, crc32: UInt32,
            localHeaderOffset: Int, flags: UInt16 = 0
        ) {
            self.path = path
            self.method = method
            self.compressedSize = compressedSize
            self.uncompressedSize = uncompressedSize
            self.crc32 = crc32
            self.localHeaderOffset = localHeaderOffset
            self.flags = flags
        }
    }

    static let endOfCentralDirectorySignature: UInt32 = 0x0605_4B50
    static let zip64LocatorSignature: UInt32 = 0x0706_4B50
    static let centralHeaderSignature: UInt32 = 0x0201_4B50
    static let localHeaderSignature: UInt32 = 0x0403_4B50

    /// Reads the central directory (End of Central Directory record searched from the end;
    /// ZIP64 → `.unsupported("zip64")`).
    public static func entries(in data: Data) throws -> [Entry] {
        try data.withUnsafeBytes { raw in
            let bytes = ByteView(raw)
            guard bytes.count >= 22 else { throw ModelReadError.unrecognizedFormat }
            // The record is 22 bytes plus a comment of up to 65 535; take the last one whose
            // comment fits the file.
            var found: Int?
            var offset = bytes.count - 22
            let lowest = max(0, bytes.count - 22 - 0xFFFF)
            while offset >= lowest {
                if bytes.le32(offset) == endOfCentralDirectorySignature,
                   offset + 22 + Int(bytes.le16(offset + 20)) <= bytes.count {
                    found = offset
                    break
                }
                offset -= 1
            }
            guard let eocd = found else { throw ModelReadError.unrecognizedFormat }
            if eocd >= 20, bytes.le32(eocd - 20) == zip64LocatorSignature {
                throw ModelReadError.unsupported("zip64")
            }
            guard bytes.le16(eocd + 4) == 0, bytes.le16(eocd + 6) == 0 else {
                throw ModelReadError.unsupported("zip-multi-disk")
            }
            let count = Int(bytes.le16(eocd + 10))
            let directorySize = bytes.le32(eocd + 12)
            let directoryOffset = bytes.le32(eocd + 16)
            if count == 0xFFFF || directorySize == 0xFFFF_FFFF || directoryOffset == 0xFFFF_FFFF {
                throw ModelReadError.unsupported("zip64")
            }
            guard bytes.has(Int(directoryOffset), Int(directorySize)) else {
                throw ModelReadError.malformed("zip central directory out of bounds")
            }
            let end = Int(directoryOffset) + Int(directorySize)
            var entries: [Entry] = []
            entries.reserveCapacity(count)
            var position = Int(directoryOffset)
            for _ in 0..<count {
                guard position + 46 <= end, bytes.le32(position) == centralHeaderSignature else {
                    throw ModelReadError.malformed("zip central header")
                }
                let nameLength = Int(bytes.le16(position + 28))
                let extraLength = Int(bytes.le16(position + 30))
                let commentLength = Int(bytes.le16(position + 32))
                guard position + 46 + nameLength + extraLength + commentLength <= end else {
                    throw ModelReadError.malformed("zip central header")
                }
                let compressed = bytes.le32(position + 20)
                let uncompressed = bytes.le32(position + 24)
                let localOffset = bytes.le32(position + 42)
                if compressed == 0xFFFF_FFFF || uncompressed == 0xFFFF_FFFF || localOffset == 0xFFFF_FFFF {
                    throw ModelReadError.unsupported("zip64")
                }
                let name = try bytes.bytes(position + 46, nameLength)
                entries.append(Entry(
                    path: String(decoding: name, as: UTF8.self),
                    method: bytes.le16(position + 10),
                    compressedSize: Int(compressed),
                    uncompressedSize: Int(uncompressed),
                    crc32: bytes.le32(position + 16),
                    localHeaderOffset: Int(localOffset),
                    flags: bytes.le16(position + 8)))
                position += 46 + nameLength + extraLength + commentLength
            }
            return entries
        }
    }

    /// The entry's bytes: stored or deflate (via `Inflate`), CRC-32 checked. Other methods →
    /// `.unsupported("zip-method-<n>")`. Encrypted → `.unsupported("zip-encrypted")`.
    public static func contents(of entry: Entry, in data: Data) throws -> Data {
        guard !entry.isEncrypted else { throw ModelReadError.unsupported("zip-encrypted") }
        guard entry.method == 0 || entry.method == 8 else {
            throw ModelReadError.unsupported("zip-method-\(entry.method)")
        }
        let payload: [UInt8] = try data.withUnsafeBytes { raw in
            let bytes = ByteView(raw)
            let local = entry.localHeaderOffset
            guard bytes.has(local, 30), bytes.le32(local) == localHeaderSignature else {
                throw ModelReadError.malformed("zip local header")
            }
            let start = local + 30 + Int(bytes.le16(local + 26)) + Int(bytes.le16(local + 28))
            guard bytes.has(start, entry.compressedSize) else {
                throw ModelReadError.malformed("zip entry out of bounds")
            }
            return try bytes.bytes(start, entry.compressedSize)
        }
        let contents: [UInt8]
        if entry.method == 0 {
            guard entry.compressedSize == entry.uncompressedSize else {
                throw ModelReadError.malformed("zip stored sizes differ")
            }
            contents = payload
        } else {
            contents = try Inflate.decompress(bytes: payload, expectedSize: entry.uncompressedSize)
        }
        let result = Data(contents)
        guard CRC32.checksum(result) == entry.crc32 else { throw ModelReadError.malformed("zip crc mismatch") }
        return result
    }

    /// A path safe to recreate under a folder: no absolute paths, no `..`, no backslashes, no
    /// empty components; nil when unsafe. A leading `./` and a directory's trailing `/` are
    /// stripped.
    public static func safeRelativePath(_ path: String) -> String? {
        var path = Substring(path)
        while path.hasPrefix("./") { path = path.dropFirst(2) }
        if path.hasSuffix("/") { path = path.dropLast() }
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\\"), !path.contains("\0") else { return nil }
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        guard components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { return nil }
        // A Windows drive ("C:") is absolute too.
        if let first = components.first, first.count == 2, first.last == ":" { return nil }
        return String(path)
    }
}
