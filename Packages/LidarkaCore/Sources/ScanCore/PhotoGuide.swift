import Foundation

/// Where in the picture the thing is, as Vision sees it.
public struct PhotoFraming: Equatable, Sendable {
    /// How far its middle is from the picture's: 0 in the middle, 1 at an edge.
    public var offset: Double
    /// The share of the picture it fills, by its longer side.
    public var size: Double
    /// The lens can't focus any nearer.
    public var isNearest: Bool

    public init(offset: Double, size: Double, isNearest: Bool = false) {
        self.offset = offset
        self.size = size
        self.isNearest = isNearest
    }

    /// What is wrong with it; nil when the photo will do.
    public var hint: PhotoHint? {
        if offset > 0.5 { return .aim }
        // Smaller, and the model gets few of the photo's pixels; larger, and its edges are cut off.
        if size < 0.35 { return isNearest ? nil : .closer }
        return size > 0.92 ? .farther : nil
    }
}

/// One reading of the photo camera, taken several times a second. Angles in degrees.
public struct PhotoReading: Equatable, Sendable {
    /// Where the camera looks, seen from above. It grows as the person walks to their right round the
    /// thing. nil when the camera looks almost straight down, or the phone can't tell.
    public var heading: Double?
    /// How far down the camera looks: 0 is level, 90 straight down, below zero up.
    public var tilt: Double
    /// How fast the phone turns, degrees a second.
    public var turnRate: Double
    /// How hard the phone is being moved, g.
    public var shake: Double
    /// Focus and exposure have settled.
    public var isSharp: Bool
    public var isDark: Bool
    /// How much of the last photo is still in view (a place); nil when the two pictures don't match.
    public var overlap: Double?
    /// The view has nothing to compare by (`LumaGrid.isPlain`).
    public var isPlain: Bool
    /// The thing in the picture (an object); nil when there is none to see.
    public var framing: PhotoFraming?
    /// The camera takes a photo right now.
    public var isReady: Bool

    public init(
        heading: Double?, tilt: Double, turnRate: Double = 0, shake: Double = 0, isSharp: Bool = true, isDark: Bool = false,
        overlap: Double? = nil, isPlain: Bool = false, framing: PhotoFraming? = nil, isReady: Bool = true
    ) {
        self.heading = heading
        self.tilt = tilt
        self.turnRate = turnRate
        self.shake = shake
        self.isSharp = isSharp
        self.isDark = isDark
        self.overlap = overlap
        self.isPlain = isPlain
        self.framing = framing
        self.isReady = isReady
    }

    /// The heading and the tilt of a camera looking along `direction`, in axes whose z points up.
    public static func aim(along direction: SIMD3<Double>) -> (heading: Double?, tilt: Double) {
        let level = (direction.x * direction.x + direction.y * direction.y).squareRoot()
        let tilt = atan2(-direction.z, level) * 180 / .pi
        // Closer to straight down than 8° the heading jumps with every tremor.
        guard level > 0.14 * (level * level + direction.z * direction.z).squareRoot() else { return (nil, tilt) }
        let heading = atan2(direction.y, direction.x) * 180 / .pi
        return (heading < 0 ? heading + 360 : heading, tilt)
    }
}

/// What the camera asks for, one thing at a time.
public enum PhotoHint: String, Equatable, Sendable, CaseIterable {
    /// Before the first photo: frame it and press the shutter.
    case start
    /// Back after a break: stand where the last photo was taken and press the shutter.
    case anchor
    case tooDark
    case tooFast
    /// The camera up and tilted further down: the next level.
    case higher
    /// The camera down, closer to level.
    case lower
    /// A step to the person's right, or left.
    case right
    case left
    /// The thing isn't in the middle of the picture.
    case aim
    /// The thing is too small in the picture, or too large.
    case closer
    case farther
    /// This is the spot: keep still.
    case hold
    /// A place: move on, this view is on the last photo.
    case moveOn
    /// A place: too far from the last photo.
    case goBack
    /// A place: a bare wall, the overlap can't be measured: the person judges and presses the shutter.
    case tooPlain
    /// Every slot has its photo.
    case complete
    /// The device takes no more photos in one model.
    case full
}

