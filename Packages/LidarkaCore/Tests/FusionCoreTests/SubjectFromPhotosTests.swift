import Foundation
@testable import FusionCore
import MeshCore
import Testing

/// A bottle and a bowl of one colour, photographed all round: finding them (`SubjectFinder`) and mending what
/// photogrammetry makes of them (`SilhouetteFit`).
@Suite("A thing from photos: its box, strays, plain surfaces")
struct SubjectFromPhotosTests {
    static let camera = CameraIntrinsics(fx: 300, fy: 300, cx: 119.5, cy: 89.5, width: 240, height: 180)
    /// Metres: a body, shoulders, a cap.
    static let bottle: [SIMD2<Float>] = [
        SIMD2(0, 0), SIMD2(0.018, 0), SIMD2(0.018, 0.038), SIMD2(0.01, 0.042), SIMD2(0.01, 0.08), SIMD2(0, 0.08),
    ]

    /// The profile (radius, height) turned round +y. `dent` scales the radius at an angle and a height.
    static func lathe(_ profile: [SIMD2<Float>], dent: (Float, Float) -> Float = { _, _ in 1 }) throws -> TriangleMesh {
        var ring: [SIMD2<Float>] = []
        for (a, b) in zip(profile, profile.dropFirst()) {
            let count = max(1, Int((length(SIMD3(b - a, 0)) / 0.002).rounded(.up)))
            for i in 0..<count { ring.append(a + (b - a) * Float(i) / Float(count)) }
        }
        ring.append(profile.last!)
        let around = 72
        var positions: [SIMD3<Float>] = [], indices: [UInt32] = []
        for point in ring {
            for i in 0..<around {
                let angle = Float(i) / Float(around) * 2 * .pi, radius = point.x * dent(angle, point.y)
                positions.append(SIMD3(radius * cosf(angle), point.y, radius * sinf(angle)))
            }
        }
        for r in 0..<(ring.count - 1) {
            for i in 0..<around {
                let a = UInt32(r * around + i), b = UInt32(r * around + (i + 1) % around)
                let c = a + UInt32(around), d = b + UInt32(around)
                indices += [a, c, b, b, c, d]
            }
        }
        return try TriangleMesh(positions: positions, indices: indices)
    }

    /// Two circles of photos, the way the camera leads.
    static let poses = SyntheticScene.orbit(target: SIMD3(0, 0.04, 0), radius: 0.2, height: 0.06, count: 10)
        + SyntheticScene.orbit(target: SIMD3(0, 0.04, 0), radius: 0.15, height: 0.16, count: 6, startAngle: 0.3)

    static func outline(_ mesh: TriangleMesh, from pose: RigidTransform) -> [Bool] {
        MeshRasterizer.render(mesh, cameraToWorld: pose, intrinsics: camera, near: 0.001).triangle.map { $0 >= 0 }
    }

    static func photo(_ mesh: TriangleMesh, from pose: RigidTransform) throws -> SubjectFinder.View {
        let mask = try #require(ObjectMask(width: camera.width, height: camera.height, instances: outline(mesh, from: pose).map { $0 ? 3 : 0 }))
        return SubjectFinder.View(cameraToWorld: pose, intrinsics: camera.scaled(toWidth: 1280, height: 960), mask: mask)
    }

    /// The table's points round the thing, as the session's cloud has them.
    static let table: [SIMD3<Float>] = {
        var points: [SIMD3<Float>] = []
        for x in -12...12 {
            for z in -12...12 {
                let roughness = Float((x * 7 + z * 13) % 3 - 1) * 0.0002
                points.append(SIMD3(Float(x) * 0.008, roughness, Float(z) * 0.008))
            }
        }
        return points
    }()

    // MARK: Finding

    @Test func theBoxHoldsTheThingAndEndsAtTheTable() throws {
        let mesh = try Self.lathe(Self.bottle)
        let region = try SubjectFinder.locate(try Self.poses.map { try Self.photo(mesh, from: $0) }, cloud: Self.table).get()
        #expect(region.views.count == Self.poses.count && region.strays.isEmpty && region.hasSupport)
        #expect(abs(region.size.y - 0.08) < 0.008 && abs(region.size.x - 0.036) < 0.013 && abs(region.size.z - 0.036) < 0.013)
        // In its own space it stands on y = 0, a hair above the table.
        let foot = region.worldToUpright.apply(.zero)
        #expect(foot.y < 0 && foot.y > -0.003 && abs(foot.x) < 0.003 && abs(foot.z) < 0.003)
        #expect(length(region.center - SIMD3(0, 0.04, 0)) < 0.005)
    }

