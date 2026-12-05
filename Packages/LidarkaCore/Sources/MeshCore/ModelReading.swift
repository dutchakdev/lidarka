import Foundation

/// What a model file holds after reading.
public enum ImportedGeometry: Equatable, Sendable {
    case mesh(TriangleMesh)
    case pointCloud(PointCloud)
}

/// Why a reader refused a file. The strings are short, stable English reasons for logs and tests,
/// not UI copy: the app maps the cases to its own text.
public enum ModelReadError: Error, Equatable, Sendable {
    /// The bytes are not this format (wrong magic / structure).
    case unrecognizedFormat
    /// Truncated or inconsistent; a short stable English reason for logs (not UI copy).
    case malformed(String)
    /// A valid file using a feature we don't read, e.g. "draco", "meshopt", "external-buffer",
    /// "quantization", "lines", "points", "sparse".
    case unsupported(String)
    /// No triangles (or, for a point cloud, no points).
    case empty
}

/// Bounds-checked reads over raw bytes. `has` guards every access; the loads themselves are
/// unchecked, so callers check first (once per record in hot loops).
struct ByteView {
    let raw: UnsafeRawBufferPointer

    init(_ raw: UnsafeRawBufferPointer) {
        self.raw = raw
    }

    var count: Int { raw.count }

    /// `length` bytes at `offset` exist (overflow-safe).
    func has(_ offset: Int, _ length: Int) -> Bool {
        offset >= 0 && length >= 0 && offset <= raw.count && length <= raw.count - offset
    }

    func u8(_ offset: Int) -> UInt8 { raw[offset] }

    func le16(_ offset: Int) -> UInt16 { UInt16(littleEndian: raw.loadUnaligned(fromByteOffset: offset, as: UInt16.self)) }
    func le32(_ offset: Int) -> UInt32 { UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: offset, as: UInt32.self)) }
    func le64(_ offset: Int) -> UInt64 { UInt64(littleEndian: raw.loadUnaligned(fromByteOffset: offset, as: UInt64.self)) }
    func be16(_ offset: Int) -> UInt16 { UInt16(bigEndian: raw.loadUnaligned(fromByteOffset: offset, as: UInt16.self)) }
    func be32(_ offset: Int) -> UInt32 { UInt32(bigEndian: raw.loadUnaligned(fromByteOffset: offset, as: UInt32.self)) }
    func be64(_ offset: Int) -> UInt64 { UInt64(bigEndian: raw.loadUnaligned(fromByteOffset: offset, as: UInt64.self)) }
    func leFloat(_ offset: Int) -> Float { Float(bitPattern: le32(offset)) }

    /// The bytes in `offset..<offset + length` as an array (checked).
    func bytes(_ offset: Int, _ length: Int) throws -> [UInt8] {
        guard has(offset, length) else { throw ModelReadError.malformed("out of bounds") }
        return [UInt8](UnsafeRawBufferPointer(rebasing: raw[offset..<offset + length]))
    }

    /// The bytes start with `prefix`.
    func starts(with prefix: String, at offset: Int = 0) -> Bool {
        let utf8 = Array(prefix.utf8)
        guard has(offset, utf8.count) else { return false }
        for (index, byte) in utf8.enumerated() where raw[offset + index] != byte { return false }
        return true
    }
}

