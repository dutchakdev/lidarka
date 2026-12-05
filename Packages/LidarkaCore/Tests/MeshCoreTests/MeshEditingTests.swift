import Foundation
import Testing
@testable import MeshCore

@Suite("Mesh editing: planes, clipping, crop, scale, history")
struct MeshEditingTests {
    /// One triangle in the XY plane, facing +Z, with normals and UVs that vary per corner.
    static func triangle() throws -> TriangleMesh {
        try TriangleMesh(
            positions: [[0, 0, 0], [1, 0, 0], [0, 1, 0]], indices: [0, 1, 2],
            normals: [[0, 0, 1], [1, 0, 0], [0, 1, 0]], uvs: [[0, 0], [1, 0], [0, 1]])
    }

    /// A welded 10 cm cube centred at the origin: 8 vertices, 12 counter-clockwise triangles.
    static func weldedCube() throws -> TriangleMesh {
        let h: Float = 0.05
        let positions: [SIMD3<Float>] = [
            [-h, -h, -h], [h, -h, -h], [h, h, -h], [-h, h, -h],
            [-h, -h, h], [h, -h, h], [h, h, h], [-h, h, h],
        ]
        let indices: [UInt32] = [
            0, 2, 1, 0, 3, 2,  // back (−Z)
            4, 5, 6, 4, 6, 7,  // front (+Z)
            0, 1, 5, 0, 5, 4,  // bottom (−Y)
            3, 7, 6, 3, 6, 2,  // top (+Y)
            0, 4, 7, 0, 7, 3,  // left (−X)
            1, 2, 6, 1, 6, 5,  // right (+X)
        ]
        return try TriangleMesh(positions: positions, indices: indices)
    }

    // MARK: Plane

    @Test func planeNormalisesAndMeasures() {
        let plane = Plane(normal: [0, 2, 0], distance: 0.2)
        #expect(plane.normal == [0, 1, 0] && plane.distance == 0.1)
        #expect(abs(plane.signedDistance([5, 0.3, -2]) - 0.2) < 1e-6)
        let through = Plane(normal: [0, 0, -3], point: [1, 2, 0.5])
        #expect(through.normal == [0, 0, -1] && through.distance == -0.5)
        #expect(through.signedDistance([0, 0, 0]) == 0.5)
        // A zero normal stays: every point is at -distance, nothing is cut.
        #expect(Plane(normal: .zero, distance: 1).normal == .zero)
    }

    @Test func planeAndEditsAreCodable() throws {
        let edits: [MeshEdit] = [
            .crop(BoundingBox(min: [-0.1, 0, -0.1], max: [0.1, 0.2, 0.1])),
            .cut(Plane(normal: [0, 1, 0], distance: 0.004)),
            .scale(factor: 1.5, pivot: [0, 0.1, 0]),
        ]
        let data = try JSONEncoder().encode(edits)
        #expect(try JSONDecoder().decode([MeshEdit].self, from: data) == edits)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let box = try encoder.encode(BoundingBox(min: [1, 2, 3], max: [4, 5, 6.5]))
        #expect(box.text == #"{"max":[4,5,6.5],"min":[1,2,3]}"#)
    }

    // MARK: Clipping

    @Test func oneCornerOutsideMakesAQuad() throws {
        // x ≤ 0.5 is kept: the corner at x = 1 is cut off.
        let clipped = try Self.triangle().clipped(keeping: Plane(normal: [-1, 0, 0], distance: -0.5))
        #expect(clipped.triangleCount == 2 && clipped.vertexCount == 4)
        #expect(clipped.positions.allSatisfy { $0.x <= 0.5 })
        // Cut on edge 0–1 at (0.5, 0, 0): halfway, UV and normal halfway too.
        let onBase = try #require(clipped.positions.firstIndex(of: [0.5, 0, 0]))
        #expect(clipped.uvs?[onBase] == [0.5, 0])
        #expect(approximatelyEqual(clipped.normals![onBase], SIMD3<Float>(1, 0, 1) / Float(2).squareRoot()))
        // Cut on edge 1–2 at (0.5, 0.5, 0).
        let onSlope = try #require(clipped.positions.firstIndex(of: [0.5, 0.5, 0]))
        #expect(clipped.uvs?[onSlope] == [0.5, 0.5])
        #expect(approximatelyEqual(clipped.normals![onSlope], SIMD3<Float>(1, 1, 0) / Float(2).squareRoot()))
        // Still facing +Z.
        for index in 0..<clipped.triangleCount {
            let (a, b, c) = clipped.triangle(index)
            #expect(vectorCross(b - a, c - a).z > 0)
        }
    }

