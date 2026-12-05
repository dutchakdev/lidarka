import Foundation
import Testing
@testable import MeshCore

/// The encoder's output is decoded here by an independent reader (chunks, CRCs, zlib header,
/// stored deflate blocks, Adler-32). It was also checked once with Python's `zlib` on the demo
/// vase's texture (written by `LK_EXPORT_SAMPLES`, see GoldenFileTests): `zlib.crc32` of every
/// chunk, `zlib.decompress` of the IDAT data (which verifies the Adler-32), the scanline length
/// and filter bytes → 512 × 256, colour type 2, 393 472 bytes of scanlines (256 × (1 + 512 × 3)).
@Suite("PNG encoder and RGBA images")
struct PNGEncoderTests {
    static func image(width: Int, height: Int, alpha: (Int, Int) -> UInt8 = { _, _ in 255 }) -> RGBAImage {
        var pixels: [UInt8] = []
        for y in 0..<height {
            for x in 0..<width {
                pixels += [UInt8(truncatingIfNeeded: x * 7 + y), UInt8(truncatingIfNeeded: y * 13), UInt8(truncatingIfNeeded: x ^ y), alpha(x, y)]
            }
        }
        return RGBAImage(width: width, height: height, pixels: pixels)!
    }

    @Test func opaqueImageIsRGB() throws {
        let image = Self.image(width: 3, height: 2)
        let png = try DecodedPNG(PNGEncoder.encode(image))
        #expect(png.width == 3 && png.height == 2 && png.depth == 8 && png.colorType == 2)
        #expect(png.chunkTypes == ["IHDR", "IDAT", "IEND"])
        #expect(png.pixels(channels: 3) == image.pixels.enumerated().filter { $0.offset % 4 != 3 }.map(\.element))
        // MeshTexture reads the size from it.
        let texture = try MeshTexture(encoded: PNGEncoder.encode(image))
        #expect(texture.format == .png && texture.pixelWidth == 3 && texture.pixelHeight == 2)
    }

    @Test func transparentImageIsRGBA() throws {
        let image = Self.image(width: 5, height: 4) { x, y in x == 2 && y == 1 ? 0 : 255 }
        let png = try DecodedPNG(PNGEncoder.encode(image))
        #expect(png.colorType == 6)
        #expect(png.pixels(channels: 4) == image.pixels)
    }

    @Test func largeImageSpansSeveralStoredBlocks() throws {
        // 300 × 100 RGBA: 100 × (1 + 1200) = 120 100 bytes of scanlines, two stored blocks.
        let image = Self.image(width: 300, height: 100) { x, _ in UInt8(x % 256) }
        let png = try DecodedPNG(PNGEncoder.encode(image))
        #expect(png.blockLengths == [65_535, 120_100 - 65_535])
        #expect(png.pixels(channels: 4) == image.pixels)
        #expect(PNGEncoder.encode(image) == PNGEncoder.encode(image))
    }

    @Test func adler32MatchesKnownValues() {
        #expect(PNGEncoder.adler32([]) == 1)
        #expect(PNGEncoder.adler32(Array("Wikipedia".utf8)) == 0x11E6_0398)
        // Long input: the batching must not overflow.
        let long = [UInt8](repeating: 255, count: 100_000)
        var a: UInt64 = 1, b: UInt64 = 0
        for byte in long {
            a = (a + UInt64(byte)) % 65_521
            b = (b + a) % 65_521
        }
        #expect(PNGEncoder.adler32(long) == UInt32(b << 16 | a))
    }

    // MARK: RGBAImage

    @Test func rejectsMismatchedSizes() {
        #expect(RGBAImage(width: 2, height: 2, pixels: [UInt8](repeating: 0, count: 15)) == nil)
        #expect(RGBAImage(width: 0, height: 2, pixels: []) == nil)
        #expect(RGBAImage(width: .max, height: 2, pixels: []) == nil)
        #expect(RGBAImage(width: 1, height: 1, pixels: [1, 2, 3, 4]) != nil)
    }

