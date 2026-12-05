import Foundation
import Testing
@testable import MeshCore

@Suite("ZIP streamed from files")
struct ZipFileWriterTests {
    static func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lk-zipfile-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// The streamed archive is byte for byte the in-memory one: same layout, same CRCs.
    @Test func matchesTheInMemoryArchive() throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        var big = [UInt8](repeating: 0, count: ZipFileWriter.chunkSize * 2 + 123)
        for index in big.indices { big[index] = UInt8(truncatingIfNeeded: index &* 31 &+ index >> 7) }
        let files = [
            ExportFile(name: "images/0001.heic", data: Data(big)),
            ExportFile(name: "images/кадр.heic", data: Data("ще один кадр".utf8)),
            ExportFile(name: "empty.txt", data: Data()),
        ]
        var entries: [ZipFileWriter.Entry] = []
        for (index, file) in files.enumerated() {
            let url = folder.appendingPathComponent("source-\(index)")
            try file.data.write(to: url)
            entries.append(ZipFileWriter.Entry(name: file.name, source: url))
        }
        let destination = folder.appendingPathComponent("out.zip")
        var reported: [Double] = []
        let size = try ZipFileWriter.write(entries, to: destination) { reported.append($0) }
        let written = try Data(contentsOf: destination)
        #expect(written == (try ZipArchive.stored(files)))
        #expect(size == written.count)
        #expect(reported.last == 1)
        #expect(reported == reported.sorted())
    }

    @Test func removesThePartialFileWhenASourceIsMissing() throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let destination = folder.appendingPathComponent("out.zip")
        #expect(throws: (any Error).self) {
            try ZipFileWriter.write([ZipFileWriter.Entry(name: "x", source: folder.appendingPathComponent("missing"))], to: destination)
        }
        #expect(!FileManager.default.fileExists(atPath: destination.path))
    }

    @Test func incrementalCRCMatchesOneShot() {
        let data = Data((0..<10_000).map { UInt8(truncatingIfNeeded: $0 * 7) })
        let half = data.count / 2
        let running = CRC32.update(CRC32.update(0xFFFF_FFFF, data.prefix(half)), data.suffix(from: half)) ^ 0xFFFF_FFFF
        #expect(running == CRC32.checksum(data))
    }
}