    @Test func twoCornersOutsideMakeATriangle() throws {
        // y ≥ 0.25 is kept: only the top corner and a strip below it.
        let clipped = try Self.triangle().clipped(keeping: Plane(normal: [0, 1, 0], distance: 0.25))
        #expect(clipped.triangleCount == 1 && clipped.vertexCount == 3)
        #expect(Set(clipped.positions.map(\.y)) == [0.25, 1])
        let corner = try #require(clipped.positions.firstIndex(of: [0, 0.25, 0]))
        #expect(clipped.uvs?[corner] == [0, 0.25])
        let (a, b, c) = clipped.triangle(0)
        #expect(vectorCross(b - a, c - a).z > 0)
    }

    @Test func keepAllAndKeepNone() throws {
        let cube = try Fixtures.cube()
        #expect(cube.clipped(keeping: Plane(normal: [0, 1, 0], distance: -1)) == cube)
        let none = cube.clipped(keeping: Plane(normal: [0, 1, 0], distance: 1))
        #expect(none.triangleCount == 0 && none.vertexCount == 0)
        #expect(none.material == cube.material && none.uvs == [] && none.normals == [])
        // A non-finite plane cuts nothing.
        #expect(cube.clipped(keeping: Plane(normal: [0, .nan, 0], distance: 0)) == cube)
    }

    @Test func verticesOnThePlaneMakeNoSlivers() throws {
        // The plane x = 0 goes through two corners: everything stays, no degenerate triangles.
        let kept = try Self.triangle().clipped(keeping: Plane(normal: [1, 0, 0], distance: 0))
        #expect(kept == (try Self.triangle()))
        // Keeping x + y ≥ 1 leaves only the edge 1–2, on the plane: nothing, not even vertices.
        let edge = try Self.triangle().clipped(keeping: Plane(normal: [1, 1, 0], distance: 1))
        #expect(edge.triangleCount == 0 && edge.vertexCount == 0)
        // Through corner 0 and the middle of the opposite edge: one half, corner 0 reused.
        let split = try Self.triangle().clipped(keeping: Plane(normal: [1, -1, 0], distance: 0))
        #expect(split.triangleCount == 1 && split.vertexCount == 3)
        for index in 0..<split.triangleCount {
            let (a, b, c) = split.triangle(index)
            #expect(vectorLength(vectorCross(b - a, c - a)) > 1e-6)
        }
    }

    @Test func cutsOfAWeldedMeshStayWelded() throws {
        let cube = try Self.weldedCube()
        let plane = Plane(normal: [0.3, 1, 0.2], distance: 0.01)
        let clipped = cube.clipped(keeping: plane)
        #expect(clipped.triangleCount > 0)
        // Every vertex is used, none is outside.
        #expect(clipped.compacted().vertexCount == clipped.vertexCount)
        #expect(clipped.positions.allSatisfy { plane.signedDistance($0) >= -1e-6 })
        // Interior edges are shared by two triangles (by index: the cut vertices are shared);
        // the open edges are on the plane and form one loop.
        let uses = edgeUses(clipped.indices)
        #expect(uses.values.allSatisfy { $0 == 1 || $0 == 2 })
        let open = uses.filter { $0.value == 1 }.keys
        #expect(open.count >= 3)
        var degree: [UInt32: Int] = [:]
        for edge in open {
            #expect(abs(plane.signedDistance(clipped.positions[Int(edge.a)])) < 1e-6)
            #expect(abs(plane.signedDistance(clipped.positions[Int(edge.b)])) < 1e-6)
            degree[edge.a, default: 0] += 1
            degree[edge.b, default: 0] += 1
        }
        #expect(degree.values.allSatisfy { $0 == 2 })
        // The winding stays consistent: no directed edge twice.
        #expect(hasConsistentWinding(clipped.indices))
    }

