import Foundation
import Testing
@testable import MeshCore

@Suite("Mesh topology: welded checks", .timeLimit(.minutes(1)))
struct MeshTopologyTests {
    @Test func seamsAreNotHoles() throws {
        // 24 render vertices (4 per face) but 8 positions: closed once welded.
        let cube = try Fixtures.cube()
        let report = MeshTopology.check(cube)
        #expect(report.vertexCount == 8 && report.triangleCount == 12)
        #expect(report.boundaryEdges == 0 && report.nonManifoldEdges == 0 && report.inconsistentEdges == 0)
        #expect(report.isPrintable)
        #expect(abs(report.signedVolume - 0.001) < 1e-9)
        // The textured sphere: a UV seam and pole fans, closed.
        let sphere = MeshTopology.check(try PrintFixtures.sphere())
        #expect(sphere.isPrintable && sphere.boundaryLoops == 0 && sphere.degenerateTriangles == 0)
    }

    @Test func nearCopiesWeld() throws {
        // The cube's corner copies a few float steps apart still weld.
        let cube = try Fixtures.cube(textured: false)
        var generator = LinearCongruential(seed: 3)
        let shaken = cube.positions.map { $0 + SIMD3(generator.unit(), generator.unit(), generator.unit()) * 1e-8 }
        let report = MeshTopology.check(try TriangleMesh(positions: shaken, indices: cube.indices))
        #expect(report.vertexCount == 8 && report.isPrintable)
        // Bit-exact welding alone sees 24 vertices and six open faces.
        let exact = MeshTopology.check(try TriangleMesh(positions: shaken, indices: cube.indices), weldTolerance: 0)
        #expect(exact.boundaryLoops == 6 && exact.boundaryEdges == 24)
    }

    @Test func countsWhatSlicersTripOver() throws {
        var cube = try MeshEditingTests.weldedCube()
        // A cut floor (the bottom's two triangles gone), a duplicate, a collapsed triangle, a fin.
        var indices = Array(cube.indices)
        indices.removeSubrange(12..<18)
        indices += [4, 5, 6]  // duplicate of a front triangle
        indices += [0, 0, 1]  // collapsed
        indices += [3, 7, 5]  // a fin through the cube: three triangles on edges 3–7 and 7–5
        cube = try TriangleMesh(positions: cube.positions, indices: indices)
        let report = MeshTopology.check(cube)
        #expect(report.degenerateTriangles == 1)
        #expect(report.duplicateTriangles == 1)
        #expect(report.nonManifoldEdges >= 2)
        #expect(report.boundaryEdges > 0 && report.boundaryLoops >= 1)
        #expect(!report.isClosed && !report.isPrintable)
    }

    @Test func aTurnedTriangleIsInconsistent() throws {
        let cube = try PrintFixtures.turning(try MeshEditingTests.weldedCube()) { $0 == 4 }
        let report = MeshTopology.check(cube)
        #expect(report.inconsistentEdges == 3 && report.isClosed && !report.isPrintable)
    }
}

@Suite("Print repair: closed meshes for slicers", .timeLimit(.minutes(2)))
struct PrintRepairTests {
    static let center = PrintFixtures.sphereCenter
    static let radius = PrintFixtures.sphereRadius

    static func expectPrintable(_ result: PrintRepair.Result, sourceLocation: SourceLocation = #_sourceLocation) {
        let report = result.report
        #expect(report.boundaryEdges == 0, "boundary edges", sourceLocation: sourceLocation)
        #expect(report.nonManifoldEdges == 0, "non-manifold edges", sourceLocation: sourceLocation)
        #expect(report.inconsistentEdges == 0, "inconsistent edges", sourceLocation: sourceLocation)
        #expect(report.duplicateTriangles == 0, sourceLocation: sourceLocation)
        #expect(report.signedVolume > 0, sourceLocation: sourceLocation)
        #expect(report.isPrintable, sourceLocation: sourceLocation)
        #expect(result.remainingHoles.isEmpty, sourceLocation: sourceLocation)
        // And the same counts from scratch, on the mesh itself.
        #expect(MeshTopology.check(result.mesh) == report, sourceLocation: sourceLocation)
    }

