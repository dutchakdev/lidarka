import Foundation
@testable import ScanCore
import Testing

@Suite("Photo camera: slots, hints, automatic shots")
struct PhotoGuideTests {
    /// A person with the camera: walks, holds still, and the guide's advice is followed.
    private struct Walk {
        var guide: PhotoGuide
        var time = 0.0
        var heading = 350.0, tilt = 10.0
        var shots = 0

        init(_ subject: PhotoSubject = .object, limit: Int = 200) {
            guide = PhotoGuide(subject: subject, limit: limit)
        }

        func reading(overlap: Double? = nil) -> PhotoReading {
            PhotoReading(heading: heading.truncatingRemainder(dividingBy: 360), tilt: tilt, overlap: overlap)
        }

        /// Holds still for a second and takes the photo the guide asks for.
        @discardableResult
        mutating func hold(overlap: Double? = nil) -> PhotoGuide.Advice {
            var advice = guide.update(reading(overlap: overlap), at: time)
            for _ in 0..<10 where !advice.shoots {
                time += 0.1
                advice = guide.update(reading(overlap: overlap), at: time)
            }
            if advice.shoots { press(overlap: overlap) }
            return advice
        }

        mutating func press(overlap: Double? = nil) {
            let (takes, slot) = guide.shutter(reading(overlap: overlap), at: time)
            guard takes else { return }
            shots += 1
            guide.add("photo-\(shots)", to: slot)
        }
    }

    @Test func walkingRoundAsToldFillsEverySlotOnce() {
        var walk = Walk()
        #expect(walk.hold().hint == .start && walk.shots == 0)
        walk.press()
        var hints: [PhotoHint] = []
        while walk.guide.progress < 1, hints.count < 1_000 {
            let hint = walk.hold().hint
            hints.append(hint)
            switch hint {
            case .right: walk.heading += 4
            case .left: walk.heading -= 4
            case .higher: walk.tilt += 3
            case .lower: walk.tilt -= 3
            default: break
            }
            walk.time += 0.2
        }
        #expect(walk.guide.progress == 1 && walk.shots == 34 && walk.guide.count == 34)
        #expect(walk.guide.photos.values.allSatisfy { $0.count == 1 })
        #expect(!hints.contains(.left) && !hints.contains(.lower), "one way round, from the bottom up")
        #expect(walk.hold().hint == .complete)
    }

    @Test func theNearestEmptySlotIsPointedAt() {
        var walk = Walk()
        walk.press()
        let step = PhotoGuide.levels[0].step
        #expect(walk.hold().hint == .right)
        for _ in 0..<2 {
            walk.heading -= step
            walk.hold()
        }
        // Slots 14, 15 and 0 are taken: from 14 the way on is to the left.
        #expect(walk.guide.filled(in: 0) == 3 && walk.hold().hint == .left)
        walk.heading += 2 * step
        #expect(walk.hold().hint == .right)
        // Between two slots nothing is shot by itself.
        walk.heading += step * 0.55
        let advice = walk.hold()
        #expect(advice.hint == .right && !advice.shoots && advice.slot == .init(level: 0, place: 1))
        #expect(walk.guide.turn(of: walk.reading()).map { abs($0 - 0.55 * step) < 1e-9 } == true)
    }

    @Test func aShotWaitsForAStillSharpAndLitCamera() {
        var walk = Walk()
        walk.press()
        walk.heading += PhotoGuide.levels[0].step
        walk.time = 10
        var reading = walk.reading()
        func shoots(_ change: (inout PhotoReading) -> Void) -> PhotoGuide.Advice {
            var changed = reading, guide = walk.guide
            change(&changed)
            _ = guide.update(changed, at: 11)
            return guide.update(changed, at: 12)
        }
        #expect(shoots { _ in }.shoots)
        #expect(shoots { $0.isDark = true } == .init(hint: .tooDark, slot: .init(level: 0, place: 1)))
        #expect(shoots { $0.turnRate = 90 }.hint == .tooFast)
        for change: (inout PhotoReading) -> Void in [
            { $0.turnRate = 20 }, { $0.shake = 0.2 }, { $0.isSharp = false }, { $0.isReady = false },
        ] {
            let advice = shoots(change)
            #expect(advice.hint == .hold && !advice.shoots)
        }
        walk.guide.isAutomatic = false
        #expect(!shoots { _ in }.shoots)
        // By hand a photo is taken anywhere, and a second one from the same spot stays with the first.
        reading.isDark = true
        #expect(walk.guide.shutter(reading, at: 13).slot == .init(level: 0, place: 1))
        walk.guide.add("a", to: .init(level: 0, place: 1))
        walk.guide.add("b", to: .init(level: 0, place: 1))
        #expect(walk.guide.count == 3 && walk.guide.photos.count == 2)
        walk.guide.remove("a")
        #expect(walk.guide.photos[.init(level: 0, place: 1)] == ["b"])
        walk.guide.remove("b")
        #expect(walk.guide.photos.count == 1 && walk.guide.lastSlot == .init(level: 0, place: 0))
    }