/// The slots of the photo camera and what to do next: where the phone is, which slot that is, whether to
/// take the photo. The camera and the sensors stay outside, so all of it is tested on Linux.
///
/// An **object** has slots all round at three heights. Which one the phone is at follows from its
/// attitude alone: a person who keeps the thing in the middle of the frame and walks round it turns
/// with every step. A **place** has slots one after another, each repeating most of the one before.
public struct PhotoGuide: Equatable, Sendable {
    /// One height: `count` slots evenly round, for a camera looking down by `tilts`.
    public struct Level: Equatable, Sendable {
        public let count: Int
        public let tilts: Range<Double>

        public var step: Double { 360 / Double(count) }
    }

    /// Neighbours are 17 to 25° apart as the thing sees them, so photos repeat over two thirds of each other
    /// (Apple asks for 70%). Higher up the circle is smaller and needs fewer.
    public static let levels = [
        Level(count: 16, tilts: -30..<25), Level(count: 12, tilts: 25..<52), Level(count: 6, tilts: 52..<82),
    ]

    public struct Slot: Hashable, Comparable, Codable, Sendable {
        public var level: Int
        public var place: Int

        public init(level: Int, place: Int) {
            self.level = level
            self.place = place
        }

        public static func < (a: Slot, b: Slot) -> Bool { (a.level, a.place) < (b.level, b.place) }
    }

    public struct Advice: Equatable, Sendable {
        public var hint: PhotoHint
        /// The slot the phone is at.
        public var slot: Slot?
        /// Take the photo now (automatic shots are on).
        public var shoots = false
    }

    /// How much of the last photo a place's next one repeats.
    public static let overlaps = 0.5...0.75
    /// Slower than this for `steadyTime` is still, degrees a second and g.
    static let steadyTurn = 12.0, steadyShake = 0.06
    static let steadyTime = 0.3
    /// Faster than this blurs whatever the light.
    static let blurringTurn = 50.0
    static let shortestInterval = 0.8
    /// A framing that stays wrong so long is let be: there may be no room to step back, or Vision takes
    /// something else for the thing.
    static let framingPatience = 4.0
    /// How far from a slot's middle still counts, in slots.
    static let tolerance = 0.35

    public let subject: PhotoSubject
    /// The most photos the device takes in one model.
    public let limit: Int
    public var isAutomatic = true

    /// The photos of each slot, by id.
    public private(set) var photos: [Slot: [String]] = [:]
    /// Photos without a slot: more than one from the same spot, or from the library.
    public private(set) var others: Int
    /// The heading of place 0; nil until the first photo, and after a break.
    private var origin: Double?
    /// The slot taken last: after a break the person comes back to it.
    public private(set) var lastSlot: Slot?
    private var isStarted = false
    private var steadySince: Double?
    private var lastShot: Double?
    /// The thing was seen at the first press or well framed since; if never, its framing is the person's business.
    private var seesThing = false
    /// The slot whose framing is wrong, and since when.
    private var misframed: Misframing?

    private struct Misframing: Equatable, Sendable {
        var slot: Slot
        var since: Double
    }

    /// `photos`: taken earlier, with their slots. `others`: how many more the model has.
    public init(subject: PhotoSubject, limit: Int, photos: [(id: String, slot: Slot)] = [], others: Int = 0) {
        self.subject = subject
        self.limit = limit
        self.others = others
        for photo in photos {
            self.photos[photo.slot, default: []].append(photo.id)
            lastSlot = photo.slot
        }
    }

    // MARK: State

    public var count: Int { photos.values.reduce(others) { $0 + $1.count } }
    public var isFull: Bool { count >= limit }

    /// The slots a level shows, in order. An object's are fixed. A place's go on for as long as it does: the
    /// taken ones, then empty ones up to the recommended count, always one more than taken.
    public func slots(in level: Int) -> [Slot] {
        switch subject {
        case .object:
            return Self.levels.indices.contains(level)
                ? (0..<Self.levels[level].count).map { Slot(level: level, place: $0) } : []
        case .place:
            guard level == 0 else { return [] }
            let taken = photos.keys.sorted(), next = (taken.last?.place ?? -1) + 1
            let empty = min(max(PhotoSet.recommendedCount - taken.count, 1), max(limit - count, 0))
            return taken + (next..<next + empty).map { Slot(level: 0, place: $0) }
        }
    }

    public func places(in level: Int) -> Int { slots(in: level).count }

