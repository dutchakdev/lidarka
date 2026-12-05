import Foundation

/// Raw DEFLATE (RFC 1951) decoder, portable (no zlib): stored, fixed and dynamic Huffman blocks.
/// Reads ZIP entries (OBJ + textures packed by Files, Finder or Windows) on every platform.
///
/// Huffman codes decode through one table per code, indexed by the next `maxLength` bits. Every
/// read is bounds-checked: a damaged stream throws `ModelReadError.malformed`, never traps. The
/// output is capped at `expectedSize` when given (a ZIP entry's declared size), else at 4 GiB.
public enum Inflate {
    public static func decompress(_ data: Data, expectedSize: Int? = nil) throws -> Data {
        try Data(decompress(bytes: [UInt8](data), expectedSize: expectedSize))
    }

    static func decompress(bytes: [UInt8], expectedSize: Int?) throws -> [UInt8] {
        if let expectedSize, expectedSize < 0 { throw ModelReadError.malformed("deflate negative size") }
        var state = InflateState(input: bytes, maxOutput: expectedSize ?? Int(UInt32.max))
        state.output.reserveCapacity(min(expectedSize ?? bytes.count * 4, 1 << 30))
        try state.run()
        if let expectedSize, state.output.count != expectedSize {
            throw ModelReadError.malformed("deflate size mismatch")
        }
        return state.output
    }
}

/// A canonical Huffman code as a lookup table: entry = symbol << 4 | code length; 0 = no code.
struct HuffmanTable {
    let entries: [UInt16]
    let maxLength: Int

    init(lengths: [UInt8]) throws {
        var counts = [Int](repeating: 0, count: 16)
        for length in lengths {
            guard length <= 15 else { throw ModelReadError.malformed("deflate code length") }
            counts[Int(length)] += 1
        }
        counts[0] = 0
        var left = 1
        for length in 1...15 {
            left <<= 1
            left -= counts[length]
            guard left >= 0 else { throw ModelReadError.malformed("deflate code over-subscribed") }
        }
        // Incomplete codes are allowed (a lone distance code is common); unused slots stay 0.
        let maxLength = (1...15).last { counts[$0] > 0 } ?? 0
        var nextCode = [Int](repeating: 0, count: 16)
        var code = 0
        for length in 1...15 {
            code = (code + counts[length - 1]) << 1
            nextCode[length] = code
        }
        let size = 1 << maxLength
        var entries = [UInt16](repeating: 0, count: size)
        for (symbol, length) in lengths.enumerated() where length > 0 {
            let length = Int(length)
            let code = nextCode[length]
            nextCode[length] += 1
            // Deflate packs Huffman codes most significant bit first: index by the reversed code.
            var reversed = 0
            for bit in 0..<length where code & (1 << bit) != 0 { reversed |= 1 << (length - 1 - bit) }
            let entry = UInt16(symbol << 4 | length)
            var index = reversed
            while index < size {
                entries[index] = entry
                index += 1 << length
            }
        }
        self.entries = entries
        self.maxLength = maxLength
    }
}

struct InflateState {
    let input: [UInt8]
    let maxOutput: Int
    var output: [UInt8] = []
    private var position = 0
    private var bitBuffer: UInt64 = 0
    private var bitCount = 0

    init(input: [UInt8], maxOutput: Int) {
        self.input = input
        self.maxOutput = maxOutput
    }

    mutating func run() throws {
        var isFinal = false
        repeat {
            isFinal = try bits(1) == 1
            switch try bits(2) {
            case 0: try storedBlock()
            case 1: try codes(literal: Self.fixedLiteral, distance: Self.fixedDistance)
            case 2:
                let (literal, distance) = try dynamicTables()
                try codes(literal: literal, distance: distance)
            default: throw ModelReadError.malformed("deflate block type 3")
            }
        } while !isFinal
    }

    // MARK: Bits

    private mutating func refill() {
        while bitCount <= 56, position < input.count {
            bitBuffer |= UInt64(input[position]) << UInt64(bitCount)
            position += 1
            bitCount += 8
        }
    }

    /// The next `count` (≤ 32) bits, least significant first.
    private mutating func bits(_ count: Int) throws -> Int {
        if bitCount < count {
            refill()
            guard bitCount >= count else { throw ModelReadError.malformed("deflate stream truncated") }
        }
        let value = Int(bitBuffer & ((1 << UInt64(count)) - 1))
        bitBuffer >>= UInt64(count)
        bitCount -= count
        return value
    }

    private mutating func decode(_ table: HuffmanTable) throws -> Int {
        if bitCount < table.maxLength { refill() }
        // Bits above bitCount are zero, so a short tail still indexes the table.
        let entry = table.entries[Int(bitBuffer & ((1 << UInt64(table.maxLength)) - 1))]
        let length = Int(entry & 0xF)
        guard length > 0 else { throw ModelReadError.malformed("deflate invalid code") }
        guard length <= bitCount else { throw ModelReadError.malformed("deflate stream truncated") }
        bitBuffer >>= UInt64(length)
        bitCount -= length
        return Int(entry >> 4)
    }