    /// The sphere with everything below `height` (from its centre) cut away, as «Підлога» does.
    static func floorCutSphere(at height: Float = -0.6, rings: Int = 40, segments: Int = 80) throws -> TriangleMesh {
        try PrintFixtures.sphere(rings: rings, segments: segments)
            .clipped(keeping: Plane(normal: [0, 1, 0], point: center + SIMD3(0, height * radius, 0)))
    }

    @Test func aClosedScanIsLeftAlone() throws {
        let sphere = try PrintFixtures.sphere()
        let result = PrintRepair.close(sphere)
        Self.expectPrintable(result)
        #expect(result.closedLoops == 0 && result.addedTriangles == 0 && result.removedTriangles == 0 && result.flippedTriangles == 0)
        #expect(result.mesh.triangleCount == sphere.triangleCount)
        #expect(result.mesh.normals == nil && result.mesh.uvs == nil && result.mesh.material == nil)
        let ball = 4 / 3 * Double.pi * pow(Double(Self.radius), 3)
        #expect(abs(result.report.signedVolume - ball) / ball < 0.02)
    }

    @Test func theFloorCutGetsAFlatCap() throws {
        let cut = try Self.floorCutSphere()
        let before = MeshTopology.check(cut)
        #expect(before.boundaryLoops == 1 && before.boundaryEdges > 0)
        let result = PrintRepair.close(cut)
        Self.expectPrintable(result)
        #expect(result.cappedLoops == 1 && result.filledHoles == 0)
        // The cap lies on the cut plane: every added triangle's corners are on it.
        let plane = Self.center.y - 0.6 * Self.radius
        let onPlane = (0..<result.mesh.triangleCount).filter { t in
            let (a, b, c) = result.mesh.triangle(t)
            return [a, b, c].allSatisfy { abs($0.y - plane) < 1e-6 }
        }
        #expect(onPlane.count == result.addedTriangles)
        // Its volume is the sphere's above the plane (a cap of height 1.6 r), within the bumps.
        let h = 1.6 * Double(Self.radius)
        let expected = Double.pi * h * h * (3 * Double(Self.radius) - h) / 3
        #expect(abs(result.report.signedVolume - expected) / expected < 0.03)
    }

    @Test(arguments: ["cube", "cylinder", "tube", "vase"])
    func cutSolidsClose(_ name: String) throws {
        let solid: TriangleMesh = switch name {
        case "cube": try Fixtures.cube()
        case "cylinder": try PrintFixtures.cylinder()
        case "tube": try PrintFixtures.tube()
        default: DemoModel.vase()
        }
        let bounds = try #require(solid.bounds)
        let cut = solid.clipped(keeping: Plane(normal: [0, 1, 0], point: [0, bounds.min.y + bounds.size.y * 0.37, 0]))
        #expect(MeshTopology.check(cut).boundaryEdges > 0)
        let result = PrintRepair.close(cut)
        Self.expectPrintable(result)
        #expect(result.cappedLoops >= 1 && result.filledHoles == 0)
    }

    @Test func aCutThroughAWallCapsARing() throws {
        // The tube cut through its walls leaves two rims on one plane: the cap is an annulus.
        let tube = try PrintFixtures.tube(outer: 0.05, inner: 0.035, height: 0.1)
        let cut = tube.clipped(keeping: Plane(normal: [0, 1, 0], point: [0, 0.04, 0]))
        #expect(MeshTopology.check(cut).boundaryLoops == 2)
        let result = PrintRepair.close(cut)
        Self.expectPrintable(result)
        #expect(result.cappedLoops == 2)
        // The polygonal annulus × 6 cm: (outer − inner) polygon areas.
        let segments = 64.0
        let polygon = { (r: Double) in segments / 2 * r * r * sin(2 * Double.pi / segments) }
        let expected = (polygon(0.05) - polygon(0.035)) * 0.06
        #expect(abs(result.report.signedVolume - expected) / expected < 1e-3)
    }

    @Test func aCutAboveTheTableClosesTheBottom() throws {
        // A dome on a floor ring, cut half a millimetre above the floor: the dome alone, capped.
        let dome = try PrintFixtures.domeOnFloor()
        let cut = dome.clipped(keeping: Plane(normal: [0, 1, 0], point: [0, 0.0005, 0]))
        let result = PrintRepair.close(cut)
        Self.expectPrintable(result)
        #expect(result.cappedLoops == 1)
    }