    @Test func samplesBilinearlyWithOBJConvention() throws {
        // 2 × 2: top row red, green; bottom row blue, white. v = 0 is the bottom.
        let image = try #require(RGBAImage(width: 2, height: 2, pixels: [
            255, 0, 0, 255, 0, 255, 0, 255,
            0, 0, 255, 255, 255, 255, 255, 255,
        ]))
        #expect(image.color(atUV: [0.25, 0.75]) == [255, 0, 0])  // pixel centres
        #expect(image.color(atUV: [0.75, 0.75]) == [0, 255, 0])
        #expect(image.color(atUV: [0.25, 0.25]) == [0, 0, 255])
        #expect(image.color(atUV: [0.75, 0.25]) == [255, 255, 255])
        #expect(image.color(atUV: [0.5, 0.75]) == [128, 128, 0])  // halfway along the top row
        #expect(image.color(atUV: [0.5, 0.5]) == [128, 128, 128])
        // Repeat: one texture width away is the same; u = 0 mixes the left and right columns.
        #expect(image.color(atUV: [1.25, -0.25]) == [255, 0, 0])
        #expect(image.color(atUV: [0, 0.75]) == [128, 128, 0])
        #expect(image.color(atUV: [.nan, .infinity]) == image.color(atUV: [0, 0]))
        #expect(image.isOpaque)
    }
}

/// An independent PNG reader for the encoder's output (stored deflate blocks only).
private struct DecodedPNG {
    var width = 0
    var height = 0
    var depth = 0
    var colorType = 0
    var chunkTypes: [String] = []
    var blockLengths: [Int] = []
    var scanlines: [UInt8] = []

    init(_ data: Data) throws {
        let bytes = [UInt8](data)
        guard bytes.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) else { throw ReaderError.unexpected("signature") }
        var offset = 8
        var idat: [UInt8] = []
        while offset < bytes.count {
            let length = Int(Self.bigEndian(bytes, offset))
            let typed = Array(bytes[offset + 4..<offset + 8 + length])
            guard CRC32.checksum(Data(typed)) == Self.bigEndian(bytes, offset + 8 + length) else {
                throw ReaderError.unexpected("chunk CRC")
            }
            let type = String(decoding: typed[0..<4], as: UTF8.self)
            let body = Array(typed[4...])
            chunkTypes.append(type)
            switch type {
            case "IHDR":
                width = Int(Self.bigEndian(body, 0))
                height = Int(Self.bigEndian(body, 4))
                depth = Int(body[8])
                colorType = Int(body[9])
                guard body[10] == 0, body[11] == 0, body[12] == 0 else { throw ReaderError.unexpected("IHDR methods") }
            case "IDAT": idat += body
            default: break
            }
            offset += 12 + length
        }
        // zlib: CMF/FLG, stored blocks, Adler-32.
        guard idat.count >= 6, idat[0] & 0x0F == 8, (Int(idat[0]) << 8 | Int(idat[1])) % 31 == 0, idat[1] & 0x20 == 0 else {
            throw ReaderError.unexpected("zlib header")
        }
        var position = 2
        var final = false
        while !final {
            let header = idat[position]
            final = header & 1 == 1
            guard header >> 1 & 3 == 0 else { throw ReaderError.unexpected("not a stored block") }
            let length = Int(idat[position + 1]) | Int(idat[position + 2]) << 8
            let complement = Int(idat[position + 3]) | Int(idat[position + 4]) << 8
            guard length ^ complement == 0xFFFF else { throw ReaderError.unexpected("LEN/NLEN") }
            blockLengths.append(length)
            scanlines += idat[position + 5..<position + 5 + length]
            position += 5 + length
        }
        guard position + 4 == idat.count, Self.bigEndian(idat, position) == PNGEncoder.adler32(scanlines) else {
            throw ReaderError.unexpected("Adler-32")
        }
    }

    /// The pixels, checking every scanline uses filter 0.
    func pixels(channels: Int) -> [UInt8] {
        let row = width * channels
        guard scanlines.count == height * (row + 1) else { return [] }
        var result: [UInt8] = []
        for y in 0..<height {
            guard scanlines[y * (row + 1)] == 0 else { return [] }
            result += scanlines[y * (row + 1) + 1..<(y + 1) * (row + 1)]
        }
        return result
    }

    private static func bigEndian(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        bytes[offset..<offset + 4].reduce(0) { $0 << 8 | UInt32($1) }
    }
}
