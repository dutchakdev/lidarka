import Foundation
import Testing
@testable import Lidarka

/// Builds zip archives the way USDZ stores them (no compression unless asked), for the tests.
enum TestZip {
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

@Suite("USDZ inspector")
struct USDZInspectorTests {
    @Test func listsLayersAndTexturesWithTheirSizes() throws {
        let archive = TestZip.make([
            .init(name: "baked_mesh.usdc", data: Data(repeating: 7, count: 300)),
            .init(name: "0/baked_mesh_tex0.png", data: TestZip.png(width: 2048, height: 2048)),
            .init(name: "0/baked_mesh_ao0.jpg", data: TestZip.jpeg(width: 1024, height: 512)),
            .init(name: "0/notes.txt", data: Data("hi".utf8)),
        ])
        let contents = try USDZInspector.inspect(archive)
        #expect(contents.entries.map(\.name) == [
            "baked_mesh.usdc", "0/baked_mesh_tex0.png", "0/baked_mesh_ao0.jpg", "0/notes.txt",
        ])
        #expect(contents.layers == ["baked_mesh.usdc"])
        #expect(contents.textures == [
            TextureInfo(name: "0/baked_mesh_tex0.png", format: "png", bytes: 33, width: 2048, height: 2048),
            TextureInfo(name: "0/baked_mesh_ao0.jpg", format: "jpg", bytes: 39, width: 1024, height: 512),
        ])
        let usdc = try #require(contents.entries.first)
        #expect(archive[usdc.dataOffset] == 7)
    }

    @Test func readsTheDirectoryPastAComment() throws {
        let archive = TestZip.make([.init(name: "a.usda", data: Data("#usda 1.0".utf8))], comment: "made by a test")
        #expect(try USDZInspector.inspect(archive).layers == ["a.usda"])
    }

    @Test func aDeflatedTextureHasNoSize() throws {
        let archive = TestZip.make([.init(name: "tex.png", data: TestZip.png(width: 8, height: 8), method: 8)])
        let texture = try #require(try USDZInspector.inspect(archive).textures.first)
        #expect(texture.width == nil)
        #expect(texture.height == nil)
    }

    @Test func refusesWhatIsNotAZip() {
        #expect(throws: USDZInspector.InspectionError.notAZip) { try USDZInspector.inspect(Data("hello".utf8)) }
        #expect(throws: USDZInspector.InspectionError.notAZip) {
            try USDZInspector.inspect(Data(repeating: 0, count: 64))
        }
    }

    @Test func refusesATruncatedArchive() {
        var archive = TestZip.make([.init(name: "a.usdc", data: Data(count: 10))])
        // Point the directory past the end.
        let eocd = archive.count - 22
        archive.replaceSubrange((eocd + 16)..<(eocd + 20), with: TestZip.le32(UInt32(archive.count + 100)))
        #expect(throws: USDZInspector.InspectionError.truncated) { try USDZInspector.inspect(archive) }
    }

    @Test func readsHeadersFromSlices() throws {
        let padded = Data(repeating: 0, count: 5) + TestZip.png(width: 640, height: 480)
        #expect(TextureHeader.size(of: padded.dropFirst(5)) == TextureHeader.PixelSize(width: 640, height: 480))
        #expect(TextureHeader.size(of: TestZip.jpeg(width: 4032, height: 3024)) == TextureHeader.PixelSize(width: 4032, height: 3024))
        #expect(TextureHeader.size(of: Data([0xFF, 0xD8, 0x00])) == nil)
        #expect(TextureHeader.size(of: Data("not an image".utf8)) == nil)
    }
}