    @Test func aTableLeftInTheScanIsNotDoubled() throws {
        // Without the cut the floor ring's outer edge is the only rim, flat and at the bottom. A cap
        // would lie on the floor ring itself: the hole stays, reported at the bottom.
        let result = PrintRepair.close(try PrintFixtures.domeOnFloor())
        #expect(result.addedTriangles == 0)
        #expect(result.remainingHoles.count == 1 && result.remainingHoles[0].atBottom)
        #expect(!result.report.isClosed && result.report.boundaryLoops == 1)
    }

    @Test func aCropCornerGetsAFlatCapOnEachFace() throws {
        // Crop the sphere to x ≥ cx + 3 cm and y ≥ cy + 2 cm: one rim over two faces of the box.
        let corner = Self.center + SIMD3(0.03, 0.02, 0)
        let box = BoundingBox(min: [corner.x, corner.y, -1], max: [1, 1, 1])
        let cropped = try PrintFixtures.sphere().cropped(to: box)
        #expect(MeshTopology.check(cropped).boundaryLoops == 1)
        let result = PrintRepair.close(cropped)
        Self.expectPrintable(result)
        #expect(result.cappedLoops == 1)
        // Each cap triangle (they come last) lies on one face: no chamfer across the corner.
        let onX = { (p: SIMD3<Float>) in abs(p.x - corner.x) < 1e-6 }
        let onY = { (p: SIMD3<Float>) in abs(p.y - corner.y) < 1e-6 }
        #expect(result.addedTriangles > 0)
        for t in (result.mesh.triangleCount - result.addedTriangles)..<result.mesh.triangleCount {
            let (a, b, c) = result.mesh.triangle(t)
            #expect([a, b, c].allSatisfy(onX) || [a, b, c].allSatisfy(onY))
        }
    }

    @Test func aCropCornerOfThreeFacesCloses() throws {
        let corner = Self.center + SIMD3(0.02, 0.02, 0.02)
        let cropped = try PrintFixtures.sphere().cropped(to: BoundingBox(min: corner, max: [1, 1, 1]))
        let result = PrintRepair.close(cropped)
        Self.expectPrintable(result)
        #expect(result.cappedLoops == 1)
    }

    @Test func smallHolesAreFilled() throws {
        // Five one-ring holes (six rim vertices each) around the sphere.
        let holes: Set<UInt32> = [
            PrintFixtures.fineVertex(ring: 20, segment: 20), PrintFixtures.fineVertex(ring: 40, segment: 60),
            PrintFixtures.fineVertex(ring: 50, segment: 120), PrintFixtures.fineVertex(ring: 60, segment: 90),
            PrintFixtures.fineVertex(ring: 30, segment: 140),
        ]
        let punched = try PrintFixtures.punching(try PrintFixtures.fineSphere(), around: holes)
        #expect(MeshTopology.check(punched).boundaryLoops == 5)
        let result = PrintRepair.close(punched)
        Self.expectPrintable(result)
        #expect(result.filledHoles == 5 && result.cappedLoops == 0)
        #expect(result.addedTriangles == 5 * 4)
    }

    @Test func aBigHoleStaysAndIsReported() throws {
        // Two small holes on the −X side, then a 100° wide opening on the +X side (not at the bottom).
        let small = try PrintFixtures.punching(
            try PrintFixtures.fineSphere(),
            around: [PrintFixtures.fineVertex(ring: 20, segment: 80), PrintFixtures.fineVertex(ring: 60, segment: 60)])
        let punched = try PrintFixtures.removing(small) { centroid in
            let direction = (centroid - Self.center) / Self.radius
            return direction.x > cos(50 * Float.pi / 180)
        }
        #expect(MeshTopology.check(punched).boundaryLoops == 3)
        let result = PrintRepair.close(punched)
        #expect(result.filledHoles == 2)
        #expect(result.remainingHoles.count == 1)
        #expect(result.remainingHoles.first?.atBottom == false)
        #expect(result.report.boundaryLoops == 1 && result.report.nonManifoldEdges == 0)
        #expect(!result.report.isClosed)
    }