    @Test func seamCopiesGiveIdenticalCuts() throws {
        // The sphere has a UV seam and pole copies: welded by position, the clipped surface must
        // still be closed everywhere except along the cut.
        let sphere = try Fixtures.bumpySphere(rings: 24, segments: 48)
        let plane = Plane(normal: [0.4, 1, -0.3], point: [0.02, 0.17, -0.01])
        let clipped = sphere.clipped(keeping: plane)
        #expect(clipped.triangleCount > 0 && clipped.triangleCount < sphere.triangleCount)
        let welded = weldedIndices(clipped)
        let uses = edgeUses(welded.indices)
        #expect(uses.values.allSatisfy { $0 == 1 || $0 == 2 })
        let open = uses.filter { $0.value == 1 }.keys
        #expect(!open.isEmpty)
        for edge in open {
            #expect(abs(plane.signedDistance(welded.positions[Int(edge.a)])) < 1e-6)
            #expect(abs(plane.signedDistance(welded.positions[Int(edge.b)])) < 1e-6)
        }
        #expect(clipped.normals!.allSatisfy { abs(vectorLength($0) - 1) < 1e-5 })
    }

    // MARK: Crop, scale, translate, normals

    @Test func cropKeepsTheInsideOfTheBox() throws {
        let sphere = try Fixtures.bumpySphere(rings: 24, segments: 48)
        let box = BoundingBox(min: [-0.05, 0.1, -0.2], max: [0.2, 0.4, 0.05])
        let cropped = sphere.cropped(to: box)
        #expect(cropped.triangleCount > 0)
        let bounds = try #require(cropped.bounds)
        #expect(bounds.min.x >= box.min.x - 1e-6 && bounds.min.y >= box.min.y - 1e-6 && bounds.max.z <= box.max.z + 1e-6)
        #expect(abs(bounds.min.x - box.min.x) < 1e-6)  // the box really cut there
        // A box around everything changes nothing; an inverted one keeps nothing.
        #expect(sphere.cropped(to: BoundingBox(min: [-1, -1, -1], max: [1, 1, 1])) == sphere)
        #expect(sphere.cropped(to: BoundingBox(min: [0, 0.2, 0], max: [0, 0.1, 0])).triangleCount == 0)
        #expect(MeshEdit.crop(box).apply(to: sphere) == cropped)
    }

    @Test func scaleAboutAPivot() throws {
        let cube = try Fixtures.cube()
        let pivot = SIMD3<Float>(0, 0, 0)  // the floor under the cube
        let doubled = cube.scaled(by: 2, about: pivot)
        let bounds = try #require(doubled.bounds)
        #expect(approximatelyEqual(bounds.min, [-0.1, 0, -0.1]) && approximatelyEqual(bounds.max, [0.1, 0.2, 0.1]))
        #expect(doubled.indices == cube.indices && doubled.normals == cube.normals && doubled.uvs == cube.uvs)
        #expect(abs(Fixtures.signedVolume(doubled) - 8 * Fixtures.signedVolume(cube)) < 1e-6)
        // Mirrored: still facing outwards.
        let mirrored = cube.scaled(by: -1, about: [0, 0.05, 0])
        #expect(Fixtures.signedVolume(mirrored) > 0)
        #expect(mirrored.normals == cube.normals?.map { -$0 })
        #expect(cube.scaled(by: .infinity, about: pivot) == cube)
        #expect(MeshEdit.scale(factor: 2, pivot: pivot).apply(to: cube) == doubled)
    }

    @Test func translate() throws {
        let cube = try Fixtures.cube()
        let moved = cube.translated(by: [1, -0.05, 0])
        #expect(moved.positions == cube.positions.map { $0 + SIMD3(1, -0.05, 0) })
        #expect(moved.indices == cube.indices && moved.material == cube.material)
        #expect(cube.translated(by: [.nan, 0, 0]) == cube)
    }

    @Test func computedNormalsAreSmoothAcrossSeams() throws {
        let sphere = try Fixtures.bumpySphere(rings: 24, segments: 48, radius: 1, center: .zero)
        let computed = sphere.withComputedNormals()
        let normals = try #require(computed.normals)
        #expect(normals.allSatisfy { abs(vectorLength($0) - 1) < 1e-5 })
        // Close to the radial direction (the bumps tilt it by up to ~12°), identical for seam copies.
        for (position, normal) in zip(computed.positions, normals) {
            #expect(vectorDot(position / vectorLength(position), normal) > 0.96)
        }
        let columns = 49
        for ring in 0...24 {
            #expect(normals[ring * columns] == normals[ring * columns + 48])
        }
        // A welded cube gets corner normals pointing away from its centre.
        let cube = try Self.weldedCube().withComputedNormals()
        for (position, normal) in zip(cube.positions, cube.normals!) {
            #expect(vectorDot(position, normal) > 0 && abs(vectorLength(normal) - 1) < 1e-6)
        }
    }

