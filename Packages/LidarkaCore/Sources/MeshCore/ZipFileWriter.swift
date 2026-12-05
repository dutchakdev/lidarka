import Foundation

/// Writes a ZIP of stored entries straight from files to a file, a chunk at a time: the raw-data
/// export (S20 «Сирі дані») zips hundreds of megabytes of frames that must never sit in memory
/// at once. Same layout as `ZipArchive.stored` (DOS epoch dates, UTF-8 flag for non-ASCII names,
/// no ZIP64): each local header is written first with zero CRC and sizes, the file is copied
/// while its CRC-32 is computed, then the header is patched in place.
public enum ZipFileWriter {
    public struct Entry: Equatable, Sendable {
        /// The name inside the archive (`images/0001.heic`).
        public var name: String
        public var source: URL

        public init(name: String, source: URL) {
            self.name = name
            self.source = source
        }
    }

    static let chunkSize = 1 << 20

    /// Writes `entries` to `destination` (replaced if it exists). `progress` gets the fraction of
    /// source bytes copied so far. Throws `ExportError.fileTooLarge` past 4 GiB or 65 535 entries;
    /// the partial file is removed on any error. Returns the archive's size in bytes.
    @discardableResult
    public static func write(
        _ entries: [Entry], to destination: URL, fileManager: FileManager = .default,
        progress: ((Double) -> Void)? = nil
    ) throws -> Int {
        guard entries.count <= Int(UInt16.max) else { throw ExportError.fileTooLarge }
        if fileManager.fileExists(atPath: destination.path) { try fileManager.removeItem(at: destination) }
        guard fileManager.createFile(atPath: destination.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        do {
            let size = try writeArchive(entries, to: destination, fileManager: fileManager, progress: progress)
            return size
        } catch {
            try? fileManager.removeItem(at: destination)
            throw error
        }
    }

    private static func writeArchive(
        _ entries: [Entry], to destination: URL, fileManager: FileManager, progress: ((Double) -> Void)?
    ) throws -> Int {
        let limit = UInt64(UInt32.max) - 1
        let totalSource = entries.reduce(Int64(0)) { total, entry in
            // The size alone, through a resource value: `attributesOfItem` also reads timestamps, a
            // required-reason API for the privacy manifest (App/PrivacyInfo.xcprivacy).
            total + Int64((try? entry.source.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        }
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }

        var central = ByteWriter()
        var copied: Int64 = 0
        for entry in entries {
            let name = Array(entry.name.utf8)
            let flags = entry.name.unicodeScalars.allSatisfy(\.isASCII) ? 0 : ZipArchive.utf8Flag
            let offset = try output.offset()
            guard offset <= limit else { throw ExportError.fileTooLarge }

            var header = ByteWriter(capacity: 30 + name.count)
            header.append(littleEndian: ZipArchive.localHeaderSignature)
            header.append(littleEndian: ZipArchive.version)
            header.append(littleEndian: flags)
            header.append(littleEndian: UInt16(0))  // stored
            header.append(littleEndian: UInt16(0))  // time
            header.append(littleEndian: ZipArchive.dosDate)
            header.append(littleEndian: UInt32(0))  // CRC, patched below
            header.append(littleEndian: UInt32(0))  // compressed size, patched
            header.append(littleEndian: UInt32(0))  // uncompressed size, patched
            header.append(littleEndian: UInt16(name.count))
            header.append(littleEndian: UInt16(0))
            header.append(name)
            try output.write(contentsOf: header.data)

            let input = try FileHandle(forReadingFrom: entry.source)
            var crc: UInt32 = 0xFFFF_FFFF
            var size: UInt64 = 0
            do {
                while let chunk = try input.read(upToCount: chunkSize), !chunk.isEmpty {
                    crc = CRC32.update(crc, chunk)
                    size += UInt64(chunk.count)
                    guard size <= limit else { throw ExportError.fileTooLarge }
                    try output.write(contentsOf: chunk)
                    copied += Int64(chunk.count)
                    if totalSource > 0 { progress?(Double(copied) / Double(totalSource)) }
                }
                try input.close()
            } catch {
                try? input.close()
                throw error
            }
            crc ^= 0xFFFF_FFFF

            var patch = ByteWriter(capacity: 12)
            patch.append(littleEndian: crc)
            patch.append(littleEndian: UInt32(size))
            patch.append(littleEndian: UInt32(size))
            let end = try output.offset()
            try output.seek(toOffset: offset + 14)
            try output.write(contentsOf: patch.data)
            try output.seek(toOffset: end)

            central.append(littleEndian: ZipArchive.centralHeaderSignature)
            central.append(littleEndian: ZipArchive.version)
            central.append(littleEndian: ZipArchive.version)
            central.append(littleEndian: flags)
            central.append(littleEndian: UInt16(0))
            central.append(littleEndian: UInt16(0))
            central.append(littleEndian: ZipArchive.dosDate)
            central.append(littleEndian: crc)
            central.append(littleEndian: UInt32(size))
            central.append(littleEndian: UInt32(size))
            central.append(littleEndian: UInt16(name.count))
            central.append(littleEndian: UInt16(0))
            central.append(littleEndian: UInt16(0))
            central.append(littleEndian: UInt16(0))
            central.append(littleEndian: UInt16(0))
            central.append(littleEndian: UInt32(0))
            central.append(littleEndian: UInt32(offset))
            central.append(name)
        }

        let centralOffset = try output.offset()
        guard centralOffset + UInt64(central.count) + 22 <= limit else { throw ExportError.fileTooLarge }
        var end = ByteWriter(capacity: central.count + 22)
        end.append(central.bytes)
        end.append(littleEndian: ZipArchive.endOfCentralDirectorySignature)
        end.append(littleEndian: UInt16(0))
        end.append(littleEndian: UInt16(0))
        end.append(littleEndian: UInt16(entries.count))
        end.append(littleEndian: UInt16(entries.count))
        end.append(littleEndian: UInt32(central.count))
        end.append(littleEndian: UInt32(centralOffset))
        end.append(littleEndian: UInt16(0))
        try output.write(contentsOf: end.data)
        progress?(1)
        return Int(try output.offset())
    }
}

extension CRC32 {
    /// Continues a running CRC-32 (start with 0xFFFFFFFF, finish with `^ 0xFFFFFFFF`).
    static func update(_ crc: UInt32, _ data: Data) -> UInt32 {
        var crc = crc
        data.withUnsafeBytes { buffer in
            for byte in buffer {
                crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
            }
        }
        return crc
    }
}
