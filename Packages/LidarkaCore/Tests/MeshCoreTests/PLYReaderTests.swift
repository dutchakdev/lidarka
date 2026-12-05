import Foundation
import Testing
@testable import MeshCore

@Suite("PLY reader")
struct PLYReaderTests {
    static func mesh(_ geometry: ImportedGeometry) throws -> TriangleMesh {
        guard case .mesh(let mesh) = geometry else { throw ReaderError.unexpected("not a mesh: \(geometry)") }
        return mesh
    }

    static func cloud(_ geometry: ImportedGeometry) throws -> PointCloud {
        guard case .pointCloud(let cloud) = geometry else { throw ReaderError.unexpected("not a point cloud") }
        return cloud
    }

    @Test func meshRoundTrip() throws {
        let cube = try Fixtures.cube()
        let mesh = try Self.mesh(PLYReader.read(PLYWriter.binary(cube, comments: ["units m", "up axis Y"])))
        #expect(mesh.positions == cube.positions)
        #expect(mesh.indices == cube.indices)
        #expect(mesh.normals == cube.normals)
        #expect(mesh.uvs == nil && mesh.material == nil)  // the writer keeps PLY geometry-only
    }

    @Test func pointCloudRoundTrip() throws {
        let cloud = try PointCloud(
            positions: [[0, 0, 0], [0.1, 0.2, 0.3], [-1, 2, -3]],
            colors: [[255, 0, 0], [0, 128, 0], [1, 2, 3]],
            normals: [[0, 1, 0], [1, 0, 0], [0, 0, -1]])
        #expect(try Self.cloud(PLYReader.read(PLYWriter.binary(cloud))) == cloud)
        let bare = try PointCloud(positions: [[1, 2, 3]])
        #expect(try Self.cloud(PLYReader.read(PLYWriter.binary(bare))) == bare)
    }

    @Test func largeMeshRoundTrip() throws {
        let sphere = try Fixtures.bumpySphere(rings: 150, segments: 300)
        let start = Date()
        let mesh = try Self.mesh(PLYReader.read(PLYWriter.binary(sphere)))
        #expect(mesh.triangleCount == sphere.triangleCount && mesh.positions == sphere.positions)
        #expect(Date().timeIntervalSince(start) < 20)
    }

    @Test func asciiWithQuadsCRLFAndExtraElements() throws {
        let text = "ply\r\nformat ascii 1.0\r\ncomment made by hand\r\nobj_info scanner 1\n"
            + "element vertex 8\nproperty float x\nproperty float y\nproperty float z\n"
            + "property uchar red\nproperty uchar green\nproperty uchar blue\nproperty float s\nproperty float t\n"
            + "element material 2\nproperty list uchar float weights\nproperty int id\n"
            + "element face 6\nproperty list uchar int vertex_indices\n"
            + "element edge 2\nproperty int vertex1\nproperty int vertex2\n"
            + "end_header\r\n"
            + """
            0 0 0 255 0 0 0 0
            1 0 0 255 0 0 1 0
            1 1 0 255 0 0 1 1
            0 1 0 255 0 0 0 1
            0 0 1 0 0 255 0 0
            1 0 1 0 0 255 1 0
            1 1 1 0 0 255 1 1
            0 1 1 0 0 255 0 1
            3 0.5 0.25 1 7
            0 8
            4 0 3 2 1
            4 4 5 6 7
            4 0 1 5 4
            4 1 2 6 5
            4 2 3 7 6
            4 3 0 4 7
            0 1
            1 2

            """
        let mesh = try Self.mesh(PLYReader.read(Data(text.utf8)))
        #expect(mesh.vertexCount == 8 && mesh.triangleCount == 12)
        #expect(mesh.indices.prefix(6) == [0, 3, 2, 0, 2, 1])
        #expect(mesh.uvs?[6] == SIMD2(1, 1))
        #expect(mesh.normals == nil)
        #expect(Fixtures.signedVolume(mesh) > 0)
    }

