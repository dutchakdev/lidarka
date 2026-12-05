import Testing
@testable import MeshCore

@Suite("Raycast and unit scale")
struct MeshRaycastTests {
    /// A unit cube from (0, 0, 0) to (1, 1, 1), 12 triangles.
    static func cube() throws -> TriangleMesh {
        let p: [SIMD3<Float>] = [
            SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(1, 1, 0), SIMD3(0, 1, 0),
            SIMD3(0, 0, 1), SIMD3(1, 0, 1), SIMD3(1, 1, 1), SIMD3(0, 1, 1),
        ]
        let i: [UInt32] = [
            0, 2, 1, 0, 3, 2, 4, 5, 6, 4, 6, 7, 0, 1, 5, 0, 5, 4,
            3, 6, 2, 3, 7, 6, 1, 2, 6, 1, 6, 5, 0, 4, 7, 0, 7, 3,
        ]
        return try TriangleMesh(positions: p, indices: i)
    }

    @Test func hitsTheNearFace() throws {
        let t = MeshRaycast.nearestHit(in: try Self.cube(), origin: SIMD3(0.5, 0.5, 3), direction: SIMD3(0, 0, -1))
        #expect(t.map { abs($0 - 2) < 1e-5 } == true)
    }

    @Test func missesBesideTheCube() throws {
        let t = MeshRaycast.nearestHit(in: try Self.cube(), origin: SIMD3(2, 0.5, 3), direction: SIMD3(0, 0, -1))
        #expect(t == nil)
    }

    @Test func ignoresWhatIsBehindTheOrigin() throws {
        let t = MeshRaycast.nearestHit(in: try Self.cube(), origin: SIMD3(0.5, 0.5, 3), direction: SIMD3(0, 0, 1))
        #expect(t == nil)
    }

    @Test func fromInsideHitsTheFarWall() throws {
        let t = MeshRaycast.nearestHit(in: try Self.cube(), origin: SIMD3(0.5, 0.5, 0.5), direction: SIMD3(1, 0, 0))
        #expect(t.map { abs($0 - 0.5) < 1e-5 } == true)
    }

    @Test func uniformScaleFindsCentimetres() {
        let loaded = BoundingBox(min: SIMD3(-7, 0, -7), max: SIMD3(7, 24, 7))  // 14 × 24 × 14 "units"
        let rendered = BoundingBox(min: SIMD3(-0.07, 0, -0.07), max: SIMD3(0.07, 0.24, 0.07))
        #expect(abs(loaded.uniformScale(to: rendered) - 0.01) < 1e-6)
    }

    @Test func uniformScaleIsOneWhenSizesMatch() {
        let box = BoundingBox(min: .zero, max: SIMD3(0.1, 0.2, 0.3))
        let close = BoundingBox(min: .zero, max: SIMD3(0.1005, 0.2, 0.3))
        #expect(box.uniformScale(to: close) == 1)
    }

    @Test func uniformScaleIsOneWhenAxesDisagree() {
        let box = BoundingBox(min: .zero, max: SIMD3(1, 1, 1))
        let squashed = BoundingBox(min: .zero, max: SIMD3(2, 1, 2))
        #expect(box.uniformScale(to: squashed) == 1)
    }

    @Test func uniformScaleSkipsFlatAxes() {
        let flat = BoundingBox(min: .zero, max: SIMD3(10, 0, 20))
        let rendered = BoundingBox(min: .zero, max: SIMD3(0.1, 0, 0.2))
        #expect(abs(flat.uniformScale(to: rendered) - 0.01) < 1e-6)
    }
}