    @Test func twoShotsAreNeverTakenAtOnce() {
        var walk = Walk()
        walk.press()
        walk.heading += PhotoGuide.levels[0].step
        #expect(!walk.guide.update(walk.reading(), at: 0.5).shoots)
        #expect(!walk.guide.update(walk.reading(), at: 0.7).shoots, "too soon after the last one")
        #expect(walk.guide.update(walk.reading(), at: 0.9).shoots)
    }

    /// The sensors count from a new zero after a break: the person says where they stand.
    @Test func afterABreakTheSlotsAreFoundAgain() {
        var walk = Walk()
        walk.press()
        for _ in 0..<3 {
            walk.heading += PhotoGuide.levels[0].step
            walk.hold()
        }
        #expect(walk.guide.lastSlot == .init(level: 0, place: 3))
        walk.guide.pause()
        walk.heading = 77
        #expect(walk.hold().hint == .anchor)
        #expect(walk.guide.turn(of: walk.reading()) == 3 * PhotoGuide.levels[0].step, "the dial waits where they left")
        walk.press()
        #expect(walk.shots == 4, "that press only marks the spot")
        #expect(walk.guide.slot(for: walk.reading()) == .init(level: 0, place: 3) && walk.hold().hint == .right)

        // The same with the photos read back from a draft.
        let draft = walk.guide.photos.flatMap { slot, ids in ids.map { (id: $0, slot: slot) } }.sorted { $0.slot < $1.slot }
        var later = PhotoGuide(subject: .object, limit: 200, photos: draft, others: 2)
        #expect(later.count == 6 && later.lastSlot == .init(level: 0, place: 3))
        #expect(later.update(walk.reading(), at: 0).hint == .anchor)
        #expect(!later.shutter(walk.reading(), at: 0).takes)
        #expect(later.update(walk.reading(), at: 0).hint == .right)
    }

    @Test func straightDownHasNoHeading() {
        var walk = Walk()
        walk.press()
        let down = PhotoReading.aim(along: SIMD3(0.02, 0, -1))
        #expect(down.heading == nil && down.tilt > 88)
        #expect(walk.guide.update(PhotoReading(heading: nil, tilt: down.tilt), at: 5).hint == .lower)
        // Without sensors photos are still taken by hand, only without slots.
        var blind = PhotoGuide(subject: .object, limit: 200)
        let shot = blind.shutter(PhotoReading(heading: nil, tilt: 0), at: 0)
        #expect(shot.takes && shot.slot == nil)
        blind.add("a", to: shot.slot)
        #expect(blind.count == 1 && blind.photos.isEmpty)
        // Neither does a break lock the shutter: looking straight down it can't mark the spot.
        walk.guide.pause()
        #expect(walk.guide.shutter(PhotoReading(heading: nil, tilt: 88), at: 9) == (true, nil))
    }

    @Test func walkingToTheRightTurnsTheHeadingUp() {
        // z up. South of the thing looking north, then east of it looking west.
        let south = PhotoReading.aim(along: SIMD3(0, 1, 0)), east = PhotoReading.aim(along: SIMD3(-1, 0, -1))
        #expect(south.heading == 90 && south.tilt == 0)
        #expect(east.heading == 180 && abs(east.tilt - 45) < 1e-9)
    }