    @Test func bigEndianDoublesWithIntListCounts() throws {
        var bytes = Bytes(bigEndian: true)
        bytes.text("ply\nformat binary_big_endian 1.0\n"
            + "element vertex 4\nproperty double x\nproperty double y\nproperty double z\n"
            + "property float nx\nproperty float ny\nproperty float nz\n"
            + "element face 1\nproperty list int uint vertex_index\nproperty uchar flags\n"
            + "end_header\n")
        let points: [SIMD3<Double>] = [[0, 0, 0], [0.25, 0, 0], [0.25, 0.5, 0], [0, 0.5, 0]]
        for point in points {
            bytes.f64(point.x); bytes.f64(point.y); bytes.f64(point.z)
            bytes.f32(0); bytes.f32(0); bytes.f32(1)
        }
        bytes.i32(4)
        for index: UInt32 in [0, 1, 2, 3] { bytes.u32(index) }
        bytes.u8(7)
        let mesh = try Self.mesh(PLYReader.read(bytes.data))
        #expect(mesh.positions == points.map { SIMD3<Float>(Float($0.x), Float($0.y), Float($0.z)) })
        #expect(mesh.indices == [0, 1, 2, 0, 2, 3])
        #expect(mesh.normals == Array(repeating: SIMD3(0, 0, 1), count: 4))
    }

    @Test func littleEndianSkipsUnknownPropertiesAndElements() throws {
        var bytes = Bytes(bigEndian: false)
        bytes.text("ply\nformat binary_little_endian 1.0\ncomment MeshLab-style extras\n"
            + "element vertex 3\nproperty float x\nproperty float y\nproperty float z\n"
            + "property float confidence\nproperty uchar intensity\nproperty list uchar short extra\n"
            + "property ushort red\nproperty ushort green\nproperty ushort blue\n"
            + "element face 1\nproperty list uchar uint vertex_indices\nproperty list uchar float texcoord\n"
            + "element material 2\nproperty char a\nproperty double b\n"
            + "end_header\n")
        for (index, point) in ([[0, 0, 0], [1, 0, 0], [0, 1, 0]] as [SIMD3<Float>]).enumerated() {
            bytes.f32(point.x); bytes.f32(point.y); bytes.f32(point.z)
            bytes.f32(0.9)
            bytes.u8(200)
            bytes.u8(UInt8(index)); for _ in 0..<index { bytes.i16(-5) }
            bytes.u16(65535); bytes.u16(0); bytes.u16(257)
        }
        bytes.u8(3); bytes.u32(0); bytes.u32(1); bytes.u32(2)
        bytes.u8(6); for value: Float in [0, 0, 1, 0, 0, 1] { bytes.f32(value) }
        bytes.u8(1); bytes.f64(2); bytes.u8(3); bytes.f64(4)
        let mesh = try Self.mesh(PLYReader.read(bytes.data))
        #expect(mesh.positions == [[0, 0, 0], [1, 0, 0], [0, 1, 0]])
        #expect(mesh.indices == [0, 1, 2])
        #expect(mesh.uvs == nil)  // per-corner texcoord lists are not read
    }

    @Test func asciiPointCloudWithFloatColorsAndANaNPoint() throws {
        let text = """
            ply
            format ascii 1.0
            element vertex 3
            property float x
            property float y
            property float z
            property float nx
            property float ny
            property float nz
            property float red
            property float green
            property float blue
            property float alpha
            end_header
            0 0 0 0 1 0 1 0.5 0 1
            nan 0 0 0 1 0 1 1 1 1
            1e-3 -2.5E2 +3 1 0 0 0 0 0.2 1
            """
        let cloud = try Self.cloud(PLYReader.read(Data(text.utf8)))
        #expect(cloud.positions == [[0, 0, 0], [0.001, -250, 3]])
        #expect(cloud.colors == [[255, 128, 0], [0, 0, 51]])
        #expect(cloud.normals == [[0, 1, 0], [1, 0, 0]])
    }

