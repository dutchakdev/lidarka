import Foundation
import Testing
@testable import MeshCore

@Suite("Plans: turning, scaling, cutting and drawing a model")
struct ModelPlanTests {
    /// A box from `min` to `max`, every face its own four vertices (as a textured mesh has them).
    static func box(_ low: SIMD3<Float>, _ high: SIMD3<Float>) throws -> TriangleMesh {
        try boxes([(low, high)])
    }

    /// The first `rooms` boxes face inwards, as a room is scanned; the rest are things.
    static func boxes(_ boxes: [(SIMD3<Float>, SIMD3<Float>)], rooms: Int = 0) throws -> TriangleMesh {
        var positions: [SIMD3<Float>] = [], indices: [UInt32] = []
        for (number, (low, high)) in boxes.enumerated() {
            for axis in 0..<3 {
                for side in [false, true] {
                    let u = (axis + 1) % 3, v = (axis + 2) % 3
                    let start = UInt32(positions.count)
                    for (du, dv) in [(false, false), (true, false), (true, true), (false, true)] {
                        var p = SIMD3<Float>.zero
                        p[axis] = side ? high[axis] : low[axis]
                        p[u] = du ? high[u] : low[u]
                        p[v] = dv ? high[v] : low[v]
                        positions.append(p)
                    }
                    let quad: [UInt32] = side != (number < rooms) ? [0, 1, 2, 0, 2, 3] : [0, 2, 1, 0, 3, 2]
                    indices += quad.map { start + $0 }
                }
            }
        }
        return try TriangleMesh(positions: positions, indices: indices)
    }

    static func close(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ tolerance: Float = 1e-5) -> Bool {
        vectorLength(a - b) < tolerance
    }

    // MARK: Rotation, known distance, ground

    @Test func rotationsTurnTheRightWay() {
        let quarter = Rotation(axis: [0, 2, 0], angle: .pi / 2)
        #expect(Self.close(quarter.act([0, 0, 1]), [1, 0, 0]))
        #expect(abs(quarter.angle - .pi / 2) < 1e-5)
        for (from, to) in [(SIMD3<Float>(0, 0, 3), SIMD3<Float>(0, 1, 0)), ([0, -1, 0], [0, 1, 0]), ([1, 0, 0], [-1, 0, 0]), ([1, 2, 3], [1, 2, 3])] {
            let turned = Rotation(from: from, to: to).act(from / vectorLength(from))
            #expect(Self.close(turned, to / vectorLength(to)), "\(from) → \(to): \(turned)")
        }
        #expect(Rotation(axis: .zero, angle: 1) == .identity)
        #expect(Rotation(from: .zero, to: [0, 1, 0]) == .identity)
    }

    @Test func aRotatedMeshKeepsItsShapeAndItsNormalsFollow() throws {
        let mesh = try Self.box([0, 0, 0], [1, 2, 3]).withComputedNormals()
        let edit = MeshEdit.rotate(Rotation(axis: [1, 0, 0], angle: .pi / 2), pivot: [0.5, 1, 1.5])
        let turned = edit.apply(to: mesh)
        let size = try #require(turned.bounds).size
        #expect(Self.close(size, [1, 3, 2], 1e-4))
        #expect(turned.indices == mesh.indices)
        let normals = try #require(turned.normals)
        #expect(normals.allSatisfy { abs(vectorLength($0) - 1) < 1e-4 })
        #expect(try JSONDecoder().decode(MeshEdit.self, from: JSONEncoder().encode(edit)) == edit)
    }

    @Test func aKnownDistanceGivesTheScale() throws {
        // 0.5 in the model is 1450 mm on the tape.
        let factor = try #require(KnownDistance.scaleFactor(from: [0, 0, 0], to: [0.3, 0.4, 0], millimetres: 1_450))
        #expect(abs(factor - 2.9) < 1e-5)
        let mesh = try Self.box([0, 0, 0], [0.3, 0.4, 1]).scaled(by: factor, about: .zero)
        let size = try #require(mesh.bounds).size
        #expect(abs((size.x * size.x + size.y * size.y).squareRoot() - 1.45) < 1e-4)
        #expect(KnownDistance.scaleFactor(from: [1, 1, 1], to: [1, 1, 1], millimetres: 100) == nil)
        #expect(KnownDistance.scaleFactor(from: .zero, to: [1, 0, 0], millimetres: 0) == nil)
        #expect(KnownDistance.scaleFactor(from: .zero, to: [1, 0, 0], millimetres: .infinity) == nil)
    }

