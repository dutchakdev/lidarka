import Foundation
import Testing
@testable import ScanCore

/// Builds zip archives the way USDZ stores them (no compression unless asked).
enum ZipFixture {
    struct Entry {
        var name: String
        var data: Data
        var method: UInt16 = 0
    }

    static func make(_ entries: [Entry], comment: String = "") -> Data {
        var archive = Data()
        var directory = Data()
        for entry in entries {
            let offset = UInt32(archive.count)
            let name = Data(entry.name.utf8)
            let size = UInt32(entry.data.count)
            archive += le32(0x0403_4B50) + le16(20) + le16(0) + le16(entry.method) + le16(0) + le16(0)
            archive += le32(0) + le32(size) + le32(size) + le16(UInt16(name.count)) + le16(0) + name + entry.data
            directory += le32(0x0201_4B50) + le16(20) + le16(20) + le16(0) + le16(entry.method) + le16(0) + le16(0)
            directory += le32(0) + le32(size) + le32(size) + le16(UInt16(name.count)) + le16(0) + le16(0)
            directory += le16(0) + le16(0) + le32(0) + le32(offset) + name
        }
        let directoryOffset = UInt32(archive.count)
        let commentData = Data(comment.utf8)
        archive += directory
        archive += le32(0x0605_4B50) + le16(0) + le16(0) + le16(UInt16(entries.count)) + le16(UInt16(entries.count))
        archive += le32(UInt32(directory.count)) + le32(directoryOffset) + le16(UInt16(commentData.count)) + commentData
        return archive
    }

    static func png(width: UInt32, height: UInt32) -> Data {
        Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + be32(13) + Data("IHDR".utf8)
            + be32(width) + be32(height) + Data([8, 6, 0, 0, 0]) + be32(0)
    }

    /// SOI, an APP0 segment, then a baseline SOF0 frame header.
    static func jpeg(width: UInt16, height: UInt16) -> Data {
        var data = Data([0xFF, 0xD8, 0xFF, 0xE0]) + be16(16) + Data(repeating: 0, count: 14)
        data += Data([0xFF, 0xC0]) + be16(17) + Data([8]) + be16(height) + be16(width) + Data(repeating: 0, count: 10)
        return data
    }

    static func le16(_ value: UInt16) -> Data { Data([UInt8(value & 0xFF), UInt8(value >> 8)]) }
    static func le32(_ value: UInt32) -> Data { Data((0..<4).map { UInt8((value >> (8 * $0)) & 0xFF) }) }
    static func be16(_ value: UInt16) -> Data { Data([UInt8(value >> 8), UInt8(value & 0xFF)]) }
    static func be32(_ value: UInt32) -> Data { Data((0..<4).reversed().map { UInt8((value >> (8 * $0)) & 0xFF) }) }
}

@Suite("USDZ archive: layers and texture sizes")
struct USDZArchiveTests {
    @Test func listsLayersAndTexturesAndTheLargestSide() throws {
        let archive = ZipFixture.make([
            .init(name: "baked_mesh.usdc", data: Data(repeating: 7, count: 300)),
            .init(name: "0/baked_mesh_tex0.png", data: ZipFixture.png(width: 4096, height: 2048)),
            .init(name: "0/baked_mesh_ao0.jpg", data: ZipFixture.jpeg(width: 1024, height: 512)),
            .init(name: "0/notes.txt", data: Data("hi".utf8)),
        ])
        let contents = try USDZArchive.contents(of: archive)
        #expect(contents.layers == ["baked_mesh.usdc"])
        #expect(contents.textures.map(\.name) == ["0/baked_mesh_tex0.png", "0/baked_mesh_ao0.jpg"])
        #expect(contents.textures.map(\.width) == [4096, 1024])
        #expect(contents.textures.map(\.height) == [2048, 512])
        #expect(contents.largestTextureSide == 4096)
        let usdc = try #require(contents.entries.first)
        #expect(archive[usdc.dataOffset] == 7)
    }

    @Test func readsAFileOnDisk() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lk-usdz-\(UUID().uuidString).usdz")
        defer { try? FileManager.default.removeItem(at: url) }
        try ZipFixture.make([.init(name: "a.png", data: ZipFixture.png(width: 2048, height: 2048))]).write(to: url)
        #expect(try USDZArchive.contents(of: url).largestTextureSide == 2048)
    }

    @Test func noTextureSizeWithoutReadableHeaders() throws {
        let archive = ZipFixture.make([
            .init(name: "a.usdc", data: Data(count: 10)),
            .init(name: "tex.png", data: ZipFixture.png(width: 8, height: 8), method: 8),
            .init(name: "tex.exr", data: Data(count: 40)),
        ])
        let contents = try USDZArchive.contents(of: archive)
        #expect(contents.textures.count == 2)
        #expect(contents.largestTextureSide == nil)
    }

    @Test func readsTheDirectoryPastAComment() throws {
        let archive = ZipFixture.make([.init(name: "a.usda", data: Data("#usda 1.0".utf8))], comment: "made by a test")
        #expect(try USDZArchive.contents(of: archive).layers == ["a.usda"])
    }

    @Test func refusesWhatIsNotAZipOrIsTruncated() {
        #expect(throws: USDZArchive.InspectionError.notAZip) { try USDZArchive.contents(of: Data("hello".utf8)) }
        #expect(throws: USDZArchive.InspectionError.notAZip) { try USDZArchive.contents(of: Data(repeating: 0, count: 64)) }
        var archive = ZipFixture.make([.init(name: "a.usdc", data: Data(count: 10))])
        let eocd = archive.count - 22
        archive.replaceSubrange((eocd + 16)..<(eocd + 20), with: ZipFixture.le32(UInt32(archive.count + 100)))
        #expect(throws: USDZArchive.InspectionError.truncated) { try USDZArchive.contents(of: archive) }
    }

    @Test func readsImageHeadersFromSlices() {
        let padded = Data(repeating: 0, count: 5) + ZipFixture.png(width: 640, height: 480)
        #expect(ImageHeader.size(of: padded.dropFirst(5)) == ImageHeader.PixelSize(width: 640, height: 480))
        #expect(ImageHeader.size(of: ZipFixture.jpeg(width: 4032, height: 3024)) == ImageHeader.PixelSize(width: 4032, height: 3024))
        #expect(ImageHeader.size(of: Data([0xFF, 0xD8, 0x00])) == nil)
        #expect(ImageHeader.size(of: Data("not an image".utf8)) == nil)
    }
}
