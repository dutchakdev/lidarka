import Foundation

/// Reads STL, binary and ASCII. The numbers come back as stored: STL has no units (slicers read
/// millimetres), so the caller decides the scale.
///
/// The result is unindexed, three vertices per triangle, with the face normal computed from the
/// corners (files often store zero normals) on each vertex: the viewer shows the facets flat, as
/// slicers do. Degenerate and non-finite triangles are dropped.
///
/// Binary is recognised by its size (84 + 50 × count bytes) even when the header starts with
/// «solid», as many exporters write; ASCII by `solid … facet … vertex`. A polygon loop with more
/// than three vertices (non-standard, but seen) is fan-triangulated.
public enum STLReader {
    public static func read(_ data: Data) throws -> TriangleMesh {
        try data.withUnsafeBytes { raw in
            let bytes = ByteView(raw)
            if bytes.count >= 84 {
                let count = Int(bytes.le32(80))
                let (size, overflow) = count.multipliedReportingOverflow(by: STLWriter.bytesPerTriangle)
                if !overflow, size == bytes.count - 84 {
                    return try binary(bytes, count: count)
                }
            }
            if looksLikeASCII(bytes) {
                return try ascii(bytes)
            }
            // Binary with trailing bytes (some exporters pad the file).
            if bytes.count >= 84 {
                let count = Int(bytes.le32(80))
                let (size, overflow) = count.multipliedReportingOverflow(by: STLWriter.bytesPerTriangle)
                if !overflow, count > 0, size < bytes.count - 84 {
                    return try binary(bytes, count: count)
                }
            }
            throw ModelReadError.unrecognizedFormat
        }
    }

    private static func binary(_ bytes: ByteView, count: Int) throws -> TriangleMesh {
        var builder = Builder(capacity: count)
        for triangle in 0..<count {
            let base = 84 + triangle * STLWriter.bytesPerTriangle + 12  // skip the stored normal
            func corner(_ index: Int) -> SIMD3<Float> {
                let offset = base + index * 12
                return SIMD3(bytes.leFloat(offset), bytes.leFloat(offset + 4), bytes.leFloat(offset + 8))
            }
            builder.add(corner(0), corner(1), corner(2))
        }
        return try builder.mesh()
    }

    /// `solid` (any case, after optional whitespace) and a `facet` within the first kilobytes.
    private static func looksLikeASCII(_ bytes: ByteView) -> Bool {
        var start = 0
        while start < bytes.count, ASCIINumber.isSpace(bytes.u8(start)) { start += 1 }
        guard bytes.has(start, 5) else { return false }
        let word = (0..<5).map { bytes.u8(start + $0) | 0x20 }
        guard word == Array("solid".utf8) else { return false }
        let window = min(bytes.count, start + 4096)
        let facet = Array("facet".utf8)
        var index = start + 5
        while index + facet.count <= window {
            if (0..<facet.count).allSatisfy({ bytes.u8(index + $0) | 0x20 == facet[$0] }) { return true }
            index += 1
        }
        // `solid name` then `endsolid`: an empty ASCII file.
        let endsolid = Array("endsolid".utf8)
        index = start + 5
        while index + endsolid.count <= window {
            if (0..<endsolid.count).allSatisfy({ bytes.u8(index + $0) | 0x20 == endsolid[$0] }) { return true }
            index += 1
        }
        return false
    }

    private static func ascii(_ bytes: ByteView) throws -> TriangleMesh {
        var builder = Builder(capacity: bytes.count / 200)
        var loop: [SIMD3<Float>] = []
        var tokenStart = 0
        var index = 0
        let count = bytes.count

        func flush() {
            if loop.count >= 3 {
                for corner in 1..<loop.count - 1 { builder.add(loop[0], loop[corner], loop[corner + 1]) }
            }
            loop.removeAll(keepingCapacity: true)
        }
        /// The next whitespace-separated token as a byte range, or nil at the end.
        func nextToken() -> Range<Int>? {
            while index < count, ASCIINumber.isSpace(bytes.u8(index)) { index += 1 }
            guard index < count else { return nil }
            tokenStart = index
            while index < count, !ASCIINumber.isSpace(bytes.u8(index)) { index += 1 }
            return tokenStart..<index
        }
        func matches(_ token: Range<Int>, _ word: [UInt8]) -> Bool {
            token.count == word.count && (0..<word.count).allSatisfy { bytes.u8(token.lowerBound + $0) | 0x20 == word[$0] }
        }

        let vertex = Array("vertex".utf8), facet = Array("facet".utf8)
        let endloop = Array("endloop".utf8), endfacet = Array("endfacet".utf8)
        while let token = nextToken() {
            if matches(token, vertex) {
                var values = SIMD3<Float>()
                for axis in 0..<3 {
                    guard let number = nextToken(),
                          let value = ASCIINumber.parse(bytes.raw, number.lowerBound, number.upperBound)
                    else { throw ModelReadError.malformed("stl vertex") }
                    values[axis] = Float(value)
                }
                loop.append(values)
            } else if matches(token, facet) || matches(token, endloop) || matches(token, endfacet) {
                flush()
            }
        }
        flush()
        return try builder.mesh()
    }

    /// Collects triangles as flat-shaded, unindexed vertices.
    private struct Builder {
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []

        init(capacity: Int) {
            positions.reserveCapacity(capacity * 3)
            normals.reserveCapacity(capacity * 3)
        }

        mutating func add(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>) {
            guard isFinite(a), isFinite(b), isFinite(c) else { return }
            let normal = faceNormal(a, b, c)
            guard normal != .zero, isFinite(normal) else { return }
            positions.append(a)
            positions.append(b)
            positions.append(c)
            normals.append(normal)
            normals.append(normal)
            normals.append(normal)
        }

        func mesh() throws -> TriangleMesh {
            guard !positions.isEmpty else { throw ModelReadError.empty }
            guard positions.count <= Int(UInt32.max) else { throw ModelReadError.unsupported("too-many-vertices") }
            return TriangleMesh(
                unchecked: positions, indices: Array(0..<UInt32(positions.count)),
                normals: normals, uvs: nil, material: nil)
        }
    }
}