    @Test func compactedDropsUnusedVertices() throws {
        let mesh = try TriangleMesh(
            positions: [[9, 9, 9], [0, 0, 0], [1, 0, 0], [0, 1, 0]], indices: [3, 1, 2],
            normals: [[1, 0, 0], [0, 0, 1], [0, 0, 1], [0, 0, 1]], uvs: [[9, 9], [0, 0], [1, 0], [0, 1]])
        let compacted = mesh.compacted()
        #expect(compacted.positions == [[0, 1, 0], [0, 0, 0], [1, 0, 0]])
        #expect(compacted.indices == [0, 1, 2])
        #expect(compacted.uvs == [[0, 1], [0, 0], [1, 0]])
        #expect(compacted.normals == [[0, 0, 1], [0, 0, 1], [0, 0, 1]])
    }

    // MARK: History

    @Test func undoRedo() throws {
        let cube = try Fixtures.cube()
        var history = EditHistory()
        #expect(history.isEmpty && !history.canUndo && !history.canRedo)
        #expect(history.apply(to: cube) == cube)

        let floor = MeshEdit.cut(Plane(normal: [0, 1, 0], distance: 0.01))
        let bigger = MeshEdit.scale(factor: 2, pivot: .zero)
        history.push(floor)
        history.push(bigger)
        #expect(history.applied == [floor, bigger] && history.canUndo && !history.canRedo)
        #expect(history.apply(to: cube) == bigger.apply(to: floor.apply(to: cube)))

        history.undo()
        #expect(history.applied == [floor] && history.canRedo && history.edits.count == 2)
        #expect(history.apply(to: cube) == floor.apply(to: cube))
        history.redo()
        #expect(history.cursor == 2)
        history.redo()  // nothing to redo: no change
        #expect(history.cursor == 2)

        history.undo()
        history.undo()
        history.undo()  // nothing to undo: no change
        #expect(history.isEmpty && history.cursor == 0 && history.apply(to: cube) == cube)

        // A new edit after undoing drops the undone ones.
        history.redo()
        let crop = MeshEdit.crop(BoundingBox(min: [-1, 0, -1], max: [1, 0.08, 1]))
        history.push(crop)
        #expect(history.edits == [floor, crop] && !history.canRedo)
    }

    // MARK: Helpers

    /// Undirected edge → number of triangles using it.
    private func edgeUses(_ indices: [UInt32]) -> [Edge: Int] {
        var uses: [Edge: Int] = [:]
        for triangle in stride(from: 0, to: indices.count, by: 3) {
            for corner in 0..<3 {
                let a = indices[triangle + corner], b = indices[triangle + (corner + 1) % 3]
                uses[Edge(min(a, b), max(a, b)), default: 0] += 1
            }
        }
        return uses
    }

    /// Indices with vertices at the same position merged.
    private func weldedIndices(_ mesh: TriangleMesh) -> (positions: [SIMD3<Float>], indices: [UInt32]) {
        var index: [SIMD3<Float>: UInt32] = [:]
        var positions: [SIMD3<Float>] = []
        let indices = mesh.indices.map { vertex -> UInt32 in
            let position = mesh.positions[Int(vertex)]
            if let existing = index[position] { return existing }
            index[position] = UInt32(positions.count)
            positions.append(position)
            return UInt32(positions.count - 1)
        }
        return (positions, indices)
    }
}

private struct Edge: Hashable {
    var a: UInt32
    var b: UInt32

    init(_ a: UInt32, _ b: UInt32) {
        self.a = a
        self.b = b
    }
}

/// True when no directed edge is used twice (neighbouring triangles wind the same way).
private func hasConsistentWinding(_ indices: [UInt32]) -> Bool {
    var seen = Set<Edge>()
    for triangle in stride(from: 0, to: indices.count, by: 3) {
        for corner in 0..<3 where !seen.insert(Edge(indices[triangle + corner], indices[triangle + (corner + 1) % 3])).inserted {
            return false
        }
    }
    return true
}

private func approximatelyEqual(_ a: SIMD3<Float>, _ b: SIMD3<Float>, tolerance: Float = 1e-6) -> Bool {
    abs(a.x - b.x) <= tolerance && abs(a.y - b.y) <= tolerance && abs(a.z - b.z) <= tolerance
}