    @Test func aFoldedHoleGetsTheMinimumAreaFill() throws {
        // A slot round three quarters of the cylinder: no plane sees its rim without folding.
        let cylinder = try PrintFixtures.cylinder(radius: 0.04, height: 0.1, segments: 48, rows: 10)
        let slot = try PrintFixtures.removing(cylinder) { c in
            let angle = atan2(-c.z, c.x)
            return c.y > 0.04 && c.y < 0.06 && abs(angle) < 0.75 * Float.pi && (c.x * c.x + c.z * c.z) > 0.0015
        }
        #expect(MeshTopology.check(slot).boundaryLoops == 1)
        let result = PrintRepair.close(slot, options: PrintRepair.Options(maxHolePerimeterShare: 5))
        Self.expectPrintable(result)
        #expect(result.filledHoles == 1)
    }

    @Test func anOpenBottomIsCapped() throws {
        // A scan lifted off the table: the bottom is missing, its rim ragged but near flat.
        let open = try PrintFixtures.removing(try PrintFixtures.sphere()) { $0.y < Self.center.y - 0.8 * Self.radius }
        let loop = MeshTopology.check(open)
        #expect(loop.boundaryLoops == 1)
        let result = PrintRepair.close(open)
        Self.expectPrintable(result)
        #expect(result.cappedLoops == 1)
    }

    @Test func windingAgreesAndFacesOut() throws {
        // Every third triangle turned: neighbours disagree.
        let mixed = try PrintFixtures.turning(try Self.floorCutSphere()) { $0 % 3 == 0 }
        let result = PrintRepair.close(mixed)
        Self.expectPrintable(result)
        #expect(result.flippedTriangles > 0)
        // Inside out: all agree, but the volume comes out negative until the piece is turned.
        let inverted = try PrintFixtures.turning(try Self.floorCutSphere()) { _ in true }
        let outward = PrintRepair.close(inverted)
        Self.expectPrintable(outward)
        #expect(abs(outward.report.signedVolume - result.report.signedVolume) < 1e-9)
    }

    @Test func degenerateAndDuplicateTrianglesGo() throws {
        let cube = try MeshEditingTests.weldedCube()
        var indices = Array(cube.indices)
        indices += indices[0..<3]  // a duplicate of triangle 0
        indices += [indices[3], indices[5], indices[4]]  // triangle 1 back to back: a fin, both go
        indices += [0, 0, 1]  // collapsed
        let result = PrintRepair.close(try TriangleMesh(positions: cube.positions, indices: indices))
        #expect(result.removedTriangles == 4)
        // Dropping the fin opened triangle 1's place: a three-edge hole (flat, so a cap), closed again.
        #expect(result.closedLoops == 1)
        Self.expectPrintable(result)
        #expect(result.mesh.triangleCount == 12)
    }

    @Test func aTextRoundTripStillCaps() throws {
        // A saved edit: USDA keeps six decimals, so the cut rim is flat to a micrometre.
        let saved = try PrintFixtures.roundedToMicrometres(try Self.floorCutSphere(at: -0.45))
        let result = PrintRepair.close(saved)
        Self.expectPrintable(result)
        #expect(result.cappedLoops == 1)
    }

    @Test func theDetailSliderKeepsItClosed() throws {
        let closed = PrintRepair.close(try Self.floorCutSphere())
        let prepared = PrintRepair.prepared(closed, targetTriangles: 1_500)
        Self.expectPrintable(prepared)
        #expect(prepared.mesh.triangleCount <= 1_600)
        #expect(prepared.cappedLoops >= 1)
        #expect(PrintRepair.prepared(closed, targetTriangles: nil).mesh == closed.mesh)
    }

    // MARK: The print preset's files

    /// The scenes of R2: a closed mesh in, and the STL and 3MF of «3D-друк» read back.
    static let scenes = [
        "sphere floor cut", "cube cut", "cylinder cut", "tube cut", "vase cut", "crop corner", "small holes", "open bottom",
        "big hole",
    ]

