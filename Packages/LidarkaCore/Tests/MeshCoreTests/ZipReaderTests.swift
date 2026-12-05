import Foundation
import Testing
@testable import MeshCore

@Suite("ZIP reader")
struct ZipReaderTests {
    /// Made by python3's zipfile on a non-seekable stream, so every entry has a data descriptor
    /// (flag bit 3): `chair/` (directory), `chair/chair.obj` (deflate), `chair/текстура.txt`
    /// (deflate, UTF-8 name, flag bit 11), `chair/notes.txt` (stored).
    static let pythonZip = "UEsDBBQACAAAAAAAIQAAAAAAAAAAAAAAAAAGAAAAY2hhaXIvUEsHCAAAAAAAAAAAAAAAAFBLAwQUAAgACACokoVdAAAAAAAAAAAAAAAADwAAAGNoYWlyL2NoYWlyLm9iastXSM5IzCziKlMwAEEgbQilDUAsrjQgaaRgPCo/Kk9TeQBQSwcIcdpQ9SIAAACIAgAAUEsDBBQACAgIAKiShV0AAAAAAAAAAAAAAAAaAAAAY2hhaXIv0YLQtdC60YHRgtGD0YDQsC50eHS7sOVi84WNF8giAVBLBwj3BpqyCwAAADwAAABQSwMEFAAIAAAAqJKFXQAAAAAAAAAAAAAAAA8AAABjaGFpci9ub3Rlcy50eHRzdG9yZWQgZW50cnlQSwcIxqkelQwAAAAMAAAAUEsBAhQDFAAIAAAAAAAhAAAAAAAAAAAAAAAAAAYAAAAAAAAAAAAAAIABAAAAAGNoYWlyL1BLAQIUAxQACAAIAKiShV1x2lD1IgAAAIgCAAAPAAAAAAAAAAAAAACAATQAAABjaGFpci9jaGFpci5vYmpQSwECFAMUAAgICACokoVd9waasgsAAAA8AAAAGgAAAAAAAAAAAAAAgAGTAAAAY2hhaXIv0YLQtdC60YHRgtGD0YDQsC50eHRQSwECFAMUAAgAAACokoVdxqkelQwAAAAMAAAADwAAAAAAAAAAAAAAgAHmAAAAY2hhaXIvbm90ZXMudHh0UEsFBgAAAAAEAAQA9gAAAC8BAAAAAA=="

    static func python() throws -> Data {
        try #require(Data(base64Encoded: pythonZip))
    }

    @Test func readsDeflateEntriesWithDataDescriptors() throws {
        let zip = try Self.python()
        let entries = try ZipReader.entries(in: zip)
        #expect(entries.map(\.path) == ["chair/", "chair/chair.obj", "chair/текстура.txt", "chair/notes.txt"])
        #expect(entries.map(\.method) == [0, 8, 8, 0])
        #expect(entries.allSatisfy { $0.flags & 0x8 != 0 })
        #expect(entries[2].flags & 0x800 != 0)
        #expect(entries[0].isDirectory && !entries[1].isDirectory)

        let obj = Data(("o chair\n" + String(repeating: "v 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 3\n", count: 20)).utf8)
        #expect(try ZipReader.contents(of: entries[1], in: zip) == obj)
        #expect(try ZipReader.contents(of: entries[2], in: zip) == Data(String(repeating: "дуб", count: 10).utf8))
        #expect(try ZipReader.contents(of: entries[3], in: zip) == Data("stored entry".utf8))
        #expect(try ZipReader.contents(of: entries[0], in: zip) == Data())
    }

    @Test func readsOurStoredArchives() throws {
        let files = OBJWriter.files(for: try Fixtures.cube(), baseName: "Керамічна ваза")
        let archive = try ZipArchive.stored(files)
        let entries = try ZipReader.entries(in: archive)
        #expect(entries.map(\.path) == files.map(\.name))
        for (entry, file) in zip(entries, files) {
            #expect(entry.method == 0 && entry.uncompressedSize == file.data.count)
            #expect(try ZipReader.contents(of: entry, in: archive) == file.data)
        }
        // A 3MF is a ZIP too.
        let threeMF = try ThreeMFWriter.archive(try Fixtures.cube(textured: false), unit: .millimeters, title: "cube")
        #expect(try ZipReader.entries(in: threeMF).map(\.path).contains("3D/3dmodel.model"))
    }

