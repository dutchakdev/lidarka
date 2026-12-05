import Foundation
import Testing
@testable import MeshCore

/// Raw DEFLATE streams made by python3's zlib (`zlib.compressobj(level, zlib.DEFLATED, -15)`) on
/// the Linux dev host, embedded as base64, plus hand-built broken streams.
@Suite("Inflate (raw DEFLATE)")
struct InflateTests {
    enum Streams {
        /// Level 0: one stored block of "Hello, Lidarka! " × 3.
        static let stored = "ATAAz/9IZWxsbywgTGlkYXJrYSEgSGVsbG8sIExpZGFya2EhIEhlbGxvLCBMaWRhcmthISA="
        /// Level 6 on a short input: fixed Huffman codes.
        static let fixed = "S0xKTkRCuhWVVboQJgA="
        /// Level 9 on `dynamicSource()`: dynamic Huffman codes.
        static let dynamic = "zZdBboMwEEWv8g9As+kJQmjSgNMmJFVDd5aZKAjJRjaJ2tvX9iGYeSsLCf5bGT019NqPGkOAxs0TFXAT2ZfgHt4Q1FCtWwSjrSW/wn7GSDQF0JP8X34OZzHfCT09BxPfpt/J+Tngs6wLHFVXYKfKAueLgrY9Xg/bIh9s+gR0GANuLh4stDHuYecVBCqV8pQ2G3FKVVVJU3qLCFPaJmQp7TKyLgFBLntBLnUtx6VpGjEuKiLF5ZAQ4vKRkeEiQuIoQeJ0EiDRti2/xDnCLnFJcEt8ZZgleNe/WdevV871rusY138ifOvrBF/cZdh+ikytxtVjXM3F1VUMs+8JhkzKLD67ePUsXjaL18vihfIP"
        /// Level 9 on `farSource()`: matches 32 133 bytes back, close to the 32 KiB window.
        static let far = "7d25DcJAAETRikwBZNzXmvvOLHaFLMBIhv4FASUQOHgvnCnihzIW9a3I7s/qmsXy9S6qS8oe3y3V7U631x8MR+PJdBby+WK5Wm+2u/3heDr/92kBAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA/AQRdgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAKBJGhFhT1X8AA=="

        static func decoded(_ base64: String) throws -> Data {
            try #require(Data(base64Encoded: base64))
        }

        /// python: b"".join(text[i % 50:] + bytes([65 + i % 26]) * (i % 7) for i in range(40))
        static func dynamicSource() -> Data {
            let text = Array(("Lidarka is a free, open-source LiDAR scanner. It keeps every scan on the device, "
                + "exports OBJ, PLY, GLB, STL and 3MF, and never asks for an account. ").utf8)
            var result: [UInt8] = []
            for index in 0..<40 {
                result += text[(index % 50)...]
                result += [UInt8](repeating: UInt8(65 + index % 26), count: index % 7)
            }
            return Data(result)
        }

        /// python: phrase + "." × 32000 + phrase + "." × 32000 + phrase + "end"
        static func farSource() -> Data {
            let phrase = Array("Lidarka-long-distance-marker:".utf8) + Array(Array(UInt8(65)...UInt8(90)).repeated(4))
            let filler = [UInt8](repeating: UInt8(ascii: "."), count: 32_000)
            return Data(phrase + filler + phrase + filler + phrase + Array("end".utf8))
        }
    }

    @Test func storedBlock() throws {
        let stream = try Streams.decoded(Streams.stored)
        #expect((stream[0] >> 1) & 3 == 0)
        #expect(try Inflate.decompress(stream) == Data(String(repeating: "Hello, Lidarka! ", count: 3).utf8))
    }

    @Test func fixedHuffmanBlock() throws {
        let stream = try Streams.decoded(Streams.fixed)
        #expect((stream[0] >> 1) & 3 == 1)
        #expect(try Inflate.decompress(stream) == Data("abcabcabcabcabc-xyz-abcabc".utf8))
    }

    @Test func dynamicHuffmanBlock() throws {
        let stream = try Streams.decoded(Streams.dynamic)
        #expect((stream[0] >> 1) & 3 == 2)
        let source = Streams.dynamicSource()
        #expect(source.count == 5255)
        #expect(try Inflate.decompress(stream, expectedSize: source.count) == source)
    }

