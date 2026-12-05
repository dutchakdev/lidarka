import Foundation

/// Reads PLY 1.0: `ascii`, `binary_little_endian` and `binary_big_endian`, every scalar type
/// (`char`…`double` and the `int8`…`float64` aliases).
///
/// - `vertex`: `x y z`; optional `nx ny nz`; colours `red green blue` (or `diffuse_*`; integers
///   are 0–255, floats 0–1); UVs as `s t`, `u v`, `texture_u texture_v` or `texture_s texture_t`.
/// - `face`: the `vertex_indices` (or `vertex_index`) list of any count and index type; polygons
///   are fan-triangulated.
/// - Every other element and property (edges, materials, per-face `texcoord` lists, alpha,
///   confidence…) is skipped, correctly in every encoding.
///
/// Faces present → `.mesh` with normals and UVs when the vertices carry them; vertex colours are
/// dropped for meshes (`TriangleMesh` has no colour attribute). No faces → `.pointCloud` with
/// colours and normals when present; non-finite points are dropped.
public enum PLYReader {
    public static func read(_ data: Data) throws -> ImportedGeometry {
        try data.withUnsafeBytes { raw in
            let bytes = ByteView(raw)
            let header = try Header(bytes)
            var content = Content()
            switch header.encoding {
            case .ascii:
                var source = ASCIISource(bytes: bytes, position: header.payloadOffset)
                try content.read(header.elements, from: &source)
            case .binaryLittleEndian:
                var source = BinarySource(bytes: bytes, position: header.payloadOffset, bigEndian: false)
                try content.read(header.elements, from: &source)
            case .binaryBigEndian:
                var source = BinarySource(bytes: bytes, position: header.payloadOffset, bigEndian: true)
                try content.read(header.elements, from: &source)
            }
            return try content.geometry()
        }
    }

    // MARK: Header

    enum Scalar {
        case int8, uint8, int16, uint16, int32, uint32, float32, float64

        init?(_ name: Substring) {
            switch name {
            case "char", "int8": self = .int8
            case "uchar", "uint8": self = .uint8
            case "short", "int16": self = .int16
            case "ushort", "uint16": self = .uint16
            case "int", "int32": self = .int32
            case "uint", "uint32": self = .uint32
            case "float", "float32": self = .float32
            case "double", "float64": self = .float64
            default: return nil
            }
        }

        var size: Int {
            switch self {
            case .int8, .uint8: 1
            case .int16, .uint16: 2
            case .int32, .uint32, .float32: 4
            case .float64: 8
            }
        }

        var isFloat: Bool { self == .float32 || self == .float64 }
    }

    struct Property {
        var name: Substring
        var type: Scalar
        /// The count type of a list property; nil for a scalar.
        var listCount: Scalar?
    }

    struct Element {
        var name: Substring
        var count: Int
        var properties: [Property] = []

        /// Bytes per record in binary when it has no lists; the minimum otherwise.
        var minimumBinarySize: Int {
            properties.reduce(0) { $0 + ($1.listCount?.size ?? $1.type.size) }
        }

        var hasLists: Bool { properties.contains { $0.listCount != nil } }
    }

    enum Encoding {
        case ascii, binaryLittleEndian, binaryBigEndian
    }

    struct Header {
        var encoding: Encoding
        var elements: [Element]
        var payloadOffset: Int