    /// Photos that know nothing about down: the session's world leans.
    @Test func whatItStandsOnSaysWhichWayIsUp() throws {
        let mesh = try Self.lathe(Self.bottle)
        let lean = Float(9) * .pi / 180, c = cosf(lean), s = sinf(lean)
        let leaning = RigidTransform(columns: (SIMD3(c, s, 0), SIMD3(-s, c, 0), SIMD3(0, 0, 1)), translation: SIMD3(0.1, 0.2, 0.3))
        let photos = try Self.poses.map { pose in
            var photo = try Self.photo(mesh, from: pose)
            photo.cameraToWorld = leaning.composed(with: pose)
            return photo
        }
        let region = try SubjectFinder.locate(photos, cloud: Self.table.map(leaning.apply)).get()
        #expect(region.hasSupport)
        let up = region.worldToUpright.inverse.rotate(SIMD3(0, 1, 0))
        #expect(dot(up, leaning.rotate(SIMD3(0, 1, 0))) > cosf(1 * .pi / 180))
        #expect(abs(region.size.y - 0.08) < 0.008)
    }

    /// The person moved the bottle after the first two photos: a little, or to where it wasn't at all.
    @Test(arguments: [SIMD3<Float>(-0.008, 0, 0.012), SIMD3<Float>(-0.03, 0, 0.045)])
    func photosOfTheThingElsewhereAreLeftOut(_ shift: SIMD3<Float>) throws {
        let mesh = try Self.lathe(Self.bottle)
        let moved = try TriangleMesh(positions: mesh.positions.map { $0 + shift }, indices: mesh.indices)
        let photos = try Self.poses.enumerated().map { try Self.photo($0.offset < 2 ? moved : mesh, from: $0.element) }
        let region = try SubjectFinder.locate(photos, cloud: Self.table).get()
        #expect(region.strays == [0, 1] && region.views == Array(2..<Self.poses.count))
    }

    /// A place the session lost its head about: left aside, not a crash.
    @Test(arguments: [Float.infinity, .nan, 1e30])
    func aPhotoFromNowhereIsNoUse(_ number: Float) throws {
        let mesh = try Self.lathe(Self.bottle)
        var photos = try Self.poses.map { try Self.photo(mesh, from: $0) }
        photos[3].cameraToWorld.translation.x = number
        photos[5].intrinsics.fx = number
        let region = try SubjectFinder.locate(photos, cloud: Self.table + [SIMD3(number, 0, 0)]).get()
        #expect(!region.views.contains(3) && !region.views.contains(5) && region.views.count == Self.poses.count - 2)
        #expect(abs(region.size.y - 0.08) < 0.008)
        let count = Self.camera.width * Self.camera.height
        let view = SilhouetteFit.View(
            cameraToModel: photos[3].cameraToWorld, intrinsics: Self.camera, inside: [Bool](repeating: true, count: count),
            luma: [UInt8](repeating: 0, count: count))
        #expect(view == nil)
    }

    @Test func photosOfNoOneThingHaveNone() throws {
        let mesh = try Self.lathe(Self.bottle)
        // Looking out of the middle: a room.
        let room = Self.poses.map { pose in
            RigidTransform.lookAt(eye: SIMD3(0, 0.04, 0), target: pose.translation)
        }
        #expect(SubjectFinder.locate(try room.map { try Self.photo(mesh, from: $0) }, cloud: []) == .failure(.noFocus))
        #expect(SubjectFinder.locate(try Self.poses.prefix(4).map { try Self.photo(mesh, from: $0) }, cloud: []) == .failure(.tooFewViews(4)))
        // Vision found nothing.
        let empty = try Self.poses.map { pose in
            var photo = try Self.photo(mesh, from: pose)
            photo.mask = try #require(ObjectMask(width: 240, height: 180, instances: [UInt8](repeating: 0, count: 240 * 180)))
            return photo
        }
        #expect(SubjectFinder.locate(empty, cloud: []) == .failure(.tooFewSegments(0)))
    }

    // MARK: Mending

