import Foundation
import Testing
@testable import MeshCore

@Suite("STL reader")
struct STLReaderTests {
    @Test func binaryRoundTrip() throws {
        let cube = try Fixtures.cube(textured: false)
        let mesh = try STLReader.read(STLWriter.binary(cube))
        #expect(mesh.triangleCount == cube.triangleCount)
        #expect(mesh.vertexCount == cube.triangleCount * 3)
        #expect(mesh.indices == Array(0..<UInt32(mesh.vertexCount)))
        #expect(mesh.uvs == nil && mesh.material == nil)
        for triangle in 0..<cube.triangleCount {
            let (a, b, c) = cube.triangle(triangle)
            let (x, y, z) = mesh.triangle(triangle)
            #expect([a, b, c] == [x, y, z])
            let normal = faceNormal(a, b, c)
            #expect(mesh.normals?[triangle * 3] == normal && mesh.normals?[triangle * 3 + 2] == normal)
        }
        #expect(Fixtures.signedVolume(mesh) > 0)
    }

    @Test func binaryWithASolidHeader() throws {
        // Many exporters start the binary header with "solid": the size decides.
        var data = STLWriter.binary(try Fixtures.cube(textured: false), scale: 1000)
        data.replaceSubrange(0..<11, with: Data("solid cube ".utf8))
        let mesh = try STLReader.read(data)
        #expect(mesh.triangleCount == 12)
        let size = try #require(mesh.bounds?.size)
        #expect(abs(size.x - 100) < 1e-3 && abs(size.y - 100) < 1e-3 && abs(size.z - 100) < 1e-3)
    }

    @Test func binaryWithTrailingBytes() throws {
        var data = STLWriter.binary(try Fixtures.cube(textured: false))
        data.append(Data(repeating: 0, count: 7))
        #expect(try STLReader.read(data).triangleCount == 12)
    }

    @Test func asciiWithLooseFormatting() throws {
        let text = """
              SOLID  Part_1\r
          facet normal 0 0 0\r
            outer loop
              vertex 0 0 0
              vertex 1.0E+1  0   0
              VERTEX 0 1e1 -0.0
            endloop
          endfacet
          facet normal 0 0 1
            outer loop
              vertex 0 0 0
              vertex 0 0 0
              vertex 1 1 1
            endloop
          endfacet
        facet normal 0 0 1 outer loop vertex 0 0 1 vertex 1 0 1 vertex 1 1 1 vertex 0 1 1 endloop endfacet
        endsolid Part_1
        solid second
          facet normal 0 0 0
            outer loop
              vertex 5 5 5
              vertex 6 5 5
              vertex 5 6 5
            endloop
          endfacet
        endsolid second
        """
        let mesh = try STLReader.read(Data(text.utf8))
        // One triangle, one degenerate (dropped), a quad (two triangles), one in a second solid.
        #expect(mesh.triangleCount == 4)
        let (a, b, c) = mesh.triangle(0)
        #expect([a, b, c] == [SIMD3(0, 0, 0), SIMD3(10, 0, 0), SIMD3(0, 10, 0)])
        #expect(mesh.normals?[0] == SIMD3(0, 0, 1))
        #expect(mesh.triangle(3).0 == SIMD3(5, 5, 5))
    }

    @Test func degenerateAndNonFiniteTrianglesAreDropped() throws {
        var cube = STLWriter.binary(try Fixtures.cube(textured: false))
        // Triangle 0's first corner x → NaN; triangle 1's corners all equal triangle 1's first.
        cube.replaceSubrange(84 + 12..<84 + 16, with: withUnsafeBytes(of: Float.nan.bitPattern.littleEndian) { Data($0) })
        let base = 84 + 50 + 12
        let first = cube.subdata(in: base..<base + 12)
        cube.replaceSubrange(base + 12..<base + 24, with: first)
        cube.replaceSubrange(base + 24..<base + 36, with: first)
        #expect(try STLReader.read(cube).triangleCount == 10)
    }

    @Test func emptyAndForeignFiles() throws {
        var empty = Data(repeating: 0, count: 80)
        empty.append(contentsOf: [0, 0, 0, 0])
        #expect(throws: ModelReadError.empty) { try STLReader.read(empty) }
        #expect(throws: ModelReadError.empty) { try STLReader.read(Data("solid x\nendsolid x\n".utf8)) }
        #expect(throws: ModelReadError.unrecognizedFormat) { try STLReader.read(Data("# OBJ\nv 0 0 0\n".utf8)) }
        #expect(throws: ModelReadError.unrecognizedFormat) { try STLReader.read(Data()) }
        #expect(throws: ModelReadError.malformed("stl vertex")) {
            try STLReader.read(Data("solid x\nfacet normal 0 0 1\nouter loop\nvertex 0 zero 0\n".utf8))
        }
    }

    @Test func truncatedFilesNeverCrash() throws {
        let binary = STLWriter.binary(try Fixtures.cube(textured: false))
        for length in 0..<binary.count {
            _ = try? STLReader.read(binary.prefix(length))
        }
        let ascii = Data("solid t\nfacet normal 0 0 1\nouter loop\nvertex 0 0 0\nvertex 1 0 0\nvertex 0 1 0\nendloop\nendfacet\nendsolid t\n".utf8)
        for length in 0..<ascii.count {
            _ = try? STLReader.read(ascii.prefix(length))
        }
    }

    @Test func readsAQuarterMillionTriangles() throws {
        let count = 250_000
        var writer = Data(count: 84)
        writer.withUnsafeMutableBytes { $0.storeBytes(of: UInt32(count).littleEndian, toByteOffset: 80, as: UInt32.self) }
        var record = [UInt8](repeating: 0, count: 50)
        var body = [UInt8]()
        body.reserveCapacity(count * 50)
        for index in 0..<count {
            let x = Float(index % 1000) * 0.001, y = Float(index / 1000) * 0.001
            let corners: [Float] = [x, y, 0, x + 0.001, y, 0, x, y + 0.001, 0]
            for (slot, value) in corners.enumerated() {
                withUnsafeBytes(of: value.bitPattern.littleEndian) { bytes in
                    for byte in 0..<4 { record[12 + slot * 4 + byte] = bytes[byte] }
                }
            }
            body += record
        }
        writer.append(contentsOf: body)
        let start = Date()
        let mesh = try STLReader.read(writer)
        #expect(mesh.triangleCount == count)
        // Debug build on the Linux host: generous; a release build reads 1M triangles in well under a second.
        #expect(Date().timeIntervalSince(start) < 20)
    }
}