/// ASCII number parsing for the text formats (ASCII STL, ASCII PLY): locale-independent, no
/// `String` per token. Accepts `[+-]digits[.digits][(e|E)[+-]digits]`, plus `nan` and `inf`.
enum ASCIINumber {
    static func isSpace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D || byte == 0x0B || byte == 0x0C
    }

    /// The value of `bytes[start..<end]`, or nil when it is not a number.
    static func parse(_ bytes: UnsafeRawBufferPointer, _ start: Int, _ end: Int) -> Double? {
        var index = start
        guard index < end else { return nil }
        var negative = false
        if bytes[index] == UInt8(ascii: "-") || bytes[index] == UInt8(ascii: "+") {
            negative = bytes[index] == UInt8(ascii: "-")
            index += 1
        }
        guard index < end else { return nil }
        // nan, inf, infinity (any case)
        let first = bytes[index] | 0x20
        if first == UInt8(ascii: "n") || first == UInt8(ascii: "i") {
            var word = ""
            for position in index..<end { word.unicodeScalars.append(Unicode.Scalar(bytes[position] | 0x20)) }
            switch word {
            case "nan": return .nan
            case "inf", "infinity": return negative ? -.infinity : .infinity
            default: return nil
            }
        }
        var mantissa: UInt64 = 0
        var exponent = 0
        var digits = 0
        var sawDigit = false
        while index < end, bytes[index] >= 0x30, bytes[index] <= 0x39 {
            sawDigit = true
            if digits < 19 {
                mantissa = mantissa * 10 + UInt64(bytes[index] - 0x30)
                if mantissa != 0 { digits += 1 }
            } else {
                exponent += 1
            }
            index += 1
        }
        if index < end, bytes[index] == UInt8(ascii: ".") {
            index += 1
            while index < end, bytes[index] >= 0x30, bytes[index] <= 0x39 {
                sawDigit = true
                if digits < 19 {
                    mantissa = mantissa * 10 + UInt64(bytes[index] - 0x30)
                    if mantissa != 0 { digits += 1 }
                    exponent -= 1
                }
                index += 1
            }
        }
        guard sawDigit else { return nil }
        if index < end, bytes[index] | 0x20 == UInt8(ascii: "e") {
            index += 1
            var exponentNegative = false
            if index < end, bytes[index] == UInt8(ascii: "-") || bytes[index] == UInt8(ascii: "+") {
                exponentNegative = bytes[index] == UInt8(ascii: "-")
                index += 1
            }
            var value = 0
            var sawExponentDigit = false
            while index < end, bytes[index] >= 0x30, bytes[index] <= 0x39 {
                sawExponentDigit = true
                if value < 10_000 { value = value * 10 + Int(bytes[index] - 0x30) }
                index += 1
            }
            guard sawExponentDigit else { return nil }
            exponent += exponentNegative ? -value : value
        }
        guard index == end else { return nil }
        var result = Double(mantissa)
        if exponent != 0, mantissa != 0 {
            if exponent > 0 {
                result *= exponent < powersOfTen.count ? powersOfTen[exponent] : pow(10, Double(exponent))
            } else {
                result /= -exponent < powersOfTen.count ? powersOfTen[-exponent] : pow(10, Double(-exponent))
            }
        }
        return negative ? -result : result
    }

    private static let powersOfTen: [Double] = (0...22).map { exponent in
        (0..<exponent).reduce(1.0) { value, _ in value * 10 }
    }
}

/// Turns reader output into a valid `TriangleMesh`: triangles that touch a non-finite position
/// are dropped (and the vertices nothing uses any more), normals or UVs with a non-finite value
/// are dropped as a whole. Indices must already be in range.
func makeImportedMesh(
    positions: [SIMD3<Float>],
    indices: [UInt32],
    normals: [SIMD3<Float>]?,
    uvs: [SIMD2<Float>]?,
    material: MeshMaterial?
) throws -> TriangleMesh {
    guard indices.count % 3 == 0, indices.allSatisfy({ Int($0) < positions.count }) else {
        throw ModelReadError.malformed("index out of range")
    }
    var positions = positions
    var indices = indices
    var normals = normals.flatMap { $0.allSatisfy(isFinite) ? $0 : nil }
    var uvs = uvs.flatMap { $0.allSatisfy(isFinite) ? $0 : nil }

    if !positions.allSatisfy(isFinite) {
        var kept: [UInt32] = []
        kept.reserveCapacity(indices.count)
        for triangle in stride(from: 0, to: indices.count, by: 3) {
            let corners = indices[triangle..<triangle + 3]
            if corners.allSatisfy({ isFinite(positions[Int($0)]) }) { kept += corners }
        }
        // Renumber the vertices still used, in order of first use.
        var remap = [Int](repeating: -1, count: positions.count)
        var order: [Int] = []
        for index in kept where remap[Int(index)] < 0 {
            remap[Int(index)] = order.count
            order.append(Int(index))
        }
        indices = kept.map { UInt32(remap[Int($0)]) }
        positions = order.map { positions[$0] }
        normals = normals.map { values in order.map { values[$0] } }
        uvs = uvs.map { values in order.map { values[$0] } }
    }
    guard !indices.isEmpty else { throw ModelReadError.empty }
    return TriangleMesh(unchecked: positions, indices: indices, normals: normals, uvs: uvs, material: material)
}

func isFinite(_ vector: SIMD3<Float>) -> Bool {
    vector.x.isFinite && vector.y.isFinite && vector.z.isFinite
}

func isFinite(_ vector: SIMD2<Float>) -> Bool {
    vector.x.isFinite && vector.y.isFinite
}