        init(_ bytes: ByteView) throws {
            guard bytes.starts(with: "ply\n") || bytes.starts(with: "ply\r\n") else {
                throw ModelReadError.unrecognizedFormat
            }
            var encoding: Encoding?
            var elements: [Element] = []
            var lineStart = 0
            let limit = min(bytes.count, 1 << 20)
            while lineStart < limit {
                var lineEnd = lineStart
                while lineEnd < bytes.count, bytes.u8(lineEnd) != 0x0A { lineEnd += 1 }
                guard lineEnd < bytes.count else { break }
                let line = String(decoding: UnsafeRawBufferPointer(rebasing: bytes.raw[lineStart..<lineEnd]), as: UTF8.self)
                let words = line.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\r" })
                lineStart = lineEnd + 1
                guard let keyword = words.first else { continue }
                switch keyword {
                case "format":
                    guard words.count >= 2 else { throw ModelReadError.malformed("ply format") }
                    switch words[1] {
                    case "ascii": encoding = .ascii
                    case "binary_little_endian": encoding = .binaryLittleEndian
                    case "binary_big_endian": encoding = .binaryBigEndian
                    default: throw ModelReadError.unsupported("ply-encoding")
                    }
                case "element":
                    guard words.count >= 3, let count = Int(words[2]), count >= 0 else {
                        throw ModelReadError.malformed("ply element")
                    }
                    elements.append(Element(name: words[1], count: count))
                case "property":
                    guard !elements.isEmpty else { throw ModelReadError.malformed("ply property before element") }
                    if words.count >= 5, words[1] == "list" {
                        guard let count = Scalar(words[2]), !count.isFloat, let item = Scalar(words[3]) else {
                            throw ModelReadError.malformed("ply list type")
                        }
                        elements[elements.count - 1].properties.append(Property(name: words[4], type: item, listCount: count))
                    } else {
                        guard words.count >= 3, let type = Scalar(words[1]) else {
                            throw ModelReadError.malformed("ply property type")
                        }
                        elements[elements.count - 1].properties.append(Property(name: words[2], type: type, listCount: nil))
                    }
                case "end_header":
                    guard let encoding else { throw ModelReadError.malformed("ply no format") }
                    self.encoding = encoding
                    self.elements = elements
                    self.payloadOffset = lineStart
                    return
                default:
                    continue  // ply, comment, obj_info and anything newer
                }
            }
            throw ModelReadError.malformed("ply header")
        }
    }

    // MARK: Values

    /// Where values come from: binary records or ASCII tokens.
    protocol Source {
        /// Bytes left, to bound allocations a header's counts ask for.
        var remaining: Int { get }
        /// The smallest number of bytes one value takes.
        var minimumValueSize: Int { get }
        mutating func value(_ type: Scalar) throws -> Double
        mutating func skip(_ type: Scalar) throws
        /// Skips `count` records of a list-free element; false when the source cannot do it at once.
        mutating func skipRecords(_ count: Int, size: Int) throws -> Bool
    }

    struct BinarySource: Source {
        let bytes: ByteView
        var position: Int
        let bigEndian: Bool

        var remaining: Int { bytes.count - position }
        var minimumValueSize: Int { 1 }

        mutating func value(_ type: Scalar) throws -> Double {
            let size = type.size
            guard size <= bytes.count - position else { throw ModelReadError.malformed("ply data truncated") }
            defer { position += size }
            switch type {
            case .int8: return Double(Int8(bitPattern: bytes.u8(position)))
            case .uint8: return Double(bytes.u8(position))
            case .int16: return Double(Int16(bitPattern: bigEndian ? bytes.be16(position) : bytes.le16(position)))
            case .uint16: return Double(bigEndian ? bytes.be16(position) : bytes.le16(position))
            case .int32: return Double(Int32(bitPattern: bigEndian ? bytes.be32(position) : bytes.le32(position)))
            case .uint32: return Double(bigEndian ? bytes.be32(position) : bytes.le32(position))
            case .float32: return Double(Float(bitPattern: bigEndian ? bytes.be32(position) : bytes.le32(position)))
            case .float64: return Double(bitPattern: bigEndian ? bytes.be64(position) : bytes.le64(position))
            }
        }

        mutating func skip(_ type: Scalar) throws {
            guard type.size <= bytes.count - position else { throw ModelReadError.malformed("ply data truncated") }
            position += type.size
        }

        mutating func skipRecords(_ count: Int, size: Int) throws -> Bool {
            let (total, overflow) = count.multipliedReportingOverflow(by: size)
            guard !overflow, total <= bytes.count - position else { throw ModelReadError.malformed("ply data truncated") }
            position += total
            return true
        }
    }

    struct ASCIISource: Source {
        let bytes: ByteView
        var position: Int

        var remaining: Int { bytes.count - position }
        var minimumValueSize: Int { 2 }  // a digit and a separator