    public func filled(in level: Int) -> Int { photos.keys.count { $0.level == level } }
    public func isComplete(_ level: Int) -> Bool { filled(in: level) >= places(in: level) }

    /// The share of the slots that have a photo.
    public var progress: Double {
        switch subject {
        case .object:
            Double(photos.count) / Double(Self.levels.reduce(0) { $0 + $1.count })
        case .place:
            min(Double(count) / Double(PhotoSet.recommendedCount), 1)
        }
    }

    // MARK: Guidance

    public mutating func update(_ reading: PhotoReading, at time: Double) -> Advice {
        let isStill = reading.turnRate < Self.steadyTurn && reading.shake < Self.steadyShake
        steadySince = isStill ? (steadySince ?? time) : nil

        let slot = slot(for: reading)
        guard !isFull else { return Advice(hint: .full, slot: slot) }
        guard isStarted else {
            guard lastSlot == nil else { return Advice(hint: .anchor, slot: lastSlot) }
            return Advice(hint: reading.framing?.hint ?? .start, slot: slot)
        }
        if subject == .object, progress >= 1 { return Advice(hint: .complete, slot: slot) }
        if reading.isDark { return Advice(hint: .tooDark, slot: slot) }
        if reading.turnRate > Self.blurringTurn { return Advice(hint: .tooFast, slot: slot) }

        // Vision may need a moment more than the first press gave it.
        if let framing = reading.framing, framing.hint == nil { seesThing = true }
        let hint = subject == .object ? objectHint(reading, slot: slot) : placeHint(reading)
        guard hint == .hold else {
            misframed = nil
            return Advice(hint: hint, slot: slot)
        }
        if let slot, let framing = framingHint(reading, slot: slot, at: time) { return Advice(hint: framing, slot: slot) }
        let isSteady = steadySince.map { time - $0 >= Self.steadyTime } ?? false
        let isRested = lastShot.map { time - $0 >= Self.shortestInterval } ?? true
        return Advice(
            hint: .hold, slot: slot,
            shoots: isAutomatic && isSteady && isRested && reading.isSharp && reading.isReady)
    }

    private func objectHint(_ reading: PhotoReading, slot: Slot?) -> PhotoHint {
        guard let slot, let origin, let heading = reading.heading else {
            return reading.tilt > 0 ? .lower : .higher
        }
        if isComplete(slot.level) {
            // The nearest level with an empty slot, the higher one first.
            let missing = Self.levels.indices.filter { !isComplete($0) }
            return missing.contains { $0 > slot.level } ? .higher : .lower
        }
        let level = Self.levels[slot.level]
        guard photos[slot] == nil else {
            let steps = (1...level.count / 2).first { distance in
                [distance, -distance].contains { photos[Self.neighbour(of: slot, by: $0)] == nil }
            } ?? 1
            return photos[Self.neighbour(of: slot, by: steps)] == nil ? .right : .left
        }
        let off = Self.turn(from: origin + Double(slot.place) * level.step, to: heading) / level.step
        if off > Self.tolerance { return .left }
        if off < -Self.tolerance { return .right }
        return .hold
    }

    private mutating func framingHint(_ reading: PhotoReading, slot: Slot, at time: Double) -> PhotoHint? {
        guard subject == .object, seesThing else { return nil }
        guard let hint = reading.framing.map(\.hint) ?? .aim else {
            misframed = nil
            return nil
        }
        if misframed?.slot != slot { misframed = Misframing(slot: slot, since: time) }
        return misframed.map { time - $0.since < Self.framingPatience } ?? true ? hint : nil
    }

    private func placeHint(_ reading: PhotoReading) -> PhotoHint {
        guard let overlap = reading.overlap else { return reading.isPlain ? .tooPlain : .goBack }
        if overlap > Self.overlaps.upperBound { return .moveOn }
        return overlap < Self.overlaps.lowerBound ? .goBack : .hold
    }

    /// The slot of a photo taken now; nil when the phone can't tell.
    public func slot(for reading: PhotoReading) -> Slot? {
        switch subject {
        case .place:
            return Slot(level: 0, place: (photos.keys.map(\.place).max() ?? -1) + 1)
        case .object:
            guard let heading = reading.heading, let level = Self.level(for: reading.tilt) else { return nil }
            guard let origin else { return Slot(level: level, place: 0) }
            let step = Self.levels[level].step
            let place = Int((Self.turn(from: origin, to: heading) / step).rounded())
            return Self.neighbour(of: Slot(level: level, place: 0), by: place)
        }
    }

