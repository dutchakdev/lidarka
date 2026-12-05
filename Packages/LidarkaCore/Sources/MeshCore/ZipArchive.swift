import Foundation

/// Writes a ZIP archive of stored (uncompressed) entries with CRC-32: the container of 3MF, and a
/// way to hand a multi-file export (OBJ + MTL + texture) over as one file.
///
/// Deterministic: entries keep the given order and every timestamp is 1980-01-01 00:00 (the DOS
/// epoch). Names are bare relative paths with `/` separators; non-ASCII names set the UTF-8 flag.
/// No ZIP64: an entry or the whole archive past 4 GiB throws `ExportError.fileTooLarge`.
///
/// `alignment` > 1 starts every entry's data at a multiple of it (USDZ requires 64): the local
/// header gets a padding extra field (ID 0x1986, zeros), as OpenUSD's own zip writer does. The
/// central directory carries no extra field. With the default 1 nothing is padded.
public enum ZipArchive {
    static let localHeaderSignature: UInt32 = 0x0403_4B50
    static let centralHeaderSignature: UInt32 = 0x0201_4B50
    static let endOfCentralDirectorySignature: UInt32 = 0x0605_4B50
    static let version: UInt16 = 20  // 2.0: the UTF-8 flag and folders
    static let utf8Flag: UInt16 = 1 << 11
    static let dosDate: UInt16 = (0 << 9) | (1 << 5) | 1  // 1980-01-01
    /// The header ID of the alignment padding extra field (OpenUSD's `UsdZipFileWriter` uses it).
    static let paddingExtraFieldID: UInt16 = 0x1986

    /// `alignment` must be in 1...4096 (the padding must fit an extra field).
    public static func stored(_ entries: [ExportFile], alignment: Int = 1) throws -> Data {
        precondition((1...4096).contains(alignment), "ZIP data alignment must be 1...4096, not \(alignment)")
        guard entries.count <= Int(UInt16.max) else { throw ExportError.fileTooLarge }
        let limit = Int(UInt32.max) - 1  // 0xFFFFFFFF means "see ZIP64"
        var archive = ByteWriter(capacity: entries.reduce(22) { $0 + $1.data.count + 2 * $1.name.utf8.count + 76 })
        var central = ByteWriter()

        for entry in entries {
            let name = Array(entry.name.utf8)
            let flags = entry.name.unicodeScalars.allSatisfy(\.isASCII) ? 0 : utf8Flag
            let crc = CRC32.checksum(entry.data)
            let offset = archive.count
            guard entry.data.count <= limit, offset <= limit else { throw ExportError.fileTooLarge }
            let size = UInt32(entry.data.count)
            let padding = paddingLength(dataOffset: offset + 30 + name.count, alignment: alignment)

            archive.append(littleEndian: localHeaderSignature)
            archive.append(littleEndian: version)
            archive.append(littleEndian: flags)
            archive.append(littleEndian: UInt16(0))  // stored
            archive.append(littleEndian: UInt16(0))  // time 00:00:00
            archive.append(littleEndian: dosDate)
            archive.append(littleEndian: crc)
            archive.append(littleEndian: size)  // compressed
            archive.append(littleEndian: size)  // uncompressed
            archive.append(littleEndian: UInt16(name.count))
            archive.append(littleEndian: UInt16(padding))  // extra field
            archive.append(name)
            if padding > 0 {
                archive.append(littleEndian: paddingExtraFieldID)
                archive.append(littleEndian: UInt16(padding - 4))
                archive.append([UInt8](repeating: 0, count: padding - 4))
            }
            archive.append(entry.data)

            central.append(littleEndian: centralHeaderSignature)
            central.append(littleEndian: version)  // made by: MS-DOS host, 2.0
            central.append(littleEndian: version)  // needed to extract
            central.append(littleEndian: flags)
            central.append(littleEndian: UInt16(0))
            central.append(littleEndian: UInt16(0))
            central.append(littleEndian: dosDate)
            central.append(littleEndian: crc)
            central.append(littleEndian: size)
            central.append(littleEndian: size)
            central.append(littleEndian: UInt16(name.count))
            central.append(littleEndian: UInt16(0))  // extra field
            central.append(littleEndian: UInt16(0))  // comment
            central.append(littleEndian: UInt16(0))  // disk number
            central.append(littleEndian: UInt16(0))  // internal attributes
            central.append(littleEndian: UInt32(0))  // external attributes
            central.append(littleEndian: UInt32(offset))
            central.append(name)
        }

        let centralOffset = archive.count
        guard centralOffset <= limit, centralOffset + central.count + 22 <= limit else {
            throw ExportError.fileTooLarge
        }
        archive.append(central.bytes)
        archive.append(littleEndian: endOfCentralDirectorySignature)
        archive.append(littleEndian: UInt16(0))  // this disk
        archive.append(littleEndian: UInt16(0))  // disk with the central directory
        archive.append(littleEndian: UInt16(entries.count))
        archive.append(littleEndian: UInt16(entries.count))
        archive.append(littleEndian: UInt32(central.count))
        archive.append(littleEndian: UInt32(centralOffset))
        archive.append(littleEndian: UInt16(0))  // comment
        return archive.data
    }

    /// The extra-field bytes that move data starting at `dataOffset` to a multiple of `alignment`:
    /// 0 when it is already aligned, else at least 4 (an extra field needs its 4-byte header).
    static func paddingLength(dataOffset: Int, alignment: Int) -> Int {
        guard alignment > 1 else { return 0 }
        let remainder = dataOffset % alignment
        guard remainder != 0 else { return 0 }
        var padding = alignment - remainder
        while padding < 4 { padding += alignment }
        return padding
    }
}

/// CRC-32 (IEEE 802.3, reflected polynomial 0xEDB88320), as ZIP and PNG use it.
public enum CRC32 {
    public static func checksum(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        data.withUnsafeBytes { buffer in
            for byte in buffer {
                crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
            }
        }
        return crc ^ 0xFFFF_FFFF
    }

    static let table: [UInt32] = (0..<256).map { index in
        (0..<8).reduce(UInt32(index)) { crc, _ in crc & 1 == 1 ? 0xEDB8_8320 ^ (crc >> 1) : crc >> 1 }
    }
}