        private mutating func token() throws -> (Int, Int) {
            while position < bytes.count, ASCIINumber.isSpace(bytes.u8(position)) { position += 1 }
            guard position < bytes.count else { throw ModelReadError.malformed("ply data truncated") }
            let start = position
            while position < bytes.count, !ASCIINumber.isSpace(bytes.u8(position)) { position += 1 }
            return (start, position)
        }

        mutating func value(_ type: Scalar) throws -> Double {
            let (start, end) = try token()
            guard let value = ASCIINumber.parse(bytes.raw, start, end) else { throw ModelReadError.malformed("ply number") }
            return value
        }

        mutating func skip(_ type: Scalar) throws {
            _ = try token()
        }

        mutating func skipRecords(_ count: Int, size: Int) throws -> Bool { false }
    }

    // MARK: Content

    private enum Role {
        case x, y, z, nx, ny, nz, red, green, blue, u, v, other

        init(_ name: Substring) {
            switch name {
            case "x": self = .x
            case "y": self = .y
            case "z": self = .z
            case "nx": self = .nx
            case "ny": self = .ny
            case "nz": self = .nz
            case "red", "diffuse_red": self = .red
            case "green", "diffuse_green": self = .green
            case "blue", "diffuse_blue": self = .blue
            case "s", "u", "texture_u", "texture_s": self = .u
            case "t", "v", "texture_v", "texture_t": self = .v
            default: self = .other
            }
        }
    }

    struct Content {
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var colors: [SIMD3<UInt8>] = []
        var uvs: [SIMD2<Float>] = []
        var hasNormals = false
        var hasColors = false
        var hasUVs = false
        var sawVertices = false
        var faceCount = 0
        var indices: [UInt32] = []

        mutating func read<S: Source>(_ elements: [Element], from source: inout S) throws {
            for element in elements {
                if element.name == "vertex", !sawVertices {
                    sawVertices = true
                    try readVertices(element, from: &source)
                } else if element.name == "face", faceCount == 0 {
                    faceCount = element.count
                    try readFaces(element, from: &source)
                } else {
                    try skip(element, from: &source)
                }
            }
        }

        /// How many records the bytes left could hold at most: a bound for `reserveCapacity`.
        private func capacity<S: Source>(_ element: Element, _ source: S) -> Int {
            let values = max(1, element.properties.count) * source.minimumValueSize
            return min(element.count, source.remaining / values + 1)
        }

        private mutating func readVertices<S: Source>(_ element: Element, from source: inout S) throws {
            guard element.count > 0 else { return }
            let roles = element.properties.map { $0.listCount == nil ? Role($0.name) : .other }
            let present = Set(roles)
            guard present.isSuperset(of: [.x, .y, .z]) else { throw ModelReadError.malformed("ply vertex without x y z") }
            hasNormals = present.isSuperset(of: [.nx, .ny, .nz])
            hasColors = present.isSuperset(of: [.red, .green, .blue])
            hasUVs = present.isSuperset(of: [.u, .v])
            let capacity = capacity(element, source)
            positions.reserveCapacity(capacity)
            if hasNormals { normals.reserveCapacity(capacity) }
            if hasColors { colors.reserveCapacity(capacity) }
            if hasUVs { uvs.reserveCapacity(capacity) }

            for _ in 0..<element.count {
                var position = SIMD3<Float>(), normal = SIMD3<Float>(), uv = SIMD2<Float>()
                var color = SIMD3<UInt8>()
                for (property, role) in zip(element.properties, roles) {
                    if let countType = property.listCount {
                        try skipList(countType: countType, itemType: property.type, from: &source)
                        continue
                    }
                    if role == .other {
                        try source.skip(property.type)
                        continue
                    }
                    let value = try source.value(property.type)
                    switch role {
                    case .x: position.x = Float(value)
                    case .y: position.y = Float(value)
                    case .z: position.z = Float(value)
                    case .nx: normal.x = Float(value)
                    case .ny: normal.y = Float(value)
                    case .nz: normal.z = Float(value)
                    case .red: color.x = Self.colorComponent(value, property.type)
                    case .green: color.y = Self.colorComponent(value, property.type)
                    case .blue: color.z = Self.colorComponent(value, property.type)
                    case .u: uv.x = Float(value)
                    case .v: uv.y = Float(value)
                    case .other: break
                    }
                }
                positions.append(position)
                if hasNormals { normals.append(normal) }
                if hasColors { colors.append(color) }
                if hasUVs { uvs.append(uv) }
            }
        }

