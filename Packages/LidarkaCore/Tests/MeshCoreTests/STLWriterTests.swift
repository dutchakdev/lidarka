import Foundation
import Testing
@testable import MeshCore

@Suite("Binary STL")
struct STLWriterTests {
    /// A unit right triangle in the XY plane, counter-clockwise seen from +Z.
    static func triangle() throws -> TriangleMesh {
        try TriangleMesh(positions: [[0, 0, 0], [1, 0, 0], [0, 1, 0]], indices: [0, 1, 2])
    }

    /// A tetrahedron: 4 triangles.
    static func tetrahedron() throws -> TriangleMesh {
        try TriangleMesh(
            positions: [[0, 0, 0], [1, 0, 0], [0, 1, 0], [0, 0, 1]],
            indices: [0, 2, 1, 0, 1, 3, 0, 3, 2, 1, 2, 3])
    }

    private func uint32(_ data: Data, at offset: Int) -> UInt32 {
        data[offset..<offset + 4].enumerated().reduce(0) { $0 | UInt32($1.element) << (8 * $1.offset) }
    }

    private func float(_ data: Data, at offset: Int) -> Float {
        Float(bitPattern: uint32(data, at: offset))
    }

    @Test func sizeIsHeaderCountAndFiftyBytesPerTriangle() throws {
        let data = STLWriter.binary(try Self.tetrahedron())
        #expect(data.count == 80 + 4 + 4 * 50)
        #expect(uint32(data, at: 80) == 4)
    }

    @Test func headerNeverStartsWithSolid() throws {
        let data = STLWriter.binary(try Self.triangle(), header: "solid model")
        #expect(!data.prefix(5).elementsEqual("solid".utf8))
        #expect(data.prefix(80).count == 80)
    }

    @Test func writesTheFaceNormalAndCorners() throws {
        let data = STLWriter.binary(try Self.triangle())
        let record = 84
        #expect([float(data, at: record), float(data, at: record + 4), float(data, at: record + 8)] == [0, 0, 1])
        // The second corner, (1, 0, 0).
        #expect([float(data, at: record + 24), float(data, at: record + 28), float(data, at: record + 32)] == [1, 0, 0])
        // The attribute byte count.
        #expect(data[record + 48] == 0 && data[record + 49] == 0)
    }

    @Test func scalesMetersToMillimeters() throws {
        let data = STLWriter.binary(try Self.triangle(), scale: 1000)
        #expect(float(data, at: 84 + 24) == 1000)
        // Normals stay unit length.
        #expect(float(data, at: 84 + 8) == 1)
    }

    @Test func emptyMeshIsAValidFile() throws {
        let data = STLWriter.binary(try TriangleMesh(positions: [], indices: []))
        #expect(data.count == 84)
        #expect(uint32(data, at: 80) == 0)
    }
}

@Suite("Triangle mesh")
struct TriangleMeshTests {
    @Test func refusesAPartialTriangle() {
        #expect(throws: MeshError.indexCountNotMultipleOfThree(2)) {
            try TriangleMesh(positions: [[0, 0, 0], [1, 0, 0]], indices: [0, 1])
        }
    }

    @Test func refusesAnIndexPastTheVertices() {
        #expect(throws: MeshError.indexOutOfRange(3, vertexCount: 3)) {
            try TriangleMesh(positions: [[0, 0, 0], [1, 0, 0], [0, 1, 0]], indices: [0, 1, 3])
        }
    }

    @Test func boundsCoverEveryVertex() throws {
        let mesh = try TriangleMesh(positions: [[-1, 2, 0.5], [3, -4, 0], [0, 0, 2]], indices: [0, 1, 2])
        let bounds = try #require(mesh.bounds)
        #expect(bounds.min == [-1, -4, 0])
        #expect(bounds.max == [3, 2, 2])
        #expect(bounds.size == [4, 6, 2])
    }

    @Test func degenerateTriangleHasZeroNormal() {
        #expect(faceNormal([0, 0, 0], [1, 1, 1], [2, 2, 2]) == .zero)
    }
}