    static func views(of mesh: TriangleMesh) throws -> [SilhouetteFit.View] {
        try poses.map { pose in
            try #require(SilhouetteFit.View(
                cameraToModel: pose, intrinsics: camera, inside: outline(mesh, from: pose),
                luma: [UInt8](repeating: 90, count: camera.width * camera.height)))
        }
    }

    static let options = SilhouetteFit.Options(resolution: 72, targetTriangles: 12_000)

    @Test(.tags(.heavy), .heavyRuns) func dentsInAPlainSurfaceAreFilled() throws {
        let truth = try Self.lathe(Self.bottle)
        // One side sunk by up to a third: what a plain surface does to photogrammetry.
        let dented = try Self.lathe(Self.bottle) { angle, _ in 1 - 0.35 * max(0, cosf(angle)) }
        let fit = try #require(SilhouetteFit.fit(dented, to: try Self.views(of: truth), options: Self.options))
        #expect(fit.report.before < 0.93 && fit.report.after > 0.95 && fit.report.isBetter && fit.report.plain > 0.9)
        let bounds = try #require(fit.mesh.bounds)
        #expect(abs(bounds.max.x - 0.018) < 0.002 && abs(bounds.max.y - 0.08) < 0.003 && abs(bounds.min.y) < 0.002)
        // The cap's sunk side is round again.
        let cap = fit.mesh.positions.filter { $0.y > 0.055 && $0.y < 0.07 && $0.x > 0.7 * (($0.x * $0.x + $0.z * $0.z).squareRoot()) }
        let radius = cap.map { ($0.x * $0.x + $0.z * $0.z).squareRoot() }.reduce(0, +) / Float(max(cap.count, 1))
        #expect(!cap.isEmpty && abs(radius - 0.01) < 0.0015)
    }

    /// A square box whose one side sank, with a glint at the bottom of the dent: texture, but in the wrong place.
    @Test(.tags(.heavy), .heavyRuns) func aGlintInADentDoesNotHoldItOpen() throws {
        func square(_ angle: Float) -> Float { 1 / max(abs(cosf(angle)), abs(sinf(angle))) }
        func isGlint(_ angle: Float, _ height: Float) -> Bool { cosf(angle) > 0.97 && abs(height - 0.04) < 0.009 }
        let box: [SIMD2<Float>] = [SIMD2(0, 0), SIMD2(0.022, 0), SIMD2(0.022, 0.08), SIMD2(0, 0.08)]
        let truth = try Self.lathe(box) { angle, _ in square(angle) }
        let dented = try Self.lathe(box) { angle, height in
            square(angle) * (1 - 0.5 * max(0, cosf(angle)) * max(0, 1 - powf((height - 0.04) / 0.038, 2)))
        }
        let views = try Self.poses.map { pose in
            let raster = MeshRasterizer.render(dented, cameraToWorld: pose, intrinsics: Self.camera, near: 0.001)
            let luma = raster.triangle.indices.map { index -> UInt8 in
                guard raster.triangle[index] >= 0 else { return 90 }
                let (a, b, c) = dented.triangle(Int(raster.triangle[index])), middle = (a + b + c) / 3
                return isGlint(atan2f(middle.z, middle.x), middle.y) && middle.x > 0 ? UInt8(index * 7919 % 200) : 90
            }
            return try #require(SilhouetteFit.View(
                cameraToModel: pose, intrinsics: Self.camera, inside: Self.outline(truth, from: pose), luma: luma))
        }
        let fit = try #require(SilhouetteFit.fit(dented, to: views, options: Self.options))
        let side = fit.mesh.positions.filter { $0.x > 0 && abs($0.z) < 0.006 && abs($0.y - 0.04) < 0.01 }
        // The dent's bottom was at 0.011; between the photos' outlines a side may bulge a little.
        #expect(!side.isEmpty && side.allSatisfy { $0.x > 0.02 && $0.x < 0.028 })
    }

    /// Thin walls are finer than the grid: the model stays as it was, or is mended with its hollow.
    @Test(.tags(.heavy), .heavyRuns) func aBowlIsNeverFilledIn() throws {
        func bowl(_ side: Float) -> [SIMD2<Float>] {
            [SIMD2(0, 0), SIMD2(0.015, 0), SIMD2(0.03 * side, 0.03), SIMD2(0.026 * side, 0.03), SIMD2(0.012, 0.006), SIMD2(0, 0.006)]
        }
        let truth = try Self.lathe(bowl(1))
        let shrunk = try Self.lathe(bowl(1)) { angle, height in height > 0.004 ? 1 - 0.2 * max(0, cosf(angle)) : 1 }
        guard let fit = SilhouetteFit.fit(shrunk, to: try Self.views(of: truth), options: Self.options) else { return }
        // Straight down into it: the bottom, not a lid.
        let middle = fit.mesh.positions.filter { ($0.x * $0.x + $0.z * $0.z).squareRoot() < 0.006 && $0.y > 0.002 }
        #expect(!middle.isEmpty && middle.allSatisfy { $0.y < 0.014 })
    }

    @Test func aModelThatFillsItsOutlinesIsLeftAlone() throws {
        let truth = try Self.lathe(Self.bottle)
        #expect(SilhouetteFit.fit(truth, to: try Self.views(of: truth), options: Self.options) == nil)
        let dented = try Self.lathe(Self.bottle) { angle, _ in 1 - 0.35 * max(0, cosf(angle)) }
        #expect(SilhouetteFit.fit(dented, to: Array(try Self.views(of: truth).prefix(5)), options: Self.options) == nil)
        #expect(SilhouetteFit.fit(dented, to: try Self.views(of: truth), options: Self.options, isCancelled: { true }) == nil)
    }

    /// The table next to the thing doesn't get on it.
    @Test func aPhotoColoursOnlyWhatIsWellInsideItsOutline() throws {
        let mesh = try Self.lathe(Self.bottle)
        let view = try #require(try Self.views(of: mesh).first)
        let keyframe = SilhouetteFit.keyframe(view, of: mesh, photo: Self.camera.scaled(toWidth: 1280, height: 960))
        let depths = try #require(keyframe.depth).depth
        // At half the outline's resolution.
        #expect(keyframe.intrinsics.width == 1280 && depths.count == 120 * 90)
        var coloured = 0
        for y in 0..<90 {
            for x in 0..<120 where depths[y * 120 + x] > 0.001 {
                coloured += 1
                // Two of the outline's pixels in from its edge, on every side.
                for (i, j) in [(0, 0), (1, 1), (-2, 0), (3, 0), (0, -2), (0, 3)] {
                    let u = 2 * x + i, v = 2 * y + j
                    #expect(u >= 0 && v >= 0 && u < 240 && v < 180 && view.inside[v * 240 + u])
                }
            }
        }
        // And no more than its edge is lost.
        #expect(Double(4 * coloured) > 0.8 * Double(view.inside.count { $0 }))
    }
}