    @Test func matchesNearTheEndOfTheWindow() throws {
        let source = Streams.farSource()
        #expect(source.count == 64_402)
        #expect(try Inflate.decompress(try Streams.decoded(Streams.far)) == source)
    }

    @Test func expectedSizeIsEnforced() throws {
        let stream = try Streams.decoded(Streams.dynamic)
        #expect(throws: ModelReadError.self) { try Inflate.decompress(stream, expectedSize: 100) }
        #expect(throws: ModelReadError.self) { try Inflate.decompress(stream, expectedSize: 6000) }
    }

    @Test func emptyStoredStream() throws {
        // BFINAL 1, BTYPE 00, aligned; LEN 0, NLEN 0xFFFF.
        #expect(try Inflate.decompress(Data([0x01, 0x00, 0x00, 0xFF, 0xFF])) == Data())
    }

    @Test func reservedBlockTypeThrows() {
        #expect(throws: ModelReadError.malformed("deflate block type 3")) { try Inflate.decompress(Data([0x07])) }
    }

    @Test func storedLengthMismatchThrows() {
        #expect(throws: ModelReadError.malformed("deflate stored length")) {
            try Inflate.decompress(Data([0x01, 0x05, 0x00, 0x00, 0x00, 1, 2, 3, 4, 5]))
        }
    }

    @Test func distanceBeforeTheStartThrows() {
        // Fixed codes: length symbol 257 (3 bytes) at distance 1 with nothing written yet.
        var bits = BitWriter()
        bits.write(1, count: 1)  // final
        bits.write(1, count: 2)  // fixed
        bits.writeCode(0b0000001, length: 7)  // 257
        bits.writeCode(0, length: 5)  // distance code 0 → 1
        bits.writeCode(0, length: 7)  // 256, end of block
        #expect(throws: ModelReadError.malformed("deflate distance too far")) { try Inflate.decompress(bits.data) }
    }

    @Test func oversubscribedCodeThrows() {
        // Dynamic block whose 19 code-length codes all have length 1.
        var bits = BitWriter()
        bits.write(1, count: 1)
        bits.write(2, count: 2)
        bits.write(0, count: 5)  // HLIT 257
        bits.write(0, count: 5)  // HDIST 1
        bits.write(15, count: 4)  // HCLEN 19
        for _ in 0..<19 { bits.write(1, count: 3) }
        #expect(throws: ModelReadError.malformed("deflate code over-subscribed")) { try Inflate.decompress(bits.data) }
    }

    @Test func corruptedStreamsThrowOrDiffer() throws {
        let stream = try Streams.decoded(Streams.dynamic)
        let source = Streams.dynamicSource()
        // Any truncation of the stream fails: the final block's end never arrives.
        for length in 0..<stream.count {
            #expect(throws: ModelReadError.self) { try Inflate.decompress(stream.prefix(length)) }
        }
        // Flipped bits either fail or decode to something else; never a crash.
        for index in stride(from: 0, to: stream.count - 1, by: 3) {  // the last byte has padding bits
            var damaged = stream
            damaged[index] ^= 0x5A
            if let result = try? Inflate.decompress(damaged, expectedSize: source.count) {
                #expect(result != source || damaged == stream)
            }
        }
    }

    @Test func zlibContainerIsNotRawDeflate() throws {
        // A zlib header (78 9C) is not a valid raw stream start here: the reader is raw only.
        let raw = try Streams.decoded(Streams.fixed)
        var zlib = Data([0x78, 0x9C])
        zlib.append(raw)
        #expect((try? Inflate.decompress(zlib)) != Data("abcabcabcabcabc-xyz-abcabc".utf8))
    }
}

/// Packs bits least significant first, as DEFLATE does; Huffman codes most significant first.
struct BitWriter {
    private(set) var bytes: [UInt8] = []
    private var bitCount = 0

    var data: Data { Data(bytes) }

    mutating func write(_ value: Int, count: Int) {
        for bit in 0..<count {
            if bitCount % 8 == 0 { bytes.append(0) }
            if value & (1 << bit) != 0 { bytes[bytes.count - 1] |= UInt8(1 << (bitCount % 8)) }
            bitCount += 1
        }
    }

    mutating func writeCode(_ code: Int, length: Int) {
        for bit in stride(from: length - 1, through: 0, by: -1) { write((code >> bit) & 1, count: 1) }
    }
}

extension Array {
    func repeated(_ times: Int) -> [Element] {
        (0..<times).flatMap { _ in self }
    }
}