    @Test func aPlaceIsWalkedAlongByOverlap() {
        var walk = Walk(.place)
        #expect(walk.guide.update(walk.reading(), at: 0).hint == .start)
        walk.press()
        #expect(walk.hold(overlap: 0.95).hint == .moveOn && walk.shots == 1)
        #expect(walk.hold(overlap: 0.65).shoots && walk.shots == 2)
        #expect(walk.hold(overlap: 0.3).hint == .goBack)
        #expect(walk.hold(overlap: nil).hint == .goBack && walk.shots == 2)
        // A bare wall can't be measured: no «go back» without end.
        #expect(walk.guide.update(PhotoReading(heading: 0, tilt: 0, isPlain: true), at: 50).hint == .tooPlain)
        #expect(walk.guide.photos.keys.sorted().map(\.place) == [0, 1])
        #expect(walk.guide.places(in: 0) == 20 && walk.guide.places(in: 1) == 0)
        for _ in 0..<25 { walk.hold(overlap: 0.6); walk.time += 1 }
        // Slots go on for as long as the place does.
        #expect(walk.shots == 27 && walk.guide.progress == 1 && walk.guide.places(in: 0) == 28)
        // A deleted one in the middle leaves no hole.
        walk.guide.remove("photo-3")
        #expect(walk.guide.slots(in: 0).map(\.place) == [0, 1] + Array(3...27))
        #expect(walk.guide.slot(for: walk.reading()) == .init(level: 0, place: 27))
        #expect(walk.hold(overlap: 0.6).hint == .hold)
    }

    @Test func theDevicesLimitEndsIt() {
        var walk = Walk(.place, limit: 3)
        walk.press()
        #expect(walk.guide.places(in: 0) == 3)
        for _ in 0..<5 { walk.hold(overlap: 0.6); walk.time += 1 }
        #expect(walk.shots == 3 && walk.guide.isFull && walk.hold(overlap: 0.6).hint == .full)
        let shot = walk.guide.shutter(walk.reading(), at: 100)
        #expect(!shot.takes)
    }

    @Test func aHintStaysLongEnoughToRead() {
        var filter = PhotoHintFilter()
        #expect(filter.show(.start, at: 0) == .start)
        #expect(filter.show(.right, at: 1) == .start && filter.show(.left, at: 1.3) == .start, "a flicker")
        #expect(filter.show(.left, at: 1.7) == .left && filter.shown == .left)
        #expect(filter.show(.hold, at: 1.71) == .hold, "keep still: at once")
        #expect(filter.show(.right, at: 1.8) == .hold && filter.show(.hold, at: 1.9) == .hold)
        #expect(filter.show(.right, at: 2.2) == .hold && filter.show(.right, at: 2.6) == .right)
    }

    @Test func darkMeansTooLittleLightToHoldTheCamera() {
        // A sunlit street, an office, a room with one lamp.
        #expect(!PhotoLight.isDark(aperture: 1.78, duration: 1.0 / 4_000, iso: 50))
        #expect(!PhotoLight.isDark(aperture: 1.78, duration: 1.0 / 60, iso: 200))
        #expect(PhotoLight.isDark(aperture: 1.78, duration: 1.0 / 30, iso: 2_500))
        #expect(PhotoLight.value(aperture: 0, duration: 1, iso: 100) == nil && !PhotoLight.isDark(aperture: 0, duration: 0, iso: 0))
    }
}

@Suite("Photo camera: overlap of two views")
struct PhotoOverlapTests {
    /// A window onto a wall with a pattern, brighter or darker, with some noise.
    private static func view(x: Double, y: Double = 0, zoom: Double = 1, light: Float = 1, seed: Int = 1) -> LumaGrid {
        func hash(_ a: Int, _ b: Int) -> Double {
            var h = UInt64(bitPattern: Int64(a &* 73_856_093 ^ b &* 19_349_663 ^ seed &* 83_492_791))
            h = (h ^ (h >> 30)) &* 0xbf58_476d_1ce4_e5b9
            return Double((h ^ (h >> 27)) % 1_000) / 1_000
        }
        func wall(_ u: Double, _ v: Double) -> Double {
            let (i, j) = (Int(u.rounded(.down)), Int(v.rounded(.down))), (s, t) = (u - u.rounded(.down), v - v.rounded(.down))
            return (hash(i, j) * (1 - s) + hash(i + 1, j) * s) * (1 - t) + (hash(i, j + 1) * (1 - s) + hash(i + 1, j + 1) * s) * t
        }
        var values: [Float] = []
        for row in 0..<48 {
            for column in 0..<64 {
                let u = ((Double(column) - 32) * zoom + 32 + x) / 5, v = ((Double(row) - 24) * zoom + 24 + y) / 5
                values.append(Float(wall(u + 100, v + 100)) * light + Float(column) * 0.004 * light)
            }
        }
        return LumaGrid(width: 64, height: 48, values: values)!
    }