    static func scene(_ name: String) throws -> TriangleMesh {
        switch name {
        case "sphere floor cut": return try floorCutSphere()
        // Cut through planar quads: a rim vertex on every diagonal, nearly collinear with its neighbours.
        case "vase cut": return DemoModel.vase().clipped(keeping: Plane(normal: [0, 1, 0], point: [0, 0.02, 0]))
        case "cube cut": return try Fixtures.cube().clipped(keeping: Plane(normal: [0, 1, 0], point: [0, 0.03, 0]))
        case "cylinder cut": return try PrintFixtures.cylinder().clipped(keeping: Plane(normal: [0, 1, 0], point: [0, 0.031, 0]))
        case "tube cut": return try PrintFixtures.tube().clipped(keeping: Plane(normal: [0, 1, 0], point: [0, 0.042, 0]))
        case "crop corner":
            let corner = center + SIMD3(0.03, 0.02, 0)
            return try PrintFixtures.sphere().cropped(to: BoundingBox(min: [corner.x, corner.y, -1], max: [1, 1, 1]))
        case "small holes":
            return try PrintFixtures.punching(
                try PrintFixtures.fineSphere(),
                around: [PrintFixtures.fineVertex(ring: 20, segment: 20), PrintFixtures.fineVertex(ring: 40, segment: 60)])
        case "open bottom":
            return try PrintFixtures.removing(try PrintFixtures.sphere()) { $0.y < center.y - 0.8 * radius }
        default:
            return try PrintFixtures.removing(try PrintFixtures.sphere()) { (($0 - center) / radius).x > cos(50 * Float.pi / 180) }
        }
    }

    @Test(arguments: scenes)
    func printPresetFilesAreClosed(_ name: String) throws {
        let mesh = try Self.scene(name)
        let result = PrintRepair.close(mesh)
        let options = ExportPreset.print3D.defaultOptions
        #expect(ExportPreset.print3D.closesMeshForPrinting && ExportPreset.print3D.formats.allSatisfy(\.isForPrinting))
        let stl = try STLReader.read(try MeshExporter.export(result.mesh, format: .stl, options: options, title: name)[0].data)
        let threeMF = try PrintFixtures.mesh(from: try MeshExporter.export(result.mesh, format: .threeMF, options: options, title: name)[0].data)
        let size = try #require(mesh.bounds).size * 1000  // mm
        for file in [stl, threeMF] {
            // No triangle flattens to nothing on the way to millimetres (a reader drops those).
            #expect(file.triangleCount == result.mesh.triangleCount, "\(name)")
            let report = MeshTopology.check(file)
            // Millimetres, Z up: the model's height (Y) is the file's Z.
            let bounds = try #require(file.bounds)
            #expect(abs(bounds.size.z - size.y) < 0.01 && abs(bounds.size.x - size.x) < 0.01)
            if name == "big hole" {
                #expect(report.boundaryEdges > 0 && report.boundaryLoops == 1, "the hole is reported, not hidden")
                #expect(report.nonManifoldEdges == 0)
                continue
            }
            #expect(report.boundaryEdges == 0 && report.nonManifoldEdges == 0, "\(name)")
            #expect(report.inconsistentEdges == 0 && report.signedVolume > 0, "\(name)")
            // In mm³: the repaired model's volume, scaled.
            #expect(abs(report.signedVolume - result.report.signedVolume * 1e9) / (result.report.signedVolume * 1e9) < 1e-3)
        }
    }

    // MARK: Size

    @Test(.tags(.heavy), .heavyRuns, .timeLimit(.minutes(5)))
    func aMillionTrianglesClose() throws {
        // A dense scan, floor cut: about a million triangles with a UV seam, a rim of 1 040 vertices.
        let started = ContinuousClock.now
        let cut = try Self.floorCutSphere(at: -0.9, rings: 520, segments: 1_040)
        let built = ContinuousClock.now
        let check = MeshTopology.check(cut)
        let checked = ContinuousClock.now
        let result = PrintRepair.close(cut)
        let closed = ContinuousClock.now
        print("print repair · \(cut.triangleCount) ▲ · check \(checked - built) · close \(closed - checked) (fixture \(built - started))")
        print("before \(check)")
        print("after \(result.report) capped \(result.cappedLoops) filled \(result.filledHoles) removed \(result.removedTriangles) holes \(result.remainingHoles.prefix(5))")
        #expect(cut.triangleCount > 900_000)
        // The bumps (±0.6 mm) outgrow the ring spacing (0.7 mm): the cut leaves the main rim and
        // dozens of islands and pockets on the plane, all capped together.
        #expect(check.boundaryLoops > 1)
        #expect(result.report.isPrintable && result.cappedLoops == check.boundaryLoops)
    }
}