    // MARK: Blocks

    private mutating func storedBlock() throws {
        let skip = bitCount % 8
        bitBuffer >>= UInt64(skip)
        bitCount -= skip
        let length = try bits(16)
        let complement = try bits(16)
        guard length == ~complement & 0xFFFF else { throw ModelReadError.malformed("deflate stored length") }
        guard length <= maxOutput - output.count else { throw ModelReadError.malformed("deflate output too large") }
        var remaining = length
        while remaining > 0, bitCount >= 8 {
            output.append(UInt8(truncatingIfNeeded: bitBuffer))
            bitBuffer >>= 8
            bitCount -= 8
            remaining -= 1
        }
        guard remaining <= input.count - position else { throw ModelReadError.malformed("deflate stream truncated") }
        output.append(contentsOf: input[position..<position + remaining])
        position += remaining
    }

    private mutating func codes(literal: HuffmanTable, distance: HuffmanTable) throws {
        while true {
            let symbol = try decode(literal)
            if symbol < 256 {
                guard output.count < maxOutput else { throw ModelReadError.malformed("deflate output too large") }
                output.append(UInt8(symbol))
            } else if symbol == 256 {
                return
            } else {
                let lengthIndex = symbol - 257
                guard lengthIndex < Self.lengthBase.count else { throw ModelReadError.malformed("deflate length code") }
                let length = Self.lengthBase[lengthIndex] + (try bits(Self.lengthExtra[lengthIndex]))
                let distanceSymbol = try decode(distance)
                guard distanceSymbol < Self.distanceBase.count else { throw ModelReadError.malformed("deflate distance code") }
                let back = Self.distanceBase[distanceSymbol] + (try bits(Self.distanceExtra[distanceSymbol]))
                guard back <= output.count else { throw ModelReadError.malformed("deflate distance too far") }
                guard length <= maxOutput - output.count else { throw ModelReadError.malformed("deflate output too large") }
                var from = output.count - back
                for _ in 0..<length {
                    output.append(output[from])
                    from += 1
                }
            }
        }
    }

    private mutating func dynamicTables() throws -> (HuffmanTable, HuffmanTable) {
        let literalCount = try bits(5) + 257
        let distanceCount = try bits(5) + 1
        let codeLengthCount = try bits(4) + 4
        guard literalCount <= 286, distanceCount <= 30 else { throw ModelReadError.malformed("deflate code counts") }
        var codeLengthLengths = [UInt8](repeating: 0, count: 19)
        for index in 0..<codeLengthCount {
            codeLengthLengths[Self.codeLengthOrder[index]] = UInt8(try bits(3))
        }
        let codeLengthTable = try HuffmanTable(lengths: codeLengthLengths)
        let total = literalCount + distanceCount
        var lengths: [UInt8] = []
        lengths.reserveCapacity(total)
        while lengths.count < total {
            let symbol = try decode(codeLengthTable)
            var value: UInt8 = 0
            var repeats = 1
            switch symbol {
            case 0...15:
                value = UInt8(symbol)
            case 16:
                guard let previous = lengths.last else { throw ModelReadError.malformed("deflate repeat without a length") }
                value = previous
                repeats = 3 + (try bits(2))
            case 17:
                repeats = 3 + (try bits(3))
            default:
                repeats = 11 + (try bits(7))
            }
            guard repeats <= total - lengths.count else { throw ModelReadError.malformed("deflate lengths overflow") }
            lengths.append(contentsOf: repeatElement(value, count: repeats))
        }
        guard lengths[256] != 0 else { throw ModelReadError.malformed("deflate no end-of-block code") }
        return (try HuffmanTable(lengths: Array(lengths[0..<literalCount])),
                try HuffmanTable(lengths: Array(lengths[literalCount...])))
    }

    // MARK: Tables (RFC 1951 §3.2.5–3.2.7)

    // The fixed codes are constant data: building them cannot fail.
    static let fixedLiteral = try! HuffmanTable(lengths:
        [UInt8](repeating: 8, count: 144) + [UInt8](repeating: 9, count: 112)
            + [UInt8](repeating: 7, count: 24) + [UInt8](repeating: 8, count: 8))
    static let fixedDistance = try! HuffmanTable(lengths: [UInt8](repeating: 5, count: 32))

    static let lengthBase = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31,
                             35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]
    static let lengthExtra = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2,
                              3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
    static let distanceBase = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193,
                               257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577]
    static let distanceExtra = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6,
                                7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13]
    static let codeLengthOrder = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]
}
