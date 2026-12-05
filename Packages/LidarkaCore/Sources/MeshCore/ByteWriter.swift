import Foundation

/// Builds a file's bytes: little-endian binary values, and ASCII text whose numbers are formatted
/// the same way on every platform and in every locale (output is deterministic, byte for byte).
struct ByteWriter {
    private(set) var bytes: [UInt8] = []

    init(capacity: Int = 0) {
        bytes.reserveCapacity(capacity)
    }

    var count: Int { bytes.count }
    var data: Data { Data(bytes) }

    mutating func append(_ text: String) {
        bytes.append(contentsOf: text.utf8)
    }

    mutating func append(byte: UInt8) {
        bytes.append(byte)
    }

    mutating func append(_ data: Data) {
        bytes.append(contentsOf: data)
    }

    mutating func append(_ other: [UInt8]) {
        bytes.append(contentsOf: other)
    }

    mutating func append<T: FixedWidthInteger>(littleEndian value: T) {
        withUnsafeBytes(of: value.littleEndian) { bytes.append(contentsOf: $0) }
    }

    mutating func append(littleEndian value: Float) {
        append(littleEndian: value.bitPattern)
    }

    mutating func pad(toMultipleOf alignment: Int, with byte: UInt8) {
        let remainder = bytes.count % alignment
        if remainder != 0 { bytes.append(contentsOf: repeatElement(byte, count: alignment - remainder)) }
    }

    /// A non-negative integer in decimal.
    mutating func append(decimal value: some BinaryInteger) {
        var rest = UInt64(value)
        if rest < 10 {
            bytes.append(0x30 + UInt8(rest))
            return
        }
        let start = bytes.count
        while rest > 0 {
            bytes.append(0x30 + UInt8(rest % 10))
            rest /= 10
        }
        var low = start
        var high = bytes.count - 1
        while low < high {
            bytes.swapAt(low, high)
            low += 1
            high -= 1
        }
    }

    /// `value` rounded to `places` decimals, without trailing zeros or a trailing point: 1.5 → "1.5",
    /// 2 → "2", -0.0000001 → "0". Values too large for fixed notation fall back to Swift's
    /// shortest round-trip form ("1e+20"), valid in OBJ, PLY and XML number syntax.
    mutating func append(_ value: Float, places: Int) {
        let power = Self.powersOfTen[places]
        let scaled = (Double(value) * Double(power)).rounded()
        guard scaled.magnitude < 9e18 else {
            append(String(describing: value))
            return
        }
        var magnitude = Int64(scaled)
        if magnitude < 0 {
            bytes.append(UInt8(ascii: "-"))
            magnitude = -magnitude
        }
        append(decimal: magnitude / power)
        var fraction = magnitude % power
        guard fraction != 0 else { return }
        var digits = places
        while fraction % 10 == 0 {
            fraction /= 10
            digits -= 1
        }
        bytes.append(UInt8(ascii: "."))
        let start = bytes.count
        bytes.append(contentsOf: repeatElement(0x30, count: digits))
        var index = bytes.count - 1
        while fraction > 0 {
            bytes[index] = 0x30 + UInt8(fraction % 10)
            fraction /= 10
            index -= 1
        }
        assert(index >= start - 1)
    }

    static let powersOfTen: [Int64] = (0...12).map { exponent in
        (0..<exponent).reduce(Int64(1)) { result, _ in result * 10 }
    }
}

/// `text` as a JSON string literal, quotes included.
func jsonString(_ text: String) -> String {
    var result = "\""
    for scalar in text.unicodeScalars {
        switch scalar {
        case "\"": result += "\\\""
        case "\\": result += "\\\\"
        case "\n": result += "\\n"
        case "\r": result += "\\r"
        case "\t": result += "\\t"
        case _ where scalar.value < 0x20:
            let hex = String(scalar.value, radix: 16)
            result += "\\u" + String(repeating: "0", count: 4 - hex.count) + hex
        default: result.unicodeScalars.append(scalar)
        }
    }
    return result + "\""
}

/// `text` escaped for XML character data and attribute values. Characters XML 1.0 forbids
/// (most C0 controls) are dropped.
func xmlEscaped(_ text: String) -> String {
    var result = ""
    for scalar in text.unicodeScalars {
        switch scalar {
        case "&": result += "&amp;"
        case "<": result += "&lt;"
        case ">": result += "&gt;"
        case "\"": result += "&quot;"
        case "'": result += "&apos;"
        case "\t", "\n", "\r": result.unicodeScalars.append(scalar)
        case _ where scalar.value < 0x20 || scalar.value == 0xFFFE || scalar.value == 0xFFFF: continue
        default: result.unicodeScalars.append(scalar)
        }
    }
    return result
}

/// A Float as a JSON number that reads back as exactly the same Float (it goes through Double,
/// whose shortest form is exact for every Float).
func jsonNumber(_ value: Float) -> String {
    let double = Double(value)
    if double == double.rounded(), double.magnitude < 1e15 { return String(Int64(double)) }
    return String(describing: double)
}