@Suite("Where the thing is in the picture")
struct ObjectFramingTests {
    /// Rectangles (x, y, width, height) with labels 1, 2, …
    private func mask(_ boxes: [(Int, Int, Int, Int)]) throws -> ObjectMask {
        var instances = [UInt8](repeating: 0, count: 100 * 80)
        for (index, box) in boxes.enumerated() {
            for y in box.1..<(box.1 + box.3) { for x in box.0..<(box.0 + box.2) { instances[y * 100 + x] = UInt8(index + 1) } }
        }
        return try #require(ObjectMask(width: 100, height: 80, instances: instances))
    }

    @Test func theInstanceInTheMiddleIsTheThing() throws {
        // A larger one stands behind, at the side.
        let framing = try #require(ObjectFraming(try mask([(0, 0, 30, 80), (40, 30, 20, 40)])))
        #expect(framing.middle == SIMD2(0.5, 0.625) && abs(framing.size.x - 0.2) < 1e-9 && framing.size.y == 0.5 && framing.offset == 0.25)
        #expect(abs(framing.centroid.x - 0.5) < 1e-9 && abs(framing.centroid.y - 0.625) < 1e-9)
    }

    @Test func offTheMiddleTheNearestOneIs() throws {
        let framing = try #require(ObjectFraming(try mask([(80, 0, 20, 20), (0, 30, 20, 20)])))
        #expect(framing.middle == SIMD2(0.1, 0.5) && framing.offset == 0.8)
        #expect(ObjectFraming(try mask([])) == nil)
        // Crumbs don't count.
        #expect(ObjectFraming(try mask([(50, 40, 2, 2)])) == nil)
    }
}