    @Test(arguments: [(0.0, 0.0), (6, 0), (16, 2), (-24, 0), (30, -4), (0, 12)])
    func aMoveSidewaysIsMeasured(_ move: (Double, Double)) throws {
        let share = try #require(PhotoOverlap.share(of: Self.view(x: 0), in: Self.view(x: move.0, y: move.1, zoom: 1.03, light: 0.7)))
        let real = (1 - abs(move.0) / 64) * (1 - abs(move.1) / 48)
        #expect(abs(share - real) < 0.05, "\(share), really \(real)")
    }

    @Test func anotherViewIsNoOverlap() {
        #expect(PhotoOverlap.share(of: Self.view(x: 0), in: Self.view(x: 0, seed: 2)) == nil)
        #expect(PhotoOverlap.share(of: Self.view(x: 0), in: Self.view(x: 60)) == nil)
        // A plain wall says nothing.
        let plain = LumaGrid(width: 64, height: 48, values: [Float](repeating: 0.5, count: 64 * 48))!
        #expect(PhotoOverlap.share(of: plain, in: plain) == nil && plain.isPlain)
        // Uneven light and the sensor's noise make no detail of it.
        let lit = LumaGrid(width: 64, height: 48, values: (0..<64 * 48).map { index in
            120 + Float(index % 64) * 0.5 + (index % 7 < 3 ? 0.6 : -0.6)
        })!
        #expect(lit.isPlain && !Self.view(x: 0).isPlain)
        #expect(LumaGrid(width: 64, height: 48, values: [1]) == nil)
    }
}

@Suite("Photo camera: the thing in the frame, the lenses")
struct PhotoFramingTests {
    @Test(arguments: [
        (PhotoFraming(offset: 0.1, size: 0.6), nil), (PhotoFraming(offset: 0.6, size: 0.6), .aim),
        (PhotoFraming(offset: 0.1, size: 0.2), .closer), (PhotoFraming(offset: 0.1, size: 0.97), .farther),
        // Nearer it would be blurred.
        (PhotoFraming(offset: 0.1, size: 0.2, isNearest: true), nil),
        // Off the middle comes first: nearer, it would leave the frame.
        (PhotoFraming(offset: 0.7, size: 0.2), .aim),
    ] as [(PhotoFraming, PhotoHint?)])
    func whatIsWrongWithAFrame(_ framing: PhotoFraming, _ hint: PhotoHint?) {
        #expect(framing.hint == hint)
    }

    private static let good = PhotoFraming(offset: 0.1, size: 0.6)

    /// The guide after the first photo, a step on: at an empty slot.
    private func guide(started framing: PhotoFraming?, _ subject: PhotoSubject = .object) -> PhotoGuide {
        var guide = PhotoGuide(subject: subject, limit: 100)
        let first = PhotoReading(heading: 0, tilt: 10, framing: framing)
        let (takes, slot) = guide.shutter(first, at: 0)
        #expect(takes)
        guide.add("first", to: slot)
        return guide
    }

    private func advice(_ guide: inout PhotoGuide, _ framing: PhotoFraming?, from start: Double, for seconds: Double) -> [PhotoGuide.Advice] {
        stride(from: 0, through: seconds, by: 0.1).map { time in
            guide.update(PhotoReading(heading: 22.5, tilt: 10, framing: framing), at: start + time)
        }
    }

    @Test func noPhotoIsTakenOfWhatIsBesideTheThing() {
        var guide = guide(started: Self.good)
        // Nothing in the frame, as when the hand sank between two slots.
        let away = advice(&guide, nil, from: 1, for: 2)
        #expect(away.allSatisfy { $0.hint == .aim && !$0.shoots })
        let far = advice(&guide, PhotoFraming(offset: 0, size: 0.2), from: 3.1, for: 0.5)
        #expect(far.allSatisfy { $0.hint == .closer && !$0.shoots })
        let back = advice(&guide, Self.good, from: 3.7, for: 0.5)
        #expect(back.last?.hint == .hold && back.contains { $0.shoots })
    }

