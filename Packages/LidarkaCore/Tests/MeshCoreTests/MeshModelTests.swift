import Foundation
import Testing
@testable import MeshCore

@Suite("Mesh attributes, materials and point clouds")
struct MeshModelTests {
    @Test func theOldInitialiserStillWorks() throws {
        let mesh = try TriangleMesh(positions: [[0, 0, 0], [1, 0, 0], [0, 1, 0]], indices: [0, 1, 2])
        #expect(mesh.normals == nil && mesh.uvs == nil && mesh.material == nil)
        #expect(mesh.vertexCount == 3 && mesh.triangleCount == 1)
    }

    @Test func refusesNormalsForADifferentVertexCount() {
        #expect(throws: MeshError.attributeCountMismatch(.normals, count: 2, vertexCount: 3)) {
            try TriangleMesh(positions: [[0, 0, 0], [1, 0, 0], [0, 1, 0]], indices: [0, 1, 2], normals: [[0, 0, 1], [0, 0, 1]])
        }
    }

    @Test func refusesUVsForADifferentVertexCount() {
        #expect(throws: MeshError.attributeCountMismatch(.uvs, count: 4, vertexCount: 3)) {
            try TriangleMesh(positions: [[0, 0, 0], [1, 0, 0], [0, 1, 0]], indices: [0, 1, 2], uvs: Array(repeating: [0, 0], count: 4))
        }
    }

    @Test func refusesNaNAndInfinity() {
        #expect(throws: MeshError.nonFiniteValue(.positions, index: 1)) {
            try TriangleMesh(positions: [[0, 0, 0], [.nan, 0, 0], [0, 1, 0]], indices: [0, 1, 2])
        }
        #expect(throws: MeshError.nonFiniteValue(.uvs, index: 2)) {
            try TriangleMesh(positions: [[0, 0, 0], [1, 0, 0], [0, 1, 0]], indices: [0, 1, 2], uvs: [[0, 0], [1, 0], [0, .infinity]])
        }
    }

    @Test func cubeFixtureIsClosedAndOutwardFacing() throws {
        let cube = try Fixtures.cube()
        #expect(cube.vertexCount == 24 && cube.triangleCount == 12)
        #expect(Fixtures.signedVolume(cube) > 0)
        for triangle in 0..<cube.triangleCount {
            let (a, b, c) = cube.triangle(triangle)
            let normals = try #require(cube.normals)
            #expect(faceNormal(a, b, c) == normals[Int(cube.indices[triangle * 3])])
        }
        let bounds = try #require(cube.bounds)
        #expect(bounds.min == [-0.05, 0, -0.05] && bounds.max == [0.05, 0.1, 0.05])
        #expect(bounds.center == [0, 0.05, 0])
    }

    @Test func sphereFixtureIsOutwardFacing() throws {
        let sphere = try Fixtures.bumpySphere(rings: 10, segments: 20)
        #expect(Fixtures.signedVolume(sphere) > 0)
        #expect(sphere.triangleCount == 2 * 10 * 20 - 2 * 20)
    }

    @Test func readsPNGSize() throws {
        let texture = try MeshTexture(encoded: Fixtures.png)
        #expect(texture.format == .png && texture.pixelWidth == 4 && texture.pixelHeight == 4)
        #expect(texture.format.fileExtension == "png" && texture.format.mimeType == "image/png")
    }

    @Test func readsJPEGSizeFromTheFrameHeader() throws {
        let texture = try MeshTexture(encoded: Fixtures.jpegHeader)
        #expect(texture.format == .jpeg && texture.pixelWidth == 640 && texture.pixelHeight == 480)
        #expect(texture.format.fileExtension == "jpg" && texture.maxPixelSide == 640)
    }

    @Test func refusesBytesThatAreNotTheDeclaredFormat() {
        #expect(throws: TextureError.signatureMismatch(.jpeg)) {
            try MeshTexture(data: Fixtures.png, format: .jpeg, pixelWidth: 4, pixelHeight: 4)
        }
        #expect(throws: TextureError.unrecognizedImage) { try MeshTexture(encoded: Data("GIF89a".utf8)) }
        #expect(throws: TextureError.invalidPixelSize(width: 0, height: 4)) {
            try MeshTexture(data: Fixtures.png, format: .png, pixelWidth: 0, pixelHeight: 4)
        }
    }

    @Test func pointCloudValidatesItsAttributes() throws {
        #expect(throws: MeshError.attributeCountMismatch(.colors, count: 1, vertexCount: 2)) {
            try PointCloud(positions: [[0, 0, 0], [1, 1, 1]], colors: [[255, 0, 0]])
        }
        let cloud = try PointCloud(positions: [[0, 0, 0], [1, 2, 3]], colors: [[255, 0, 0], [0, 255, 0]])
        #expect(cloud.count == 2 && cloud.bounds?.max == [1, 2, 3])
    }
}

@Suite("Number formatting")
struct ByteWriterTests {
    private func formatted(_ value: Float, places: Int) -> String {
        var writer = ByteWriter()
        writer.append(value, places: places)
        return writer.data.text
    }

    @Test func roundsAndTrimsTrailingZeros() {
        #expect(formatted(1.5, places: 6) == "1.5")
        #expect(formatted(2, places: 6) == "2")
        #expect(formatted(-0.25, places: 6) == "-0.25")
        #expect(formatted(0.1, places: 6) == "0.1")
        #expect(formatted(123.4567, places: 3) == "123.457")
        #expect(formatted(0.0000004, places: 6) == "0")
        #expect(formatted(-0.0000004, places: 6) == "0")
        #expect(formatted(-0.0, places: 6) == "0")
        #expect(formatted(0.000001, places: 6) == "0.000001")
        #expect(formatted(-1.25, places: 1) == "-1.3")
        #expect(formatted(1e20, places: 6) == "1e+20")
    }

    @Test func integers() {
        var writer = ByteWriter()
        for value in [0, 7, 10, 1234567890] {
            writer.append(decimal: value)
            writer.append(byte: 0x20)
        }
        #expect(writer.data.text == "0 7 10 1234567890 ")
    }

    @Test func jsonAndXMLEscaping() {
        #expect(jsonString("Ваза \"2\"\n\\") == "\"Ваза \\\"2\\\"\\n\\\\\"")
        #expect(jsonString("\u{1}") == "\"\\u0001\"")
        #expect(xmlEscaped("<a & 'b'>\u{1}") == "&lt;a &amp; &apos;b&apos;&gt;")
        #expect(jsonNumber(1) == "1" && jsonNumber(-0.5) == "-0.5")
        #expect(Float(Double(jsonNumber(0.1))!) == 0.1)
    }
}
