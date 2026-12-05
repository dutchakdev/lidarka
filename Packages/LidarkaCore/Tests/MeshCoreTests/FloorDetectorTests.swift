import Foundation
import Testing
@testable import MeshCore

@Suite("Floor detection")
struct FloorDetectorTests {
    /// A square of floor, `size` meters across, centred under the origin at height `y`, as a grid
    /// of `cells` × `cells` quads facing up; `jitter` meters of deterministic height noise.
    static func floor(y: Float, size: Float = 0.8, cells: Int = 40, jitter: Float = 0) -> TriangleMesh {
        var generator = LinearCongruential(seed: 11)
        var positions: [SIMD3<Float>] = []
        for row in 0...cells {
            for column in 0...cells {
                let x = size * (Float(column) / Float(cells) - 0.5)
                let z = size * (Float(row) / Float(cells) - 0.5)
                positions.append(SIMD3(x, y + jitter * (generator.unit() - 0.5) * 2, z))
            }
        }
        var indices: [UInt32] = []
        let stride = UInt32(cells + 1)
        for row in 0..<UInt32(cells) {
            for column in 0..<UInt32(cells) {
                let a = row * stride + column, b = a + 1, c = a + stride, d = c + 1
                // Seen from above (+Y), x right and z towards the viewer: a, c, b is counter-clockwise.
                indices += [a, c, b, b, c, d]
            }
        }
        return TriangleMesh(unchecked: positions, indices: indices, normals: nil, uvs: nil, material: nil)
    }

    /// `parts` merged into one mesh (geometry only).
    static func merged(_ parts: [TriangleMesh]) -> TriangleMesh {
        var positions: [SIMD3<Float>] = []
        var indices: [UInt32] = []
        for part in parts {
            let offset = UInt32(positions.count)
            positions += part.positions
            indices += part.indices.map { $0 + offset }
        }
        return TriangleMesh(unchecked: positions, indices: indices, normals: nil, uvs: nil, material: nil)
    }

    @Test func findsTheFloorUnderAnObject() throws {
        // A 24 cm sphere resting on a floor at y = −0.0123 (the capture's floor is rarely at 0).
        let floorY: Float = -0.0123
        let sphere = try Fixtures.bumpySphere(rings: 40, segments: 80, radius: 0.12, center: [0, floorY + 0.12, 0])
        let scan = Self.merged([Self.floor(y: floorY), sphere])
        let found = try #require(FloorDetector.floorHeight(in: scan))
        #expect(abs(found - floorY) < 0.001, "found \(found)")
    }

    @Test func findsANoisyFloor() throws {
        // LiDAR floors are not flat: ±1.5 mm of noise, a cube (a box) standing on it.
        let floorY: Float = 0.25
        let cube = try Fixtures.cube().translated(by: [0, floorY, 0])
        let scan = Self.merged([Self.floor(y: floorY, cells: 60, jitter: 0.0015), cube])
        let found = try #require(FloorDetector.floorHeight(in: scan))
        #expect(abs(found - floorY) < 0.001, "found \(found)")
    }

    @Test func noFloorWithoutOne() throws {
        // An Object Capture model without ground: a sphere, a cube, the demo vase.
        #expect(FloorDetector.floorHeight(in: try Fixtures.bumpySphere(rings: 40, segments: 80)) == nil)
        #expect(FloorDetector.floorHeight(in: try Fixtures.cube()) == nil)
        #expect(FloorDetector.floorHeight(in: DemoModel.vase()) == nil)
        #expect(FloorDetector.floorHeight(in: try TriangleMesh(positions: [], indices: [])) == nil)
    }

    @Test func aSmallPatchIsNotAFloor() throws {
        // A coaster under a big sphere: up-facing at the bottom, but far narrower than the scan.
        let sphere = try Fixtures.bumpySphere(rings: 40, segments: 80, radius: 0.12, center: [0, 0.12, 0])
        let scan = Self.merged([Self.floor(y: 0, size: 0.08, cells: 8), sphere])
        #expect(FloorDetector.floorHeight(in: scan) == nil)
    }

    @Test func aTiltedPlaneIsNotAFloor() throws {
        // The floor rotated 30° about X: no face within 15° of up.
        let tilted = Self.floor(y: 0)
        let angle = Float.pi / 6
        let rotated = TriangleMesh(
            unchecked: tilted.positions.map { SIMD3($0.x, $0.y * cos(angle) - $0.z * sin(angle), $0.y * sin(angle) + $0.z * cos(angle)) },
            indices: tilted.indices, normals: nil, uvs: nil, material: nil)
        #expect(FloorDetector.floorHeight(in: rotated) == nil)
    }
}