    /// No room to step back, or Vision sees something else: the camera doesn't insist for ever.
    @Test func aFrameThatStaysWrongIsTakenAfterAll() throws {
        var guide = guide(started: Self.good)
        let advice = advice(&guide, PhotoFraming(offset: 0, size: 1), from: 1, for: PhotoGuide.framingPatience + 1)
        #expect(advice.first?.hint == .farther && advice.last?.hint == .hold)
        let first = try #require(advice.firstIndex { $0.shoots })
        #expect(Double(first) * 0.1 >= PhotoGuide.framingPatience - 0.05)
    }

    @Test func aThingVisionCannotSeeIsThePersonsBusiness() {
        var glass = guide(started: nil)
        #expect(advice(&glass, nil, from: 1, for: 0.5).contains { $0.shoots })
        // Seen a moment after the press: from then on its framing counts.
        var late = guide(started: nil)
        #expect(late.update(PhotoReading(heading: 5, tilt: 10, framing: Self.good), at: 1).hint != .aim)
        #expect(advice(&late, nil, from: 1.1, for: 1).allSatisfy { $0.hint == .aim && !$0.shoots })
        var place = guide(started: Self.good, .place)
        let reading = PhotoReading(heading: 22.5, tilt: 10, overlap: 0.6, framing: nil)
        #expect(place.update(reading, at: 1).hint == .hold)
    }

    @Test func theFirstFrameIsHelpedToo() {
        var guide = PhotoGuide(subject: .object, limit: 100)
        #expect(guide.update(PhotoReading(heading: 0, tilt: 10), at: 0).hint == .start)
        #expect(guide.update(PhotoReading(heading: 0, tilt: 10, framing: Self.good), at: 0.1).hint == .start)
        #expect(guide.update(PhotoReading(heading: 0, tilt: 10, framing: PhotoFraming(offset: 0, size: 0.1)), at: 0.2).hint == .closer)
        // The press takes the photo whatever the hint says.
        #expect(guide.shutter(PhotoReading(heading: 0, tilt: 10, framing: PhotoFraming(offset: 0, size: 0.1)), at: 0.3).takes)
    }

    // MARK: Lenses

    /// Factors of the joint camera as iPhones report them.
    @Test(arguments: [
        ([2.0, 8.0], 1, [0.5, 1, 4]), ([2.0, 10.0], 1, [0.5, 1, 5]), ([2.0, 6.4], 1, [0.5, 1, 3]), ([2.0], 1, [0.5, 1]),
        ([2.0], 0, [1, 2]), ([], 0, [1]), ([2.0], 5, []), ([0.0], 1, []),
    ] as [([Double], Int, [Double])])
    func lensesAreNamedAsInCamera(_ factors: [Double], _ main: Int, _ zooms: [Double]) {
        #expect(PhotoLens.zooms(switchingAt: factors, main: main) == zooms)
    }

    @Test func aThingBeginsAtTwoTimesUnlessThatCostsItsSize() {
        func row(_ hasDepth: [Double: Bool]) -> [PhotoLens] {
            hasDepth.map { PhotoLens(zoom: $0.key, hasDepth: $0.value) }.sorted { $0.zoom < $1.zoom }
        }
        let pro = row([0.5: false, 1: true, 2: true, 4: false])
        #expect(PhotoLens.first(for: .object, of: pro)?.zoom == 2 && PhotoLens.first(for: .place, of: pro)?.zoom == 1)
        #expect(PhotoLens.first(for: .object, of: row([0.5: false, 1: true, 2: false]))?.zoom == 1)
        #expect(PhotoLens.first(for: .object, of: row([1: false, 2: false]))?.zoom == 2)
        #expect(PhotoLens.first(for: .object, of: row([1: true]))?.zoom == 1 && PhotoLens.first(for: .object, of: []) == nil)
        // The person's own choice wins while the phone has it.
        #expect(PhotoLens.first(for: .object, of: pro, chosen: 0.5)?.zoom == 0.5)
        #expect(PhotoLens.first(for: .object, of: pro, chosen: 5)?.zoom == 2)
    }
}