    @Test func threePointsOnTheFloorLevelTheModel() throws {
        let tilt = Rotation(axis: [1, 0, 0.4], angle: 0.6)
        let mesh = try Self.box([-1, 0, -2], [1, 1, 2]).rotated(by: tilt, about: .zero)
        let floor = [SIMD3<Float>(-0.8, 0, -1.5), [0.9, 0, -1], [0.1, 0, 1.8]].map(tilt.act)
        let centre = try #require(mesh.bounds).center
        // Whichever way round the points are tapped, the model ends up above the floor.
        for order in [[0, 1, 2], [2, 1, 0]] {
            let rotation = try #require(GroundAlignment.rotation(floor[order[0]], floor[order[1]], floor[order[2]], centre: centre))
            let level = mesh.rotated(by: rotation, about: .zero)
            let bounds = try #require(level.bounds)
            #expect(abs(bounds.size.y - 1) < 1e-3)
            #expect(abs(bounds.min.y) < 1e-3)
        }
        // A sliver is refused whichever corner is tapped first.
        let sliver = [SIMD3<Float>(0, 0, 0), [4, 0, 0], [0, 0, 0.1]]
        for order in [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]] {
            #expect(GroundAlignment.rotation(sliver[order[0]], sliver[order[1]], sliver[order[2]], centre: [0, 1, 0]) == nil)
        }
        // On one line there is no plane.
        #expect(GroundAlignment.rotation([0, 0, 0], [1, 0, 0], [2, 0, 0.001], centre: [0, 1, 0]) == nil)
        #expect(GroundAlignment.rotation([0, 0, 0], [0, 0, 0], [2, 0, 1], centre: [0, 1, 0]) == nil)
    }

    // MARK: Plans

    /// A 4.2 × 3.1 m room, 2.6 m high, with a table; turned 20° as a scan would be.
    static func room(yaw: Float = 0) throws -> TriangleMesh {
        try boxes([([0, 0, 0], [4.2, 2.6, 3.1]), ([1, 0, 1], [2.2, 0.75, 1.8])], rooms: 1)
            .rotated(by: Rotation(axis: [0, 1, 0], angle: yaw), about: .zero)
    }

    @Test func aRoomIsCutAtTheStoreyAndMeasured() throws {
        let maker = try #require(PlanMaker(Self.room()))
        #expect(maker.yaw == 0)
        let cut = try #require(maker.suggestedCut(.top))
        #expect(cut == 1.2)
        #expect(maker.suggestedCut(.top, isMetric: false) == nil)
        #expect(maker.suggestedCut(.front) == nil)
        let plan = try #require(maker.plan(.top, cut: cut, pixels: 420))
        #expect(abs(plan.width - 4.2) < 1e-3 && abs(plan.height - 3.1) < 1e-3)
        // The cut passes over the table: only the walls.
        #expect(plan.section.count == 1)
        let walls = try #require(plan.section.first)
        #expect(walls.isClosed && walls.points.count == 4)
        let floor = try #require(plan.room)
        #expect(abs(floor.area - 13.02) < 0.01)
        #expect(abs(floor.centre.x - 2.1) < 0.01 && abs(floor.centre.y - 1.55) < 0.01)
        // Below the table's top the table is cut too.
        let low = try #require(maker.plan(.top, cut: 0.5, pixels: 420))
        #expect(low.section.count == 2)
        #expect(abs(low.section[1].area - 1.2 * 0.8) < 0.01)
        // What shows from above is the table's top, brighter than nothing and opaque.
        #expect(plan.image.width == 420 && plan.image.height == 310)
        #expect(plan.image.isOpaque)
    }

    /// A cabinet exactly as tall as the cut: rounding along the way to its top doesn't speckle it.
    @Test func aSurfaceInTheCutPlaneIsWhole() throws {
        let mesh = try Self.boxes([([0, 0, 0], [4.2, 2.6, 3.1]), ([0.3, 0, 0.7], [0.85, 1.2, 2.3])])
        let image = try #require(PlanMaker(mesh)?.plan(.top, cut: 1.2, pixels: 840)).image
        // Row 0 is the far wall, 200 pixels to the meter.
        let greys = Set((160..<440).flatMap { y in (80..<160).map { x in image.pixels[(y * image.width + x) * 4] } })
        #expect(greys.count == 1, "\(greys.sorted())")
    }

    @Test(arguments: [Float(0.35), -0.35, 0.7, 1.3])
    func aTurnedRoomIsStraightened(_ yaw: Float) throws {
        let maker = try #require(PlanMaker(Self.room(yaw: yaw)))
        let plan = try #require(maker.plan(.top, cut: 1.2, pixels: 420))
        let sides = [plan.width, plan.height].sorted()
        #expect(abs(sides[0] - 3.1) < 0.01 && abs(sides[1] - 4.2) < 0.01, "\(sides)")
        let floor = try #require(plan.room?.area)
        #expect(abs(floor - 13.02) < 0.02)
    }

    @Test func aRoundModelIsNotTurned() throws {
        let maker = try #require(PlanMaker(DemoModel.vase()))
        #expect(maker.yaw == 0)
        #expect(maker.suggestedCut(.top) == nil)
        let front = try #require(maker.plan(.front, pixels: 500))
        #expect(front.section.isEmpty && front.room == nil)
        #expect(abs(front.height - 0.246) < 1e-3)
        #expect(front.outline.count == 1)
        // The silhouette's extent is the model's, to a pixel.
        let pixel = front.height / 500
        let ys = try #require(front.outline.first).points.map(\.y)
        let highest = try #require(ys.max()), lowest = try #require(ys.min())
        #expect(abs(highest - 0.246) < 2 * pixel && abs(lowest) < 2 * pixel)
        // Cut across the belly: the outer and the inner wall, both closed.
        let cut = try #require(maker.plan(.top, cut: 0.09, pixels: 500))
        #expect(cut.section.count == 2 && cut.section.allSatisfy(\.isClosed))
        let outer = Double(DemoModel.outerRadius(0.09))
        #expect(abs(cut.section[0].area - .pi * outer * outer) / (.pi * outer * outer) < 0.02)
    }

    /// Right and left, up and down: a step tells every side of the sheet from the others.
    @Test func everySideFacesTheRightWay() throws {
        // Low in front (+z) and on the left (−x), a tall post at the back on the right.
        let mesh = try Self.boxes([([0, 0, 0], [3, 0.5, 2]), ([2, 0, 0], [3, 2, 1])])
        let maker = try #require(PlanMaker(mesh))
        func opaque(_ plan: ModelPlan, _ x: Double, _ y: Double) -> Bool {
            let column = Int(x / plan.width * Double(plan.image.width))
            let row = Int((1 - y / plan.height) * Double(plan.image.height))
            return plan.image.pixels[(row * plan.image.width + column) * 4 + 3] > 0
        }
        let front = try #require(maker.plan(.front, pixels: 300))
        #expect(opaque(front, 2.5, 1.5) && !opaque(front, 0.5, 1.5) && opaque(front, 0.5, 0.25))
        // From the right (+x) the back (z = 0) is on the right.
        let side = try #require(maker.plan(.side, pixels: 300))
        #expect(opaque(side, 1.5, 1.5) && !opaque(side, 0.5, 1.5))
        // From above, cut over the low part: the post is a square at the back (top) right.
        let top = try #require(maker.plan(.top, cut: 1, pixels: 300))
        let post = try #require(top.section.first)
        #expect(post.points.allSatisfy { $0.x > 1.99 && $0.y > 0.99 })
        #expect(abs(post.area - 1) < 0.01)
    }

    @Test func theTextureShowsStraightOn() throws {
        // A 2 × 1 m picture on a wall: left half red, right half blue.
        let mesh = try TriangleMesh(
            positions: [[0, 0, 0], [2, 0, 0], [2, 1, 0], [0, 1, 0]], indices: [0, 1, 2, 0, 2, 3],
            uvs: [[0, 0], [1, 0], [1, 1], [0, 1]])
        let texture = try #require(RGBAImage(width: 2, height: 1, pixels: [255, 0, 0, 255, 0, 0, 255, 255]))
        let plan = try #require(PlanMaker(mesh)?.plan(.front, texture: texture, pixels: 200))
        func colour(_ x: Int, _ y: Int) -> [UInt8] {
            let start = (y * plan.image.width + x) * 4
            return Array(plan.image.pixels[start..<start + 4])
        }
        // Next to the texels' centres: almost pure colours, whichever way they blend.
        let left = colour(50, 50), right = colour(150, 50)
        #expect(left[0] > 245 && left[2] < 10 && left[3] == 255, "\(left)")
        #expect(right[2] > 245 && right[0] < 10 && right[3] == 255, "\(right)")
    }

    @Test func aCutBelowEverythingAndAnEmptyMeshGiveNoPlan() throws {
        #expect(PlanMaker(try TriangleMesh(positions: [[0, 0, 0]], indices: [])) == nil)
        let maker = try #require(PlanMaker(Self.room()))
        #expect(maker.plan(.top, cut: -1) == nil)
        #expect(maker.depth(.top) == 2.6)
    }

    // MARK: Lines

    @Test func simplifyingKeepsCornersAndDropsTheRest() {
        var points: [SIMD2<Double>] = []
        for i in 0..<40 { points.append([Double(i) / 10, i % 2 == 0 ? 0 : 0.001]) }
        points += [[4, 3], [0, 3]]
        let line = PlanLine(points: points, isClosed: true).simplified(tolerance: 0.01)
        #expect(line.points.count <= 5)
        #expect(abs(line.area - 12) < 0.2)
        let open = PlanLine(points: [[0, 0], [1, 0.0001], [2, 0]], isClosed: false).simplified(tolerance: 0.01)
        #expect(open.points == [[0, 0], [2, 0]])
        #expect(open.area == 0 && open.length == 2)
    }

    @Test func segmentsJoinIntoLines() {
        let lines = LineChain.join([(3, 4), (1, 2), (2, 3), (10, 11), (11, 12), (12, 10)])
        #expect(lines.count == 2)
        #expect(lines.contains { !$0.isClosed && ($0.keys == [1, 2, 3, 4] || $0.keys == [4, 3, 2, 1]) })
        #expect(lines.contains { $0.isClosed && Set($0.keys) == [10, 11, 12] })
    }

    // MARK: DXF

    @Test func dxfIsMillimetresOnItsLayers() throws {
        let plan = try #require(PlanMaker(Self.room())?.plan(.top, cut: 1.2, pixels: 420))
        let lines = try #require(String(data: DXFWriter.write(plan), encoding: .ascii)).components(separatedBy: "\r\n")
        // Group codes and values alternate; the file ends with EOF.
        #expect(lines.last == "" && lines.count % 2 == 1)
        #expect(stride(from: 0, to: lines.count - 1, by: 2).allSatisfy { Int(lines[$0]) != nil })
        #expect(lines[lines.count - 2] == "EOF")
        #expect(lines.filter { $0 == "POLYLINE" }.count == plan.section.count + plan.outline.count)
        #expect(lines.contains("4200") && lines.contains("3100"))
        for layer in ["SECTION", "OUTLINE", "DIMENSIONS"] { #expect(lines.contains(layer)) }
        // Without a real size: the shape, a note, no numbers to trust.
        let unknown = String(decoding: DXFWriter.write(plan, isMetric: false), as: UTF8.self)
        #expect(!unknown.contains("1 mm"))
        #expect(unknown.contains("SIZE NOT SET") && !unknown.contains("\r\nTEXT\r\n8\r\nDIMENSIONS\r\n10\r\n2100"))
        // For a look with other tools: LK_WRITE_DXF=<folder>.
        if let folder = ProcessInfo.processInfo.environment["LK_WRITE_DXF"] {
            let url = URL(fileURLWithPath: folder)
            try DXFWriter.write(plan).write(to: url.appendingPathComponent("room.dxf"))
            try DXFWriter.write(plan, isMetric: false).write(to: url.appendingPathComponent("room-unknown.dxf"))
            try PNGEncoder.encode(plan.image).write(to: url.appendingPathComponent("room.png"))
            let vase = try #require(PlanMaker(DemoModel.vase())?.plan(.front, pixels: 900))
            try DXFWriter.write(vase).write(to: url.appendingPathComponent("vase.dxf"))
            try PNGEncoder.encode(vase.image).write(to: url.appendingPathComponent("vase.png"))
        }
    }

    @Test func dxfNumbersNeverDependOnTheLocale() {
        #expect(DXFWriter.number(4_200) == "4200")
        #expect(DXFWriter.number(0.126) == "0.13")
        #expect(DXFWriter.number(-0.05) == "-0.05")
        #expect(DXFWriter.number(12.5) == "12.5")
        #expect(DXFWriter.number(-0.001) == "0")
        #expect(DXFWriter.number(.nan) == "0")
    }

    /// Only a cut line that goes round the room has an area: not one round furniture, nor walls with a
    /// doorway between them. Of a thick wall's two faces the inner one is the room.
    @Test func theAreaIsTheRoomsOrNothing() throws {
        let walls: [(SIMD3<Float>, SIMD3<Float>)] = [
            ([0, 0, 0], [4, 2.5, 0.1]), ([0, 0, 2.9], [4, 2.5, 3]), ([0, 0, 0.1], [0.1, 2.5, 2.9]), ([1, 0, 1], [3, 2, 2]),
        ]
        let open = try #require(PlanMaker(Self.boxes(walls))?.plan(.top, cut: 1.2, pixels: 200))
        #expect(open.section.count == 4)
        #expect(open.room == nil)

        // Thick walls, and in the room a block taller than the cut that fills more than half of it.
        let block = (SIMD3<Float>(0.5, 0, 0.5), SIMD3<Float>(3.5, 2, 3.5))
        let thick = try Self.boxes([([0.2, 0, 0.2], [3.8, 2.5, 3.8]), ([0, 0, 0], [4, 2.5, 4]), block], rooms: 1)
        let plan = try #require(PlanMaker(thick)?.plan(.top, cut: 1.2, pixels: 200))
        #expect(plan.section.count == 3 && plan.section.allSatisfy(\.isClosed))
        #expect(plan.section.filter(\.enclosesSpace).count == 1)
        #expect(abs((plan.room?.area ?? 0) - 12.96) < 1e-3)
        // The block alone (a cabinet, a car) isn't a room.
        let alone = try #require(PlanMaker(Self.boxes([block]))?.plan(.top, cut: 1.2, pixels: 200))
        #expect(alone.section.count == 1 && alone.section[0].isClosed && alone.room == nil)
        #expect(try #require(PlanMaker(thick.rotated(by: Rotation(axis: [0, 1, 0], angle: 0.5), about: .zero))?
            .plan(.top, cut: 1.2, pixels: 200)).room != nil)
    }

    /// Walls scanned as separate patches meet with a seam: the cut goes on over it. A doorway stays.
    @Test(arguments: [(Float(0.002), true), (0.8, false)])
    func seamsAreJoinedAndDoorwaysAreNot(_ gap: Float, _ isRoom: Bool) throws {
        /// A wall of two triangles, facing the room when the walls go round it from (0, 0) to (0, 3).
        var positions: [SIMD3<Float>] = [], indices: [UInt32] = []
        func wall(_ a: SIMD2<Float>, _ b: SIMD2<Float>) {
            let start = UInt32(positions.count)
            positions += [[a.x, 0, a.y], [b.x, 0, b.y], [b.x, 2.5, b.y], [a.x, 2.5, a.y]]
            indices += [0, 2, 1, 0, 3, 2].map { start + $0 }
        }
        // Each wall stops short of the next corner.
        wall([0, 0], [0, 3 - gap])
        wall([0, 3], [4 - gap, 3])
        wall([4, 3], [4, gap])
        wall([4, 0], [gap, 0])
        let plan = try #require(PlanMaker(try TriangleMesh(positions: positions, indices: indices))?.plan(.top, cut: 1.2, pixels: 400))
        #expect(plan.section.count == (isRoom ? 1 : 4))
        #expect((plan.room != nil) == isRoom)
        if isRoom { #expect(abs((plan.room?.area ?? 0) - 12) < 0.05) }
    }

    @Test func theOutlineFollowsShapesAndHolesAndSkipsSpeckles() throws {
        let side = 400
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        func fill(_ xs: Range<Int>, _ ys: Range<Int>, _ alpha: UInt8 = 255) {
            for y in ys { for x in xs { pixels[(y * side + x) * 4 + 3] = alpha } }
        }
        // Speckles everywhere below, over them nothing; above, a shape with a hole up to the edges.
        for y in stride(from: 200, to: side - 2, by: 4) { for x in stride(from: 0, to: side - 2, by: 4) { fill(x..<x + 2, y..<y + 2) } }
        fill(0..<100, 0..<100)
        fill(20..<60, 20..<50, 0)
        // Touches it by a corner only.
        fill(100..<150, 100..<150)
        let lines = PixelOutline.lines(of: try #require(RGBAImage(width: side, height: side, pixels: pixels)), minimumPixels: 24)
            .map { PlanLine(points: $0, isClosed: true) }
        #expect(lines.map(\.area).sorted() == [1_200, 2_500, 10_000])
        #expect(lines.allSatisfy { $0.points.count == 4 })
    }

    @Test func theCentreOfALine() {
        // An L: the centre of its area, not of its corners.
        let shape = PlanLine(points: [[1, 1], [5, 1], [5, 2], [2, 2], [2, 5], [1, 5]], isClosed: true)
        #expect(abs(shape.area - 7) < 1e-9)
        #expect(abs(shape.centre.x - (4 * 3 + 3 * 1.5) / 7) < 1e-9)
        #expect(PlanLine(points: [[0, 0], [2, 4]], isClosed: false).centre == [1, 2])
    }

    // MARK: The A4 sheet

    @Test func theSheetTakesTheLargestStandardScale() throws {
        // 4.2 × 3.1 m: 1:25 needs 168 × 124 mm, which an upright A4 has room for.
        let room = try #require(PlanSheet(planWidth: 4.2, planHeight: 3.1, isMetric: true))
        #expect(room.scale == 25)
        #expect(room.pageWidth == 210 && room.pageHeight == 297)
        #expect(abs(room.width - 168) < 1e-9 && abs(room.height - 124) < 1e-9)
        // A long facade lies on its side.
        let facade = try #require(PlanSheet(planWidth: 24, planHeight: 9, isMetric: true))
        #expect(facade.scale == 100 && facade.pageWidth == 297)
        // A small thing is drawn full size, never larger.
        #expect(PlanSheet(planWidth: 0.03, planHeight: 0.05, isMetric: true)?.scale == 1)
        #expect(PlanSheet(planWidth: 0, planHeight: 0, isMetric: true) == nil)
        #expect(PlanSheet(planWidth: .nan, planHeight: 1, isMetric: true) == nil)
    }

    @Test(arguments: [(4.2, 3.1), (0.144, 0.246), (30, 2), (2, 30), (900, 700), (0.01, 0.0)])
    func theDrawingAndItsDimensionsStayOnThePage(_ size: (Double, Double)) throws {
        for isMetric in [true, false] {
            let sheet = try #require(PlanSheet(planWidth: size.0, planHeight: size.1, isMetric: isMetric))
            #expect(sheet.left >= PlanSheet.margin - 1e-6)
            #expect(sheet.top >= PlanSheet.margin + PlanSheet.dimensionBand - 1e-6)
            #expect(sheet.left + sheet.width + PlanSheet.dimensionBand <= sheet.pageWidth - PlanSheet.margin + 1e-6)
            #expect(
                sheet.top + sheet.height + PlanSheet.titleGap + PlanSheet.titleHeight
                    <= sheet.pageHeight - PlanSheet.margin + 1e-6)
            // Without a real size there is no scale to print, and the drawing fills the page.
            #expect((sheet.scale == nil) == !isMetric)
            if let scale = sheet.scale { #expect(abs(sheet.width * Double(scale) / 1_000 - size.0) < 1e-9) }
        }
    }

    @Test func theHistoryKnowsWhetherTheSizeWasSet() {
        var history = EditHistory()
        history.push(.crop(BoundingBox(min: .zero, max: [1, 1, 1])))
        #expect(!history.setsScale && history.scaleFactor == 1)
        history.push(.scale(factor: 2, pivot: .zero))
        history.push(.scale(factor: 1.5, pivot: .zero))
        #expect(history.setsScale && history.scaleFactor == 3)
        history.undo()
        history.undo()
        #expect(!history.setsScale)
        #expect(MeshEdit.rotate(.identity, pivot: .zero).changesFraming && !history.edits[0].changesFraming)
    }
}
