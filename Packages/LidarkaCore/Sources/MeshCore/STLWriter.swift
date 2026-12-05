import Foundation

/// Writes binary STL, the format slicers expect for 3D printing.
///
/// Layout (little-endian): an 80-byte header, a UInt32 triangle count, then per triangle the
/// normal and three corners as Float32 triples and a UInt16 attribute count (0): 50 bytes each.
/// STL has no units; slicers read millimeters, hence `scale` (1000 turns meters into mm).
public enum STLWriter {
    public static let headerLength = 80
    public static let bytesPerTriangle = 50

    public static func binary(_ mesh: TriangleMesh, scale: Float = 1, header: String = "Lidarka binary STL") -> Data {
        var data = Data(capacity: headerLength + 4 + mesh.triangleCount * bytesPerTriangle)

        // The header must not start with "solid": readers would take the file for ASCII STL.
        var headerBytes = Array(header.utf8.prefix(headerLength))
        if headerBytes.starts(with: Array("solid".utf8)) {
            headerBytes = Array("binary ".utf8) + headerBytes.prefix(headerLength - 7)
        }
        headerBytes += Array(repeating: 0, count: headerLength - headerBytes.count)
        data.append(contentsOf: headerBytes)

        appendLittleEndian(UInt32(mesh.triangleCount), to: &data)
        for index in 0..<mesh.triangleCount {
            let (a, b, c) = mesh.triangle(index)
            let normal = faceNormal(a, b, c)
            for vector in [normal, a * scale, b * scale, c * scale] {
                appendLittleEndian(vector.x.bitPattern, to: &data)
                appendLittleEndian(vector.y.bitPattern, to: &data)
                appendLittleEndian(vector.z.bitPattern, to: &data)
            }
            appendLittleEndian(UInt16(0), to: &data)
        }
        return data
    }

    private static func appendLittleEndian<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }
}