    @Test func toleratesAnArchiveComment() throws {
        var zip = try ZipArchive.stored([ExportFile(name: "a.txt", data: Data("abc".utf8))])
        let comment = Data("made by hand".utf8)
        zip[zip.count - 2] = UInt8(comment.count)
        zip.append(comment)
        let entries = try ZipReader.entries(in: zip)
        #expect(try ZipReader.contents(of: #require(entries.first), in: zip) == Data("abc".utf8))
    }

    /// Patches a field of the first central directory entry of a stored archive.
    static func patchedCentralEntry(offset field: Int, bytes: [UInt8]) throws -> Data {
        var zip = try ZipArchive.stored([ExportFile(name: "a.txt", data: Data("abc".utf8))])
        let central = Int(zip.uint32(at: zip.count - 22 + 16))
        for (index, byte) in bytes.enumerated() { zip[central + field + index] = byte }
        return zip
    }

    @Test func refusesEncryptionOtherMethodsAndBadChecksums() throws {
        let encrypted = try Self.patchedCentralEntry(offset: 8, bytes: [0x01, 0x00])
        #expect(throws: ModelReadError.unsupported("zip-encrypted")) {
            try ZipReader.contents(of: ZipReader.entries(in: encrypted)[0], in: encrypted)
        }
        let bzip2 = try Self.patchedCentralEntry(offset: 10, bytes: [12, 0])
        #expect(throws: ModelReadError.unsupported("zip-method-12")) {
            try ZipReader.contents(of: ZipReader.entries(in: bzip2)[0], in: bzip2)
        }
        let badCRC = try Self.patchedCentralEntry(offset: 16, bytes: [0, 0, 0, 0])
        #expect(throws: ModelReadError.malformed("zip crc mismatch")) {
            try ZipReader.contents(of: ZipReader.entries(in: badCRC)[0], in: badCRC)
        }
        let outside = try Self.patchedCentralEntry(offset: 42, bytes: [0xF0, 0, 0, 0])
        #expect(throws: ModelReadError.self) {
            try ZipReader.contents(of: ZipReader.entries(in: outside)[0], in: outside)
        }
    }

    @Test func refusesZip64AndNonArchives() throws {
        var zip = try ZipArchive.stored([ExportFile(name: "a.txt", data: Data("abc".utf8))])
        zip[zip.count - 22 + 10] = 0xFF
        zip[zip.count - 22 + 11] = 0xFF
        #expect(throws: ModelReadError.unsupported("zip64")) { try ZipReader.entries(in: zip) }
        #expect(throws: ModelReadError.unrecognizedFormat) { try ZipReader.entries(in: Data("not a zip at all, not at all".utf8)) }
        #expect(throws: ModelReadError.unrecognizedFormat) { try ZipReader.entries(in: Data()) }
    }

    @Test(arguments: [
        ("textures/wood.jpg", "textures/wood.jpg"),
        ("./model.obj", "model.obj"),
        ("textures/", "textures"),
        ("a/./b", nil),
        ("../evil.obj", nil),
        ("a/../../evil", nil),
        ("/etc/passwd", nil),
        ("a\\b.obj", nil),
        ("a//b", nil),
        ("C:/x.obj", nil),
        ("", nil),
        ("./", nil),
        ("тека/модель.obj", "тека/модель.obj"),
    ] as [(String, String?)])
    func safePaths(_ path: String, _ expected: String?) {
        #expect(ZipReader.safeRelativePath(path) == expected)
    }

    @Test func damagedArchivesNeverCrash() throws {
        let zip = try Self.python()
        func readAll(_ data: Data) {
            guard let entries = try? ZipReader.entries(in: data) else { return }
            for entry in entries { _ = try? ZipReader.contents(of: entry, in: data) }
        }
        for length in 0..<zip.count { readAll(zip.prefix(length)) }
        for index in 0..<zip.count {
            var damaged = zip
            damaged[index] ^= 0xA5
            readAll(damaged)
        }
    }
}
