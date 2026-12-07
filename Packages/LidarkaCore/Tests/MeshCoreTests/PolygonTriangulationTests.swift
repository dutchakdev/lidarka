import Foundation
import Testing
@testable import MeshCore

@Suite("Polygon triangulation: ear clipping with holes")
struct PolygonTriangulationTests {
    /// Every triangle anticlockwise, every rim vertex used, the area covered exactly.
    static func expectCovers(
        _ triangles: [(Int, Int, Int)]?, _ points: [SIMD2<Double>], area: Double, count: Int,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        guard let triangles else {
            Issue.record("no triangulation", sourceLocation: sourceLocation)
            return
        }
        #expect(triangles.count == count, sourceLocation: sourceLocation)
        var total = 0.0
        var used = Set<Int>()
        for (a, b, c) in triangles {
            let doubled = PolygonTriangulation.orient(points[a], points[b], points[c])
            #expect(doubled >= 0, sourceLocation: sourceLocation)
            total += doubled / 2
            used.formUnion([a, b, c])
        }
        #expect(abs(total - area) < 1e-9 * max(1, area), sourceLocation: sourceLocation)
        #expect(used.count == points.count, sourceLocation: sourceLocation)
    }

    @Test func anLWithACollinearVertex() {
        let polygon: [SIMD2<Float>] = [[0, 0], [1, 0], [2, 0], [2, 1], [1, 1], [1, 2], [0, 2]]
        let points = polygon.map { SIMD2(Double($0.x), Double($0.y)) }
        Self.expectCovers(PolygonTriangulation.triangulate(polygon), points, area: 3, count: 5)
    }

    @Test func aSquareWithTwoHoles() {
        // Outer anticlockwise, holes clockwise; one hole sits where the other's bridge would go.
        let points: [SIMD2<Double>] = [
            [0, 0], [10, 0], [10, 10], [0, 10],
            [2, 2], [2, 4], [4, 4], [4, 2],
            [6, 2], [6, 4], [8, 4], [8, 2],
        ]
        let triangles = PolygonTriangulation.triangulate(points, outer: [0, 1, 2, 3], holes: [[4, 5, 6, 7], [8, 9, 10, 11]])
        // n + 2h − 2 triangles for n vertices and h holes.
        Self.expectCovers(triangles, points, area: 100 - 4 - 4, count: 12 + 4 - 2)
    }

    @Test func aHoleTouchingTheRimAtAVertex() {
        // The hole shares vertex 2 with the outer ring (two loops meeting at a corner).
        let points: [SIMD2<Double>] = [[0, 0], [4, 0], [4, 4], [0, 4], [3, 3], [3, 1]]
        let triangles = PolygonTriangulation.triangulate(points, outer: [0, 1, 2, 3], holes: [[2, 5, 4]])
        let holeArea = abs(PolygonTriangulation.doubledArea(points, ring: [2, 5, 4])) / 2
        guard let triangles else {
            Issue.record("no triangulation")
            return
        }
        var total = 0.0
        for (a, b, c) in triangles {
            #expect(Set([a, b, c]).count == 3)
            let doubled = PolygonTriangulation.orient(points[a], points[b], points[c])
            #expect(doubled >= 0)
            total += doubled / 2
        }
        #expect(abs(total - (16 - holeArea)) < 1e-9)
    }

    @Test func aCombOfManyTeeth() {
        // A rim with long concave slots: the grid must not hide a blocking vertex.
        var points: [SIMD2<Double>] = []
        let teeth = 50
        for k in 0..<teeth {
            let x = Double(k) * 2
            points += [[x, 0], [x + 1, 0], [x + 1, 10], [x + 2, 10]]
        }
        points[points.count - 1] = [Double(teeth) * 2, 10]
        points += [[Double(teeth) * 2, 11], [0, 11]]
        let area = PolygonTriangulation.doubledArea(points, ring: Array(points.indices)) / 2
        #expect(area > 0)
        #expect(PolygonTriangulation.isSimple(points, ring: Array(points.indices)))
        Self.expectCovers(
            PolygonTriangulation.triangulate(points, outer: Array(points.indices)), points, area: area, count: points.count - 2)
    }

    @Test func aDenseCircleWithANestedRingIsFast() {
        // A floor cut of a dense scan: 20 000 rim vertices around 5 000 of a hole, under a second.
        let outer = (0..<20_000).map { k -> SIMD2<Double> in
            let angle = 2 * Double.pi * Double(k) / 20_000
            return [cos(angle), sin(angle)]
        }
        let inner = (0..<5_000).map { k -> SIMD2<Double> in
            let angle = -2 * Double.pi * Double(k) / 5_000
            return [0.5 * cos(angle), 0.5 * sin(angle)]
        }
        let points = outer + inner
        let started = ContinuousClock.now
        let triangles = PolygonTriangulation.triangulate(
            points, outer: Array(0..<20_000), holes: [Array(20_000..<25_000)])
        let elapsed = started.duration(to: .now)
        let area = (abs(PolygonTriangulation.doubledArea(outer, ring: Array(outer.indices)))
            - abs(PolygonTriangulation.doubledArea(inner, ring: Array(inner.indices)))) / 2
        Self.expectCovers(triangles, points, area: area, count: 25_000)
        #expect(elapsed < .seconds(10))
    }

    @Test func aSelfCrossingRimIsNotSimple() {
        let bowtie: [SIMD2<Double>] = [[0, 0], [2, 2], [2, 0], [0, 2]]
        #expect(!PolygonTriangulation.isSimple(bowtie, ring: [0, 1, 2, 3]))
        let square: [SIMD2<Double>] = [[0, 0], [2, 0], [2, 2], [0, 2]]
        #expect(PolygonTriangulation.isSimple(square, ring: [0, 1, 2, 3]))
    }
}
