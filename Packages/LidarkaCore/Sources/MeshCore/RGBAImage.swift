import Foundation

/// 8-bit RGBA pixels, row-major, top row first (what a `CGContext` gives the Apple layer). Used to
/// sample a texture's colours (point clouds) and to make the demo model's texture.
public struct RGBAImage: Equatable, Sendable {
    public var width: Int
    public var height: Int
    /// `width * height * 4` bytes: R, G, B, A per pixel.
    public var pixels: [UInt8]

    /// nil unless the size is positive and `pixels` holds exactly `width * height * 4` bytes.
    public init?(width: Int, height: Int, pixels: [UInt8]) {
        guard width > 0, height > 0, let count = Self.byteCount(width: width, height: height),
              pixels.count == count else { return nil }
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    /// The colour at an OBJ-convention UV ((0, 0) is the bottom-left corner, v grows upwards):
    /// bilinear between pixel centres, wrapping around the edges (repeat), as a renderer samples.
    /// Non-finite coordinates read as 0. Black if the pixel buffer no longer matches the size.
    public func color(atUV uv: SIMD2<Float>) -> SIMD3<UInt8> {
        guard width > 0, height > 0, let count = Self.byteCount(width: width, height: height),
              pixels.count >= count else { return .zero }
        var u = uv.x.isFinite ? uv.x : 0
        var v = uv.y.isFinite ? uv.y : 0
        u -= u.rounded(.down)
        v -= v.rounded(.down)
        let x = u * Float(width) - 0.5
        let y = (1 - v) * Float(height) - 0.5
        let left = x.rounded(.down), top = y.rounded(.down)
        let fx = x - left, fy = y - top
        let x0 = wrap(Int(left), width), x1 = wrap(Int(left) + 1, width)
        let y0 = wrap(Int(top), height), y1 = wrap(Int(top) + 1, height)
        let topRow = pixel(x0, y0) * (1 - fx) + pixel(x1, y0) * fx
        let bottomRow = pixel(x0, y1) * (1 - fx) + pixel(x1, y1) * fx
        let mixed = topRow * (1 - fy) + bottomRow * fy
        let clamped = pointwiseMin(pointwiseMax(mixed.rounded(.toNearestOrAwayFromZero), .zero), SIMD3(repeating: 255))
        return SIMD3(UInt8(clamped.x), UInt8(clamped.y), UInt8(clamped.z))
    }

    /// True when every pixel's alpha is 255.
    public var isOpaque: Bool {
        stride(from: 3, to: pixels.count, by: 4).allSatisfy { pixels[$0] == 255 }
    }

    private func pixel(_ x: Int, _ y: Int) -> SIMD3<Float> {
        let offset = (y * width + x) * 4
        return SIMD3(Float(pixels[offset]), Float(pixels[offset + 1]), Float(pixels[offset + 2]))
    }

    private func wrap(_ value: Int, _ size: Int) -> Int {
        let remainder = value % size
        return remainder < 0 ? remainder + size : remainder
    }

    static func byteCount(width: Int, height: Int) -> Int? {
        let (area, overflow) = width.multipliedReportingOverflow(by: height)
        let (bytes, overflow4) = area.multipliedReportingOverflow(by: 4)
        return overflow || overflow4 ? nil : bytes
    }
}

/// Encodes an `RGBAImage` as PNG: 8 bits per channel, RGB (colour type 2) when every pixel is
/// opaque, RGBA (type 6) otherwise; no interlacing, filter type 0 on every row. The zlib stream
/// holds stored (uncompressed) deflate blocks: simple, deterministic and portable, at the cost of
/// size (about 3 or 4 bytes a pixel). Checksums: CRC-32 per chunk, Adler-32 for zlib.
public enum PNGEncoder {
    static let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    /// The largest stored deflate block.
    static let maxStoredBlock = 65_535

    public static func encode(_ image: RGBAImage) -> Data {
        let opaque = image.isOpaque
        let channels = opaque ? 3 : 4
        let rowLength = image.width * channels

        // Scanlines: a filter byte (0, none), then the row.
        var raw = [UInt8]()
        raw.reserveCapacity((rowLength + 1) * image.height)
        image.pixels.withUnsafeBufferPointer { pixels in
            for row in 0..<image.height {
                raw.append(0)
                let start = row * image.width * 4
                if opaque {
                    for x in 0..<image.width {
                        raw.append(pixels[start + x * 4])
                        raw.append(pixels[start + x * 4 + 1])
                        raw.append(pixels[start + x * 4 + 2])
                    }
                } else {
                    raw.append(contentsOf: pixels[start..<start + rowLength])
                }
            }
        }

        var zlib = ByteWriter(capacity: raw.count + raw.count / maxStoredBlock * 5 + 16)
        zlib.append([0x78, 0x01])  // deflate, 32 KiB window, no dictionary, "fastest"; (0x7801 % 31 == 0)
        var offset = 0
        repeat {
            let length = min(maxStoredBlock, raw.count - offset)
            let isLast = offset + length == raw.count
            zlib.append(byte: isLast ? 1 : 0)  // BFINAL, BTYPE 00 (stored), padded to the byte
            zlib.append(littleEndian: UInt16(length))
            zlib.append(littleEndian: ~UInt16(length))
            zlib.append(Array(raw[offset..<offset + length]))
            offset += length
        } while offset < raw.count
        appendBigEndian(adler32(raw), to: &zlib)

        var header = ByteWriter(capacity: 13)
        appendBigEndian(UInt32(image.width), to: &header)
        appendBigEndian(UInt32(image.height), to: &header)
        header.append([8, opaque ? 2 : 6, 0, 0, 0])  // depth, colour type, compression, filter, interlace

        var png = ByteWriter(capacity: zlib.count + 64)
        png.append(signature)
        appendChunk("IHDR", header.bytes, to: &png)
        appendChunk("IDAT", zlib.bytes, to: &png)
        appendChunk("IEND", [], to: &png)
        return png.data
    }

    static func adler32(_ bytes: [UInt8]) -> UInt32 {
        var a: UInt32 = 1, b: UInt32 = 0
        var index = 0
        while index < bytes.count {
            // 5552 bytes is the most that cannot overflow b before the modulo (zlib's NMAX).
            let end = min(index + 5552, bytes.count)
            while index < end {
                a += UInt32(bytes[index])
                b += a
                index += 1
            }
            a %= 65_521
            b %= 65_521
        }
        return b << 16 | a
    }

    private static func appendChunk(_ type: String, _ data: [UInt8], to png: inout ByteWriter) {
        appendBigEndian(UInt32(data.count), to: &png)
        let typed = Array(type.utf8) + data
        png.append(typed)
        appendBigEndian(CRC32.checksum(Data(typed)), to: &png)
    }

    private static func appendBigEndian(_ value: UInt32, to writer: inout ByteWriter) {
        writer.append(littleEndian: value.byteSwapped)
    }
}
