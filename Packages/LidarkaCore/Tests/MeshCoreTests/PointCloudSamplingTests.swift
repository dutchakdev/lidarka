import Foundation
import Testing
@testable import MeshCore

@Suite("Point clouds from meshes")
struct PointCloudSamplingTests {
    /// 4 × 4, a colour per quadrant: top-left red, top-right green, bottom-left blue, bottom-right white.
    static let quadrants: RGBAImage = {
        var pixels: [UInt8] = []
        for y in 0..<4 {
            for x in 0..<4 {
                let pixel: [UInt8] = switch (x < 2, y < 2) {
                case (true, true): [255, 0, 0, 255]
                case (false, true): [0, 255, 0, 255]
                case (true, false): [0, 0, 255, 255]
                case (false, false): [255, 255, 255, 255]
                }
                pixels += pixel
            }
        }
        return RGBAImage(width: 4, height: 4, pixels: pixels)!
    }()

    @Test func cubeCornersBecomeEightPoints() throws {
        let cube = try Fixtures.cube()  // 24 vertices: 3 copies of each corner
        let cloud = PointCloud(vertices: cube, texture: nil)
        #expect(cloud.count == 8)
        #expect(Set(cloud.positions.map { [$0.x, $0.y, $0.z] }) == Set(cube.positions.map { [$0.x, $0.y, $0.z] }))
        #expect(cloud.positions[0] == cube.positions[0])  // first appearance order
        #expect(cloud.colors == nil)
        // The three face normals averaged: the corner's diagonal.
        let normals = try #require(cloud.normals)
        let centre = SIMD3<Float>(0, 0.05, 0)
        for (position, normal) in zip(cloud.positions, normals) {
            let diagonal = (position - centre) / vectorLength(position - centre)
            #expect(abs(vectorDot(normal, diagonal) - 1) < 1e-6)
        }
    }

    @Test func coloursComeFromTheTextureAtTheFirstCopysUV() throws {
        let cube = try Fixtures.cube()
        let cloud = PointCloud(vertices: cube, texture: Self.quadrants)
        let colors = try #require(cloud.colors)
        #expect(colors.count == 8)
        // The cube's corners map to the UV square's corners: bilinear sampling with wrapping mixes
        // all four quadrants there, so check against the sampler itself, not a guess.
        for (point, position) in cloud.positions.enumerated() {
            let first = try #require(cube.positions.firstIndex(of: position))
            #expect(colors[point] == Self.quadrants.color(atUV: cube.uvs![first]))
        }
    }

    @Test func pointsInsideQuadrantsTakeTheirColour() throws {
        let mesh = try TriangleMesh(
            positions: [[0, 0, 0], [1, 0, 0], [0, 1, 0], [0, 1, 0]], indices: [0, 1, 2, 0, 1, 3],
            uvs: [[0.25, 0.75], [0.75, 0.75], [0.25, 0.25], [0.75, 0.25]])
        let cloud = PointCloud(vertices: mesh, texture: Self.quadrants)
        #expect(cloud.count == 3)
        #expect(cloud.colors == [[255, 0, 0], [0, 255, 0], [0, 0, 255]])  // the copy's UV is not used
        #expect(cloud.normals == nil)
        // No UVs: no colours even with a texture.
        let bare = try TriangleMesh(positions: mesh.positions, indices: mesh.indices)
        #expect(PointCloud(vertices: bare, texture: Self.quadrants).colors == nil)
    }

    @Test func oppositeNormalsFallBackToTheFirst() throws {
        // A two-sided sheet: copies with opposite normals cancel out.
        let mesh = try TriangleMesh(
            positions: [[0, 0, 0], [1, 0, 0], [0, 1, 0], [0, 0, 0], [1, 0, 0], [0, 1, 0]], indices: [0, 1, 2, 3, 5, 4],
            normals: [[0, 0, 1], [0, 0, 1], [0, 0, 1], [0, 0, -1], [0, 0, -1], [0, 0, -1]])
        let cloud = PointCloud(vertices: mesh, texture: nil)
        #expect(cloud.count == 3 && cloud.normals == [[0, 0, 1], [0, 0, 1], [0, 0, 1]])
    }

    @Test func exportsAsPLY() throws {
        let cloud = PointCloud(vertices: DemoModel.vase(), texture: DemoModel.glaze())
        #expect(cloud.count > 10_000)
        let files = try MeshExporter.export(cloud, format: .ply, options: ExportPreset.pointCloud.defaultOptions, title: "Ваза")
        let ply = try ParsedPLY(files[0].data)
        #expect(ply.vertices.count == cloud.count && ply.faces.isEmpty)
    }
}