    @Test func refusals() throws {
        let header = "ply\nformat ascii 1.0\nelement vertex 3\nproperty float x\nproperty float y\nproperty float z\n"
        #expect(throws: ModelReadError.malformed("index out of range")) {
            try PLYReader.read(Data((header + "element face 1\nproperty list uchar int vertex_indices\nend_header\n0 0 0\n1 0 0\n0 1 0\n3 0 1 9\n").utf8))
        }
        #expect(throws: ModelReadError.empty) {
            try PLYReader.read(Data((header + "element face 1\nproperty list uchar int vertex_indices\nend_header\n0 0 0\n1 0 0\n0 1 0\n2 0 1\n").utf8))
        }
        #expect(throws: ModelReadError.empty) {
            try PLYReader.read(Data("ply\nformat ascii 1.0\nelement vertex 0\nproperty float x\nend_header\n".utf8))
        }
        #expect(throws: ModelReadError.malformed("ply data truncated")) {
            try PLYReader.read(Data("ply\nformat binary_little_endian 1.0\nelement vertex 4000000000\nproperty float x\nproperty float y\nproperty float z\nend_header\n\0\0\0\0".utf8))
        }
        #expect(throws: ModelReadError.malformed("ply data truncated")) {
            try PLYReader.read(Data((header.replacingOccurrences(of: "vertex 3", with: "vertex 3000000000") + "end_header\n1 2 3\n").utf8))
        }
        #expect(throws: ModelReadError.malformed("ply no format")) {
            try PLYReader.read(Data("ply\nelement vertex 0\nend_header\n".utf8))
        }
        #expect(throws: ModelReadError.malformed("ply header")) { try PLYReader.read(Data("ply\nformat ascii 1.0\n".utf8)) }
        #expect(throws: ModelReadError.unsupported("ply-encoding")) {
            try PLYReader.read(Data("ply\nformat binary_middle_endian 1.0\nend_header\n".utf8))
        }
        #expect(throws: ModelReadError.malformed("ply vertex without x y z")) {
            try PLYReader.read(Data("ply\nformat ascii 1.0\nelement vertex 1\nproperty float a\nend_header\n1\n".utf8))
        }
        #expect(throws: ModelReadError.unrecognizedFormat) { try PLYReader.read(Data("solid x\n".utf8)) }
        #expect(throws: ModelReadError.unrecognizedFormat) { try PLYReader.read(Data()) }
    }

    @Test func truncatedFilesNeverCrash() throws {
        let binary = PLYWriter.binary(try Fixtures.cube())
        for length in 0..<binary.count {
            _ = try? PLYReader.read(binary.prefix(length))
        }
        let ascii = Data("ply\nformat ascii 1.0\nelement vertex 3\nproperty float x\nproperty float y\nproperty float z\nelement face 1\nproperty list uchar int vertex_indices\nend_header\n0 0 0\n1 0 0\n0 1 0\n3 0 1 2\n".utf8)
        for length in 0..<ascii.count {
            _ = try? PLYReader.read(ascii.prefix(length))
        }
        for index in stride(from: 0, to: binary.count, by: 7) {
            var damaged = binary
            damaged[index] ^= 0xFF
            _ = try? PLYReader.read(damaged)
        }
    }
}

/// Builds binary test files in either byte order.
struct Bytes {
    var data = Data()
    let bigEndian: Bool

    init(bigEndian: Bool) {
        self.bigEndian = bigEndian
    }

    mutating func text(_ value: String) { data.append(contentsOf: Array(value.utf8)) }
    mutating func u8(_ value: UInt8) { data.append(value) }
    mutating func i16(_ value: Int16) { integer(UInt16(bitPattern: value)) }
    mutating func u16(_ value: UInt16) { integer(value) }
    mutating func i32(_ value: Int32) { integer(UInt32(bitPattern: value)) }
    mutating func u32(_ value: UInt32) { integer(value) }
    mutating func f32(_ value: Float) { integer(value.bitPattern) }
    mutating func f64(_ value: Double) { integer(value.bitPattern) }

    private mutating func integer<T: FixedWidthInteger>(_ value: T) {
        withUnsafeBytes(of: bigEndian ? value.bigEndian : value.littleEndian) { data.append(contentsOf: $0) }
    }
}