        private mutating func readFaces<S: Source>(_ element: Element, from source: inout S) throws {
            guard element.count > 0 else { return }
            guard let listIndex = element.properties.firstIndex(where: {
                $0.listCount != nil && ($0.name == "vertex_indices" || $0.name == "vertex_index")
            }) else {
                throw ModelReadError.malformed("ply face without vertex_indices")
            }
            indices.reserveCapacity(capacity(element, source) * 3)
            var polygon: [UInt32] = []
            for _ in 0..<element.count {
                for (index, property) in element.properties.enumerated() {
                    guard let countType = property.listCount else {
                        try source.skip(property.type)
                        continue
                    }
                    guard index == listIndex else {
                        try skipList(countType: countType, itemType: property.type, from: &source)
                        continue
                    }
                    let count = try Self.count(source.value(countType))
                    polygon.removeAll(keepingCapacity: true)
                    for _ in 0..<count {
                        let value = try source.value(property.type)
                        guard value >= 0, value < 4_294_967_296, value == value.rounded() else {
                            throw ModelReadError.malformed("ply face index")
                        }
                        polygon.append(UInt32(value))
                    }
                    if polygon.count >= 3 {
                        for corner in 1..<polygon.count - 1 {
                            indices.append(polygon[0])
                            indices.append(polygon[corner])
                            indices.append(polygon[corner + 1])
                        }
                    }
                }
            }
        }

        private func skip<S: Source>(_ element: Element, from source: inout S) throws {
            if !element.hasLists, try source.skipRecords(element.count, size: element.minimumBinarySize) { return }
            for _ in 0..<element.count {
                for property in element.properties {
                    if let countType = property.listCount {
                        try skipList(countType: countType, itemType: property.type, from: &source)
                    } else {
                        try source.skip(property.type)
                    }
                }
            }
        }

        private func skipList<S: Source>(countType: Scalar, itemType: Scalar, from source: inout S) throws {
            let count = try Self.count(source.value(countType))
            if try source.skipRecords(count, size: itemType.size) { return }
            for _ in 0..<count { try source.skip(itemType) }
        }

        private static func count(_ value: Double) throws -> Int {
            guard value >= 0, value <= Double(Int32.max), value == value.rounded() else {
                throw ModelReadError.malformed("ply list count")
            }
            return Int(value)
        }

        /// 0–255 from an integer channel (16-bit ones scaled down) or a 0–1 float.
        private static func colorComponent(_ value: Double, _ type: Scalar) -> UInt8 {
            let scaled: Double = switch type {
            case .float32, .float64: value * 255
            case .int16, .uint16: value / 257
            default: value
            }
            guard scaled.isFinite else { return 0 }
            return UInt8(min(255, max(0, scaled.rounded())))
        }

        func geometry() throws -> ImportedGeometry {
            if faceCount > 0 {
                guard !indices.isEmpty else { throw ModelReadError.empty }
                guard positions.count <= Int(UInt32.max) else { throw ModelReadError.unsupported("too-many-vertices") }
                return .mesh(try makeImportedMesh(
                    positions: positions, indices: indices,
                    normals: hasNormals ? normals : nil, uvs: hasUVs ? uvs : nil, material: nil))
            }
            let kept = positions.indices.filter { isFinite(positions[$0]) }
            guard !kept.isEmpty else { throw ModelReadError.empty }
            let all = kept.count == positions.count
            var cloudNormals = hasNormals ? (all ? normals : kept.map { normals[$0] }) : nil
            if let values = cloudNormals, !values.allSatisfy(isFinite) { cloudNormals = nil }
            return .pointCloud(PointCloud(
                unchecked: all ? positions : kept.map { positions[$0] },
                colors: hasColors ? (all ? colors : kept.map { colors[$0] }) : nil,
                normals: cloudNormals))
        }
    }
}