    static func level(for tilt: Double) -> Int? {
        levels.firstIndex { $0.tilts.contains(max(tilt, levels[0].tilts.lowerBound)) }
    }

    private static func neighbour(of slot: Slot, by steps: Int) -> Slot {
        let count = levels[slot.level].count
        return Slot(level: slot.level, place: ((slot.place + steps) % count + count) % count)
    }

    /// How far round the thing the phone is, in degrees from place 0: the dial turns by it. After a break,
    /// where the last photo was taken.
    public func turn(of reading: PhotoReading) -> Double? {
        guard subject == .object else { return nil }
        if let origin { return reading.heading.map { Self.turn(from: origin, to: $0) } }
        return lastSlot.map { Double($0.place) * Self.levels[$0.level].step }
    }

    /// The shorter way from one heading to another, −180...180.
    private static func turn(from: Double, to: Double) -> Double {
        let turn = (to - from).truncatingRemainder(dividingBy: 360)
        return turn > 180 ? turn - 360 : turn < -180 ? turn + 360 : turn
    }

    // MARK: Photos

    /// The shutter was pressed or fired itself. False: nothing to take, the press only told where the
    /// person stands after a break.
    public mutating func shutter(_ reading: PhotoReading, at time: Double) -> (takes: Bool, slot: Slot?) {
        guard !isFull else { return (false, nil) }
        let isAnchoring = !isStarted && lastSlot != nil
        if !isStarted {
            if subject == .object, let heading = reading.heading {
                let last = lastSlot ?? Slot(level: 0, place: 0)
                origin = heading - Double(last.place) * Self.levels[last.level].step
            }
            // Without a heading an object has no slots to stand at: photos are taken by hand.
            isStarted = subject == .place || origin != nil
            seesThing = reading.framing != nil
            if isAnchoring, isStarted { return (false, nil) }
        }
        lastShot = time
        return (true, slot(for: reading))
    }

    public mutating func add(_ id: String, to slot: Slot?) {
        guard let slot else { return others += 1 }
        photos[slot, default: []].append(id)
        lastSlot = slot
    }

    /// A photo was deleted: its slot is empty again unless it has another.
    public mutating func remove(_ id: String) {
        for (slot, ids) in photos where ids.contains(id) {
            let left = ids.filter { $0 != id }
            photos[slot] = left.isEmpty ? nil : left
            if lastSlot == slot, left.isEmpty { lastSlot = photos.keys.max() }
            return
        }
        others = max(others - 1, 0)
    }

    /// The camera was away (another app, a call): the sensors count headings afresh.
    public mutating func pause() {
        guard isStarted else { return }
        isStarted = false
        origin = nil
        steadySince = nil
        misframed = nil
    }
}

/// How bright it is where the camera points.
public enum PhotoLight {
    /// Below this handheld photos are noisy and blurred: a room lit by one weak lamp (about 20 lux).
    public static let darkest = 3.0

    /// The exposure value at ISO 100 of the camera's automatic exposure.
    public static func value(aperture: Double, duration: Double, iso: Double) -> Double? {
        guard aperture > 0, duration > 0, iso > 0 else { return nil }
        return log2(aperture * aperture / duration) - log2(iso / 100)
    }

    public static func isDark(aperture: Double, duration: Double, iso: Double) -> Bool {
        value(aperture: aperture, duration: duration, iso: iso).map { $0 < darkest } ?? false
    }
}

/// Keeps the hint on screen readable: a new one shows once it has lasted, «hold» and the first one at once.
public struct PhotoHintFilter: Equatable, Sendable {
    static let patience = 0.35

    public private(set) var shown: PhotoHint?
    private var waiting: PhotoHint?
    private var since = 0.0

    public init() {}

    public mutating func show(_ hint: PhotoHint, at time: Double) -> PhotoHint {
        guard let shown, hint != .hold, hint != shown else {
            waiting = nil
            shown = hint
            return hint
        }
        if waiting != hint {
            waiting = hint
            since = time
        }
        guard time - since >= Self.patience else { return shown }
        waiting = nil
        self.shown = hint
        return hint
    }
}
