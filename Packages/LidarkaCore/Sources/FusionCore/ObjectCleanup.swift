import Foundation
import MeshCore

/// One keyframe for the object cleanup: its camera and its segmentation.
public struct ObjectCleanupView: Sendable {
    public var cameraToWorld: RigidTransform
    /// The keyframe's intrinsics at its own resolution; the mask may be smaller (same aspect).
    public var intrinsics: CameraIntrinsics
    public var mask: ObjectMask
    /// The LiDAR frame recorded with the keyframe, or nil. It hides triangles behind things the mesh
    /// does not have (a hand that moved, a part cropped away) but the picture shows.
    public var depth: DepthFrame?

    public init(cameraToWorld: RigidTransform, intrinsics: CameraIntrinsics, mask: ObjectMask, depth: DepthFrame? = nil) {
        self.cameraToWorld = cameraToWorld
        self.intrinsics = intrinsics
        self.mask = mask
        self.depth = depth
    }
}

/// «Вирізати предмет» (spike S-AI-2): keeps the object of a Quick LiDAR scan and drops the table, the
/// room, people and floaters, from 2D masks of the keyframes.
///
/// 1. **Visibility.** Every keyframe renders the mesh into a z-buffer at the mask's resolution. A
///    triangle is seen there when its centre faces the camera, falls inside the picture (away from the
///    edges) and is no farther than the nearest z-buffer depth around it (`occlusionMargin` pixels) and
///    the LiDAR frame, if given, plus a tolerance.
/// 2. **Target.** The object's instance in each keyframe: under the focus point (or the nearest
///    instance to it) for `.automatic` and `.limitBox`, the instance most of the tapped triangles fall
///    in for `.point`. Pixels that are a person are not the object unless the object itself is one.
///    An automatic target must be found in `minSubjectShare` of all keyframes: a scan of one object
///    keeps it in view and segmented. Fewer, and the masks' **consensus** picks the subject: the
///    triangles that are inside some instance in most keyframes that see them, as connected pieces;
///    a piece qualifies when it is found inside an instance in `minSubjectShare` of all keyframes
///    (a room's furniture, each seen in part of the sweep, does not). No qualified piece: nothing is
///    kept, `Outcome.noSingleSubject`.
/// 3. **Votes.** A seen triangle votes with the mask (bilinear, so edges count half). It goes when
///    fewer than `keepRatio` of its votes say «object» and stays when they do and add up to
///    `minObjectVotes`; the rest (seen too little) take, layer by layer, the side most of their
///    neighbours took.
/// 4. **Support plane.** The lowest horizontal patch of what stays (the table around the object's
///    base, world +Y up): its pieces that touch the mesh's border, or a dropped level region at that
///    height at least as large as they are (the table), go; a patch enclosed by the object (the inside
///    bottom of a bowl) or a small thing's own flat top stays (S-AI-2b).
/// 5. **Pieces.** Only the piece at the target, pieces not much smaller than it and smaller ones
///    within `pieceReach(forSize:)` of it (a sofa's arms and feet) stay, before and after the support
///    plane; a piece farther than `pieceFar(forSize:)` from it goes whatever its size (a book Vision
///    merged with a figurine). Small dropped patches enclosed by the object come back.
public enum ObjectCleanup {
    public enum Target: Equatable, Sendable {
        /// The instance at the focus point in each keyframe: where the keyframes look (`focus(of:)`,
        /// else `centreHit(of:mesh:)`) for nil, the given point otherwise.
        case automatic(focus: SIMD3<Float>?)
        /// The «Обмежити» box's centre as the focus.
        case limitBox(center: SIMD3<Float>)
        /// The instance under a point on the model (a tap).
        case point(SIMD3<Float>)
    }

    /// Where the target came from.
    public enum TargetSource: String, Codable, CaseIterable, Sendable {
        /// The «Обмежити» box's centre.
        case limitBox = "limit_box"
        /// The point nearest to every keyframe's optical axis (`focus(of:)`).
        case cameraRays = "camera_rays"
        /// The median surface under the pictures' centres (`centreHit(of:mesh:)`), when the axes meet nowhere.
        case centreHit = "centre_hit"
        /// A focus point the caller gave (`.automatic(focus: point)`).
        case givenFocus = "given_focus"
        /// The masks' consensus: the piece most keyframes segment.
        case consensus
        /// A tap (`.point`).
        case point
        case none

        public var title: String {
            switch self {
            case .limitBox: "the «Обмежити» box"
            case .cameraRays: "camera rays"
            case .centreHit: "centre hit"
            case .givenFocus: "given focus"
            case .consensus: "consensus"
            case .point: "tap"
            case .none: "none"
            }
        }
    }

    /// Why a keyframe did not vote.
    public enum SkipReason: String, Codable, CaseIterable, Sendable {
        /// Its mask has no instance (Vision found nothing salient).
        case noInstance = "no_instance"
        /// There is no focus, or it is behind the camera.
        case noFocus = "no_focus"
        /// The focus projects outside the picture, no instance within reach.
        case focusOutsideImage = "focus_outside_image"
        /// The focus is in the picture, no instance within `focusSearchRadius` of it.
        case noInstanceNearFocus = "no_instance_near_focus"
        /// A seeded target (tap, consensus): the keyframe sees none of the seed.
        case seedNotSeen = "seed_not_seen"
        /// A seeded target: the seed it sees is in no instance.
        case seedNotLabelled = "seed_not_labelled"

        public var title: String {
            switch self {
            case .noInstance: "no instance"
            case .noFocus: "no focus or behind"
            case .focusOutsideImage: "focus outside the picture"
            case .noInstanceNearFocus: "no instance near the focus"
            case .seedNotSeen: "seed not seen"
            case .seedNotLabelled: "seed in no instance"
            }
        }

        /// One letter for the masks' contact sheet.
        public var code: Character {
            switch self {
            case .noInstance: "N"
            case .noFocus: "B"
            case .focusOutsideImage: "X"
            case .noInstanceNearFocus: "F"
            case .seedNotSeen: "U"
            case .seedNotLabelled: "L"
            }
        }
    }

    /// Skipped keyframes by reason.
    public struct SkipCounts: Codable, Equatable, Sendable {
        public var noInstance = 0
        public var noFocus = 0
        public var focusOutsideImage = 0
        public var noInstanceNearFocus = 0
        public var seedNotSeen = 0
        public var seedNotLabelled = 0

        public init() {}

        public subscript(reason: SkipReason) -> Int {
            get {
                switch reason {
                case .noInstance: noInstance
                case .noFocus: noFocus
                case .focusOutsideImage: focusOutsideImage
                case .noInstanceNearFocus: noInstanceNearFocus
                case .seedNotSeen: seedNotSeen
                case .seedNotLabelled: seedNotLabelled
                }
            }
            set {
                switch reason {
                case .noInstance: noInstance = newValue
                case .noFocus: noFocus = newValue
                case .focusOutsideImage: focusOutsideImage = newValue
                case .noInstanceNearFocus: noInstanceNearFocus = newValue
                case .seedNotSeen: seedNotSeen = newValue
                case .seedNotLabelled: seedNotLabelled = newValue
                }
            }
        }

        public var total: Int { SkipReason.allCases.reduce(0) { $0 + self[$1] } }
    }

    /// How the cleanup ended: what a UI says instead of «nothing kept».
    public enum Outcome: String, Codable, CaseIterable, Sendable {
        /// The subject's triangles were kept.
        case kept
        /// No keyframe's mask has an instance: nothing salient anywhere.
        case noInstances = "no_instances"
        /// An automatic target: no one thing the scan is clearly about (a room, a sweep past several things).
        case noSingleSubject = "no_single_subject"
        /// A tap: the tapped point is in no instance in any keyframe that sees it.
        case targetNotSegmented = "target_not_segmented"
        /// The target was found, but no triangle passed the votes.
        case votedOut = "voted_out"

        /// For the lab and the developer (English); the app words its own.
        public var explanation: String {
            switch self {
            case .kept: "kept the subject"
            case .noInstances: "nothing segmented: Vision found no salient object in any keyframe"
            case .noSingleSubject: "no single subject: this tool is for scans of one object; use «Обмежити» or (later) tap a target"
            case .targetNotSegmented: "the tapped point is in no instance in any keyframe that sees it"
            case .votedOut: "the target was found, but no triangle passed the votes"
            }
        }
    }

    public struct Options: Sendable {
        /// The share of «object» votes a triangle needs to stay…
        public var keepRatio: Float
        /// …and at least this many (a triangle far away seen twice, once through a mask's edge, goes).
        public var minObjectVotes: Float
        /// Fewer views than this and the triangle's neighbours decide.
        public var minViews: Int
        /// A view counts when it sees the triangle at least this frontally (cosine).
        public var minViewCosine: Float
        /// Seen when no farther than the nearest surface plus this (metres) plus 1 % of the distance…
        public var depthTolerance: Float
        /// …within this many mask pixels around it: just behind a silhouette (where a mask and the
        /// fused mesh never quite agree) does not vote.
        public var occlusionMargin: Int
        /// The share of the mask's shorter side at the picture's edges that does not vote: an object
        /// cut by the frame is not segmented reliably there.
        public var borderMargin: Float
        /// `.automatic`: how far from the focus point (share of the mask's diagonal) an instance may be.
        public var focusSearchRadius: Float
        /// `.point`: triangles within this distance of the tap are its seed (metres).
        public var seedRadius: Float
        /// Person pixels are not the object (unless the object is a person).
        public var removePeople: Bool
        public var removeSupportPlane: Bool
        /// The support plane's thickness either side (metres) and the most its triangles may tilt.
        public var supportTolerance: Float
        public var supportMaxTilt: Float
        /// Kept pieces with less area than this share of the object's piece are dropped…
        public var minPieceShare: Float
        /// …unless a corner of them is within reach of it: this share of the object's size (its box's
        /// diagonal), at least `pieceReachMin`, at most `pieceReachMax` (metres). A part the fusion
        /// cut off a large object (a chair's leg) stays; a sofa's back is 5 cm from the wall.
        public var pieceReach: Float
        public var pieceReachMin: Float
        public var pieceReachMax: Float
        /// A kept piece of any size whose box is farther from the object's piece's box than this
        /// share of the object's size (at least `pieceFarMin` metres) is another thing and goes: a book
        /// 11 cm from a 10 cm figurine that Vision put into the figurine's instance (S-AI-2b).
        public var pieceFar: Float
        public var pieceFarMin: Float
        /// Dropped patches enclosed by kept triangles come back up to this share of the kept area.
        public var maxHoleShare: Float
        /// An automatic target (the focus, else the consensus) must be found in an instance in at least
        /// this share of all keyframes. A scan of one object keeps it in view, and Vision segments it in
        /// nearly every keyframe (the synthetic orbits: all; Vision on the Mac: 22–24 of 24); a room sweep
        /// shows each piece of furniture for a part of the sweep only.
        public var minSubjectShare: Float
        /// Consensus: a seed triangle is inside some (non-person) instance in at least this share of the
        /// keyframes that see it. Stricter than `keepRatio`: seeds define the subject. 0.7 still takes
        /// the object with one wrong mask in four (6 of 36 in the tests) and leaves the table and walls,
        /// which a spilled or merged mask covers now and then.
        public var seedShare: Float
        /// Consensus: a keyframe sees a candidate piece when it sees this share of its area (the near
        /// side of an object is ~40 %)…
        public var subjectVisibleShare: Float
        /// …and finds it in an instance when this share of what it sees is inside one.
        public var subjectInsideShare: Float
        /// Consensus: the largest seed pieces considered.
        public var maxCandidates: Int

        public init(
            keepRatio: Float = 0.5, minObjectVotes: Float = 1.5, minViews: Int = 2, minViewCosine: Float = 0.1,
            depthTolerance: Float = 0.006, occlusionMargin: Int = 2, borderMargin: Float = 0.02, focusSearchRadius: Float = 0.15, seedRadius: Float = 0.015,
            removePeople: Bool = true, removeSupportPlane: Bool = true, supportTolerance: Float = 0.006,
            supportMaxTilt: Float = 25 * .pi / 180, minPieceShare: Float = 0.1,
            pieceReach: Float = 0.02, pieceReachMin: Float = 0.01, pieceReachMax: Float = 0.03,
            pieceFar: Float = 0.5, pieceFarMin: Float = 0.05, maxHoleShare: Float = 0.03, minSubjectShare: Float = 0.5, seedShare: Float = 0.7,
            subjectVisibleShare: Float = 0.1, subjectInsideShare: Float = 0.5, maxCandidates: Int = 16
        ) {
            self.keepRatio = keepRatio
            self.minObjectVotes = minObjectVotes
            self.minViews = minViews
            self.minViewCosine = minViewCosine
            self.depthTolerance = depthTolerance
            self.occlusionMargin = occlusionMargin
            self.borderMargin = borderMargin
            self.focusSearchRadius = focusSearchRadius
            self.seedRadius = seedRadius
            self.removePeople = removePeople
            self.removeSupportPlane = removeSupportPlane
            self.supportTolerance = supportTolerance
            self.supportMaxTilt = supportMaxTilt
            self.minPieceShare = minPieceShare
            self.pieceReach = pieceReach
            self.pieceReachMin = pieceReachMin
            self.pieceReachMax = pieceReachMax
            self.pieceFar = pieceFar
            self.pieceFarMin = pieceFarMin
            self.maxHoleShare = maxHoleShare
            self.minSubjectShare = minSubjectShare
            self.seedShare = seedShare
            self.subjectVisibleShare = subjectVisibleShare
            self.subjectInsideShare = subjectInsideShare
            self.maxCandidates = maxCandidates
        }

        /// The focus search radius in pixels of a `width` × `height` mask.
        public func focusSearchPixels(width: Int, height: Int) -> Float {
            focusSearchRadius * Float(width + height) * 0.7071
        }

        /// How near the object's piece (metres) a smaller piece stays, for an object `size` across.
        public func pieceReach(forSize size: Float) -> Float {
            min(pieceReachMax, max(pieceReachMin, pieceReach * size))
        }

        /// How far from the object's piece (metres, box to box) a piece is another thing, for an object
        /// `size` across.
        public func pieceFar(forSize size: Float) -> Float {
            max(pieceFarMin, pieceFar * size)
        }

        /// Keyframes an automatic target must be found in, of `views`.
        public func subjectViews(of views: Int) -> Int {
            max(minViews, Int((minSubjectShare * Float(views)).rounded(.up)))
        }
    }

    /// The consensus fallback, when it ran.
    public struct Consensus: Codable, Equatable, Sendable {
        /// Triangles seen in `minViews` keyframes and inside an instance in `seedShare` of them.
        public var seedTriangles = 0
        /// Their connected pieces considered (the largest, at most `maxCandidates`)…
        public var candidates = 0
        /// …and those found in an instance in `minSubjectShare` of all keyframes.
        public var qualified = 0
        /// The chosen piece (the qualified one nearest the focus, else the largest), or, when none
        /// qualified, the one found most often: square metres, the share of all keyframes it was found
        /// in, and how far it is from the focus (metres).
        public var area: Float = 0
        public var coverage: Float = 0
        public var distanceToFocus: Float?
        public var accepted = false

        public init() {}
    }

    /// What happened, for the lab and the spike's numbers.
    public struct Report: Codable, Equatable, Sendable {
        public var triangles = 0
        /// The outcome in one word (`Outcome.explanation` says it in a sentence).
        public var outcome = Outcome.votedOut
        /// The automatic focus and where it came from (`.none` for a tap or when there is none).
        public var focus: SIMD3<Float>?
        public var focusSource = TargetSource.none
        /// The target the votes used: the focus, the consensus piece's centre or the tap.
        public var target: SIMD3<Float>?
        public var targetSource = TargetSource.none
        /// Keyframes whose mask has at least one instance.
        public var viewsWithInstances = 0
        /// Automatic targets: keyframes the focus found an instance in, those it did not and why, and
        /// how many it needed (`minSubjectShare` of all).
        public var focusViewsUsed = 0
        public var focusSkips = SkipCounts()
        public var subjectViewsNeeded = 0
        public var consensus: Consensus?
        /// Keyframes that voted, those that did not, and why: the pass that set the target's labels
        /// (the focus or the consensus; the focus when no subject was found).
        public var viewsUsed = 0
        public var viewsSkipped = 0
        public var skips = SkipCounts()
        /// Keyframes where the target was a person (people were not subtracted there).
        public var personViews = 0
        /// Triangles seen in at least `minViews` keyframes.
        public var seenTriangles = 0
        public var keptByVotes = 0
        /// Unseen triangles their neighbours decided, and those left out (dropped).
        public var decidedByNeighbours = 0
        public var undecidedDropped = 0
        /// The support plane's height (world Y, metres) and the triangles it took.
        public var supportHeight: Float?
        public var supportRemoved = 0
        public var piecesRemoved = 0
        public var piecesRemovedTriangles = 0
        /// Small pieces kept because they are within reach of the object's piece (nil in runs saved
        /// before it existed).
        public var piecesKeptNear: Int?
        /// Of `piecesRemoved`, those dropped as far from the object's piece, whatever their size (nil in
        /// runs saved before it existed).
        public var piecesFar: Int?
        /// The object's piece's size: its box's diagonal (metres).
        public var targetSize: Float?
        public var holesFilled = 0
        public var holesFilledTriangles = 0
        public var keptTriangles = 0
        /// Square metres.
        public var keptArea: Float = 0
        public var removedArea: Float = 0
        /// Seconds: visibility and votes (all passes), then the rest.
        public var votingSeconds: Double = 0
        public var totalSeconds: Double = 0

        public init() {}
    }

    /// One keyframe's part, for the lab's run bundle and the masks' contact sheet.
    public struct ViewDiagnosis: Codable, Equatable, Sendable {
        /// Instance labels in its mask.
        public var instances = 0
        /// Triangles it sees.
        public var seen = 0
        /// Automatic targets: where the focus projects (mask pixels; nil without a focus or behind the
        /// camera), the label found near it (0: none) and why it was skipped.
        public var focusPixel: SIMD2<Float>?
        public var focusLabel: UInt8 = 0
        public var focusSkip: SkipReason?
        /// The pass that set the target's labels: the label it voted with (0: skipped) and why not.
        public var label: UInt8 = 0
        public var skip: SkipReason?
        /// Where the final target point projects (mask pixels), nil when behind or there is none.
        public var targetPixel: SIMD2<Float>?

        public init(instances: Int = 0) {
            self.instances = instances
        }
    }

    public struct Result: Sendable {
        /// The kept triangles, unused vertices dropped; attributes and material as in the input.
        public var mesh: TriangleMesh
        /// Per input triangle.
        public var keep: [Bool]
        /// Per input triangle: the share of «object» votes, or −1 when it was seen in fewer than `minViews` keyframes.
        public var ratio: [Float]
        public var report: Report
        /// Per view, in order.
        public var views: [ViewDiagnosis]
    }

    public static func clean(
        _ mesh: TriangleMesh, views: [ObjectCleanupView], target: Target = .automatic(focus: nil), options: Options = Options()
    ) -> Result {
        let started = Date()
        var report = Report()
        let count = mesh.triangleCount
        report.triangles = count
        let geometry = TriangleGeometry(mesh)
        var diagnoses = views.map { ViewDiagnosis(instances: $0.mask.instanceCount) }
        report.viewsWithInstances = diagnoses.filter { $0.instances > 0 }.count

        // 2. The target: a focus point (automatic) or seed triangles (a tap).
        var focus: SIMD3<Float>?
        var seed: [Bool]?
        switch target {
        case .limitBox(let centre):
            focus = centre
            report.focusSource = .limitBox
        case .automatic(let given?):
            focus = given
            report.focusSource = .givenFocus
        case .automatic(nil):
            if let rays = Self.focus(of: views.map(\.cameraToWorld)) {
                focus = rays
                report.focusSource = .cameraRays
            } else if let hit = centreHit(of: views, mesh: mesh) {
                focus = hit
                report.focusSource = .centreHit
            }
        case .point(let point):
            seed = seedTriangles(near: point, geometry: geometry, radius: options.seedRadius)
            report.target = point
            report.targetSource = .point
        }
        let automatic = seed == nil
        report.focus = focus

        // 1, 3. Visibility and votes; for an automatic target also whether each seen triangle is in
        // any instance (the consensus' evidence).
        let first = votePass(
            mesh, views: views, geometry: geometry, target: seed.map { .seed($0) } ?? .focus(focus),
            anyInstance: automatic, options: options)
        for (i, outcome) in first.views.enumerated() {
            diagnoses[i].seen = outcome.seen
            diagnoses[i].label = outcome.label
            diagnoses[i].skip = outcome.skip
            if automatic {
                diagnoses[i].focusPixel = outcome.focusPixel
                diagnoses[i].focusLabel = outcome.label
                diagnoses[i].focusSkip = outcome.skip
            }
        }
        var final = first
        var anchors = seed ?? [Bool](repeating: false, count: count)
        var focusAnchor: SIMD3<Float>?
        var subjectFound = true
        if automatic {
            report.focusViewsUsed = first.used
            report.focusSkips = first.skips
            report.subjectViewsNeeded = options.subjectViews(of: views.count)
            if let focus, first.used >= report.subjectViewsNeeded {
                report.target = focus
                report.targetSource = report.focusSource
                focusAnchor = focus
            } else {
                let consensus = Self.consensus(mesh, views: views, geometry: geometry, pass: first, focus: focus, options: options)
                report.consensus = consensus.report
                if let subject = consensus.subject {
                    report.target = subject.centre
                    report.targetSource = .consensus
                    anchors = subject.seed
                    final = votePass(mesh, views: views, geometry: geometry, target: .seed(subject.seed), anyInstance: false, options: options)
                    for (i, outcome) in final.views.enumerated() {
                        diagnoses[i].label = outcome.label
                        diagnoses[i].skip = outcome.skip
                    }
                } else {
                    subjectFound = false
                }
            }
        }
        report.viewsUsed = final.used
        report.viewsSkipped = views.count - final.used
        report.skips = final.skips
        report.personViews = final.personViews
        if let point = report.target {
            for (i, view) in views.enumerated() {
                let intrinsics = view.intrinsics.scaled(toWidth: view.mask.width, height: view.mask.height)
                diagnoses[i].targetPixel = intrinsics.project(view.cameraToWorld.inverse.apply(point))?.pixel
            }
        }
        report.votingSeconds = Date().timeIntervalSince(started)

        // Decisions: keep, drop, or unknown (fewer than minViews).
        var ratio = [Float](repeating: -1, count: count)
        var state = [Int8](repeating: subjectFound ? 0 : -1, count: count)  // 1 keep, −1 drop, 0 unknown
        if subjectFound {
            for t in 0..<count where final.seen[t] >= Float(options.minViews) && geometry.area[t] > 0 {
                ratio[t] = final.inside[t] / final.seen[t]
                report.seenTriangles += 1
                if ratio[t] < options.keepRatio {
                    state[t] = -1
                } else if final.inside[t] >= options.minObjectVotes {
                    state[t] = 1
                    report.keptByVotes += 1
                }
                // Enough of the votes but too few of them: the neighbours decide.
            }
        }

        // Unseen triangles follow their neighbours, layer by layer.
        while subjectFound {
            var changes: [(Int, Int8)] = []
            for t in 0..<count where state[t] == 0 {
                var balance = 0
                for neighbour in geometry.neighbours(of: t) { balance += Int(state[neighbour]) }
                if balance != 0 { changes.append((t, balance > 0 ? 1 : -1)) }
            }
            guard !changes.isEmpty else { break }
            for (t, value) in changes { state[t] = value }
            report.decidedByNeighbours += changes.count
        }
        for t in 0..<count where state[t] == 0 {
            state[t] = -1
            report.undecidedDropped += 1
        }
        var keep = state.map { $0 > 0 }

        // 4. Pieces away from the target first (a stray bit of the floor would pull the support
        // plane's search below the table), then the support plane, then pieces again (the plane may
        // have cut some off).
        func dropPieces() {
            if let focusAnchor, let nearest = nearestTriangle(to: focusAnchor, among: keep, geometry: geometry) {
                anchors[nearest] = true
            }
            dropStrayPieces(&keep, anchors: anchors, mesh: mesh, geometry: geometry, options: options, report: &report)
        }
        dropPieces()
        if options.removeSupportPlane, let support = supportPlane(keep: keep, geometry: geometry, options: options) {
            report.supportHeight = support.height
            for t in support.triangles {
                keep[t] = false
            }
            report.supportRemoved = support.triangles.count
            dropPieces()
        }

        // 5. Holes.
        let holes = enclosedHoles(keep: keep, geometry: geometry, maxShare: options.maxHoleShare)
        report.holesFilled = holes.count
        for t in 0..<count where holes.member[t] {
            keep[t] = true
            report.holesFilledTriangles += 1
        }

        // The mesh.
        var indices: [UInt32] = []
        indices.reserveCapacity(mesh.indices.count)
        for t in 0..<count where keep[t] {
            report.keptTriangles += 1
            report.keptArea += geometry.area[t]
            indices.append(contentsOf: mesh.indices[(t * 3)..<(t * 3 + 3)])
        }
        report.removedArea = geometry.area.reduce(0, +) - report.keptArea
        report.outcome = if report.keptTriangles > 0 {
            .kept
        } else if report.viewsWithInstances == 0 {
            .noInstances
        } else if !subjectFound {
            .noSingleSubject
        } else if final.used == 0 {
            automatic ? .noSingleSubject : .targetNotSegmented
        } else {
            .votedOut
        }
        let kept = (try? TriangleMesh(
            positions: mesh.positions, indices: indices, normals: mesh.normals, uvs: mesh.uvs, material: mesh.material
        ))?.compacted() ?? mesh
        report.totalSeconds = Date().timeIntervalSince(started)
        return Result(mesh: kept, keep: keep, ratio: ratio, report: report, views: diagnoses)
    }

    /// How well the mesh sits on the capture: the median |mesh − LiDAR| (metres) over the pixels both
    /// see, from up to `sample` keyframes spread over the scan. A model scaled in the editor, or one
    /// from another scan, is far off (centimetres); a model of this capture, a few millimetres. nil
    /// without LiDAR frames or common pixels.
    public static func depthAgreement(_ mesh: TriangleMesh, views: [ObjectCleanupView], sample: Int = 8) -> Float? {
        let withDepth = views.compactMap(\.depth)
        guard !withDepth.isEmpty else { return nil }
        let step = max(1, withDepth.count / max(1, sample))
        var differences: [Float] = []
        for frame in stride(from: 0, to: withDepth.count, by: step).map({ withDepth[$0] }) {
            let raster = MeshRasterizer.render(mesh, cameraToWorld: frame.cameraToWorld, intrinsics: frame.intrinsics)
            for i in 0..<frame.depth.count where raster.depth[i] > 0 {
                let measured = frame.depth[i]
                guard measured.isFinite, measured > 0, (frame.confidence?[i] ?? DepthFrame.Confidence.high) >= DepthFrame.Confidence.high else { continue }
                differences.append(abs(raster.depth[i] - measured))
            }
        }
        guard !differences.isEmpty else { return nil }
        differences.sort()
        return differences[differences.count / 2]
    }

    /// What the keyframes' centres see when their axes do not meet (a scan from one side): the
    /// median, per axis, of the surface under each picture's centre. nil when no centre sees the mesh.
    public static func centreHit(of views: [ObjectCleanupView], mesh: TriangleMesh) -> SIMD3<Float>? {
        var hits: [SIMD3<Float>] = []
        for view in views {
            let small = view.intrinsics.scaled(toWidth: 64, height: max(1, 64 * view.intrinsics.height / max(1, view.intrinsics.width)))
            let raster = MeshRasterizer.render(mesh, cameraToWorld: view.cameraToWorld, intrinsics: small)
            let centre = SIMD2(Int(small.cx.rounded()), Int(small.cy.rounded()))
            guard let depth = raster.depth(at: centre) else { continue }
            hits.append(view.cameraToWorld.apply(small.unproject(u: Float(centre.x), v: Float(centre.y), depth: depth)))
        }
        guard !hits.isEmpty else { return nil }
        func median(_ axis: Int) -> Float { hits.map { $0[axis] }.sorted()[hits.count / 2] }
        return SIMD3(median(0), median(1), median(2))
    }

    /// Where the cameras look: the point nearest to every keyframe's optical axis (least squares).
    /// An object scan circles its object, so this is inside it. nil when the axes are (nearly) parallel.
    public static func focus(of poses: [RigidTransform]) -> SIMD3<Float>? {
        guard poses.count >= 2 else { return nil }
        // Σ (I − d dᵀ) p = Σ (I − d dᵀ) o, in Double for the 3 × 3 solve.
        var a = [[Double]](repeating: [0, 0, 0], count: 3)
        var b = [Double](repeating: 0, count: 3)
        for pose in poses {
            let d = SIMD3<Double>(pose.forward)
            let o = SIMD3<Double>(pose.translation)
            for row in 0..<3 {
                for column in 0..<3 {
                    let value = (row == column ? 1 : 0) - d[row] * d[column]
                    a[row][column] += value
                    b[row] += value * o[column]
                }
            }
        }
        let determinant = determinant3(a)
        guard abs(determinant) > 1e-6 * Double(poses.count * poses.count * poses.count) else { return nil }
        var solution = SIMD3<Double>.zero
        for axis in 0..<3 {
            var replaced = a
            for row in 0..<3 { replaced[row][axis] = b[row] }
            solution[axis] = determinant3(replaced) / determinant
        }
        let point = SIMD3<Float>(solution)
        // In front of most cameras, or the rays met behind them.
        let inFront = poses.filter { dot(point - $0.translation, $0.forward) > 0 }.count
        return inFront * 2 > poses.count ? point : nil
    }

    // MARK: - Passes over the keyframes

    /// What a pass labels each keyframe by.
    enum ViewTarget: Sendable {
        /// The instance at (or nearest to) the focus point's projection.
        case focus(SIMD3<Float>?)
        /// The instance most of the seen seed triangles fall in.
        case seed([Bool])
    }

    /// One pass's votes, summed over the keyframes.
    struct Pass {
        /// Per triangle: keyframes that voted on it and their «object» votes.
        var seen: [Float]
        var inside: [Float]
        /// Per triangle (`anyInstance` passes): every keyframe that sees it, and how much it is inside
        /// some non-person instance there.
        var seenAll: [Float]
        var insideAny: [Float]
        var used = 0
        var personViews = 0
        var skips = SkipCounts()
        var views: [(label: UInt8, skip: SkipReason?, focusPixel: SIMD2<Float>?, seen: Int)] = []
    }

    static func votePass(
        _ mesh: TriangleMesh, views: [ObjectCleanupView], geometry: TriangleGeometry, target: ViewTarget, anyInstance: Bool,
        options: Options
    ) -> Pass {
        let count = geometry.count
        var pass = Pass(
            seen: [Float](repeating: 0, count: count), inside: [Float](repeating: 0, count: count),
            seenAll: anyInstance ? [Float](repeating: 0, count: count) : [],
            insideAny: anyInstance ? [Float](repeating: 0, count: count) : [])
        pass.views.reserveCapacity(views.count)
        forEachView(views.count) { i in
            votes(of: views[i], mesh: mesh, geometry: geometry, target: target, anyInstance: anyInstance, options: options)
        } consume: { _, outcome in
            pass.views.append((outcome.label, outcome.skip, outcome.focusPixel, outcome.triangles.count))
            if anyInstance {
                for (triangle, value) in zip(outcome.triangles, outcome.anyValues) {
                    pass.seenAll[Int(triangle)] += 1
                    pass.insideAny[Int(triangle)] += value
                }
            }
            if let skip = outcome.skip {
                pass.skips[skip] += 1
                return
            }
            pass.used += 1
            if outcome.personTarget { pass.personViews += 1 }
            for (triangle, value) in zip(outcome.triangles, outcome.values) {
                pass.seen[Int(triangle)] += 1
                pass.inside[Int(triangle)] += value
            }
        }
        return pass
    }

    /// Runs `body` for every keyframe index, as many at once as there are cores, and hands the results
    /// to `consume` in order (a batch at a time: a view's votes are large).
    static func forEachView<Value>(_ count: Int, _ body: @Sendable (Int) -> Value, consume: (Int, Value) -> Void) {
        let batch = max(1, ProcessInfo.processInfo.activeProcessorCount)
        var slots = [Value?](repeating: nil, count: batch)
        for start in stride(from: 0, to: count, by: batch) {
            let end = min(count, start + batch)
            slots.withUnsafeMutableBufferPointer { buffer in
                let shared = SharedSlots(buffer)
                DispatchQueue.concurrentPerform(iterations: end - start) { i in
                    shared[i] = body(start + i)
                }
            }
            for slot in 0..<(end - start) {
                if let value = slots[slot] { consume(start + slot, value) }
                slots[slot] = nil
            }
        }
    }

    // MARK: - The consensus

    /// The masks' own subject: triangles inside some instance in most keyframes that see them
    /// (`seedShare`), as connected pieces; a piece qualifies when the keyframes find it inside an
    /// instance in `minSubjectShare` of all of them. Of the qualified, the one nearest the focus (if
    /// any), else the largest. nil subject when none qualifies.
    static func consensus(
        _ mesh: TriangleMesh, views: [ObjectCleanupView], geometry: TriangleGeometry, pass: Pass, focus: SIMD3<Float>?,
        options: Options
    ) -> (subject: (seed: [Bool], centre: SIMD3<Float>)?, report: Consensus) {
        var report = Consensus()
        let count = geometry.count
        guard !pass.seenAll.isEmpty, !views.isEmpty else { return (nil, report) }
        var isSeed = [Bool](repeating: false, count: count)
        for t in 0..<count where geometry.area[t] > 0 && pass.seenAll[t] >= Float(options.minViews)
            && pass.insideAny[t] >= options.seedShare * pass.seenAll[t] {
            isSeed[t] = true
            report.seedTriangles += 1
        }
        let pieces = geometry.components(where: isSeed)
        guard pieces.count > 0 else { return (nil, report) }
        var pieceArea = [Float](repeating: 0, count: pieces.count)
        for t in 0..<count where pieces.label[t] >= 0 { pieceArea[Int(pieces.label[t])] += geometry.area[t] }
        let chosenPieces = Array((0..<pieces.count).sorted { pieceArea[$0] > pieceArea[$1] }.prefix(max(1, options.maxCandidates)))
        var slot = [Int32](repeating: -1, count: pieces.count)
        for (index, piece) in chosenPieces.enumerated() { slot[piece] = Int32(index) }
        let candidateOf = pieces.label.map { $0 >= 0 ? slot[Int($0)] : -1 }
        let k = chosenPieces.count
        let area = chosenPieces.map { pieceArea[$0] }
        report.candidates = k

        // Per keyframe: how much of each candidate it sees, and how much of that is inside an instance.
        var found = [Int](repeating: 0, count: k)
        forEachView(views.count) { i -> [Float] in
            let view = views[i]
            var sums = [Float](repeating: 0, count: 2 * k)
            guard view.mask.instanceCount > 0 else { return sums }
            let intrinsics = view.intrinsics.scaled(toWidth: view.mask.width, height: view.mask.height)
            let visible = visibility(of: view, intrinsics: intrinsics, mesh: mesh, geometry: geometry, options: options)
            let people = options.removePeople ? view.mask.people : nil
            for (triangle, pixel) in zip(visible.triangles, visible.pixels) {
                let candidate = Int(candidateOf[Int(triangle)])
                guard candidate >= 0 else { continue }
                let a = geometry.area[Int(triangle)]
                sums[2 * candidate] += a
                sums[2 * candidate + 1] += a * insideAnyInstance(view.mask, people: people, at: pixel)
            }
            return sums
        } consume: { _, sums in
            for c in 0..<k where sums[2 * c] > 0 && sums[2 * c] >= options.subjectVisibleShare * area[c]
                && sums[2 * c + 1] >= options.subjectInsideShare * sums[2 * c] {
                found[c] += 1
            }
        }
        let coverage = found.map { Float($0) / Float(views.count) }
        var distance = [Float?](repeating: nil, count: k)
        if let focus {
            for t in 0..<count where candidateOf[t] >= 0 {
                let c = Int(candidateOf[t])
                let d = length(geometry.centroid[t] - focus)
                if distance[c].map({ d < $0 }) ?? true { distance[c] = d }
            }
        }
        let qualified = (0..<k).filter { coverage[$0] >= options.minSubjectShare }
        report.qualified = qualified.count
        let chosen: Int
        if qualified.isEmpty {
            chosen = (0..<k).max { (coverage[$0], area[$0]) < (coverage[$1], area[$1]) }!
        } else if focus != nil {
            chosen = qualified.min { (distance[$0] ?? .infinity) < (distance[$1] ?? .infinity) }!
        } else {
            chosen = qualified[0]  // the largest: candidates are by area
        }
        report.area = area[chosen]
        report.coverage = coverage[chosen]
        report.distanceToFocus = distance[chosen]
        report.accepted = !qualified.isEmpty
        guard report.accepted else { return (nil, report) }
        let seed = candidateOf.map { $0 == Int32(chosen) }
        var weighted = SIMD3<Float>.zero, weight: Float = 0
        for t in 0..<count where seed[t] {
            weighted += geometry.centroid[t] * geometry.area[t]
            weight += geometry.area[t]
        }
        return ((seed, weight > 0 ? weighted / weight : .zero), report)
    }

    // MARK: - One view

    /// A view's votes: the triangles it sees and how much of each is the object (0…1).
    struct ViewVotes {
        /// Why it does not vote; nil when it does.
        var skip: SkipReason?
        var personTarget = false
        /// The target's label here (0 when skipped).
        var label: UInt8 = 0
        /// Where the focus projects (mask pixels), for focus targets.
        var focusPixel: SIMD2<Float>?
        /// The seen triangles (also when skipped)…
        var triangles: [Int32] = []
        /// …their «object» votes (empty when skipped)…
        var values: [Float] = []
        /// …and how much each is inside some non-person instance (when asked for).
        var anyValues: [Float] = []

        var skipped: Bool { skip != nil }
    }

    static func votes(
        of view: ObjectCleanupView, mesh: TriangleMesh, geometry: TriangleGeometry, target: Target, seed: [Bool], options: Options
    ) -> ViewVotes {
        let viewTarget: ViewTarget = switch target {
        case .automatic(let focus): .focus(focus)
        case .limitBox(let centre): .focus(centre)
        case .point: .seed(seed)
        }
        return votes(of: view, mesh: mesh, geometry: geometry, target: viewTarget, anyInstance: false, options: options)
    }

    static func votes(
        of view: ObjectCleanupView, mesh: TriangleMesh, geometry: TriangleGeometry, target: ViewTarget, anyInstance: Bool,
        options: Options
    ) -> ViewVotes {
        let mask = view.mask
        let intrinsics = view.intrinsics.scaled(toWidth: mask.width, height: mask.height)
        let visible = visibility(of: view, intrinsics: intrinsics, mesh: mesh, geometry: geometry, options: options)
        var result = ViewVotes(triangles: visible.triangles)
        let peopleChannel = options.removePeople ? mask.people : nil
        if anyInstance {
            result.anyValues = visible.pixels.map { insideAnyInstance(mask, people: peopleChannel, at: $0) }
        }
        let hasInstance = mask.instances.contains { $0 != 0 }

        // The target's label here.
        var label: UInt8 = 0
        switch target {
        case .focus(let focus):
            let projection = focus.flatMap { intrinsics.project(view.cameraToWorld.inverse.apply($0)) }
            result.focusPixel = projection?.pixel
            guard hasInstance else {
                result.skip = .noInstance
                return result
            }
            guard let projection else {
                result.skip = .noFocus
                return result
            }
            label = nearestLabel(in: mask, to: projection.pixel, radius: options.focusSearchPixels(width: mask.width, height: mask.height))
            if label == 0 {
                let p = projection.pixel
                let outside = p.x < -0.5 || p.y < -0.5 || p.x >= Float(mask.width) - 0.5 || p.y >= Float(mask.height) - 0.5
                result.skip = outside ? .focusOutsideImage : .noInstanceNearFocus
                return result
            }
        case .seed(let seed):
            guard hasInstance else {
                result.skip = .noInstance
                return result
            }
            var tally: [UInt8: Int] = [:]
            var seenSeed = false
            for (t, p) in zip(visible.triangles, visible.pixels) where seed[Int(t)] {
                seenSeed = true
                let value = mask.label(at: nearestPixel(p))
                if value != 0 { tally[value, default: 0] += 1 }
            }
            label = tally.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key ?? 0
            if label == 0 {
                result.skip = seenSeed ? .seedNotLabelled : .seedNotSeen
                return result
            }
        }
        result.label = label

        // Object pixels: the label, minus people unless the label is mostly a person.
        var people = peopleChannel
        if let channel = people {
            var area = 0, personArea = 0
            for i in 0..<mask.instances.count where mask.instances[i] == label {
                area += 1
                if channel[i] >= 128 { personArea += 1 }
            }
            if personArea * 2 > area {
                result.personTarget = true
                people = nil
            }
        }
        result.values = visible.pixels.map { p in
            bilinear(p, width: mask.width, height: mask.height) { index in
                guard mask.instances[index] == label else { return 0 }
                if let people, people[index] >= 128 { return 0 }
                return 1
            }
        }
        return result
    }

    /// The triangles a view sees and where their centres fall (mask pixels): facing the camera, inside
    /// the picture away from its edges, not behind the mesh (z-buffer) or the LiDAR frame.
    static func visibility(
        of view: ObjectCleanupView, intrinsics: CameraIntrinsics, mesh: TriangleMesh, geometry: TriangleGeometry, options: Options
    ) -> (triangles: [Int32], pixels: [SIMD2<Float>]) {
        let mask = view.mask
        let raster = MeshRasterizer.render(mesh, cameraToWorld: view.cameraToWorld, intrinsics: intrinsics)
        let worldToCamera = view.cameraToWorld.inverse
        let eye = view.cameraToWorld.translation
        let margin = options.borderMargin * Float(min(mask.width, mask.height))
        let highX = Float(mask.width - 1) - margin, highY = Float(mask.height - 1) - margin
        let depthWorldToCamera = view.depth.map { $0.cameraToWorld.inverse }

        var triangles: [Int32] = []
        var pixels: [SIMD2<Float>] = []
        for t in 0..<geometry.count where geometry.area[t] > 0 {
            let centre = geometry.centroid[t]
            let toCamera = eye - centre
            let distance = length(toCamera)
            guard distance > 1e-4, dot(geometry.normal[t], toCamera) >= options.minViewCosine * distance,
                  let projection = intrinsics.project(worldToCamera.apply(centre))
            else { continue }
            let p = projection.pixel
            guard p.x >= margin, p.y >= margin, p.x <= highX, p.y <= highY else { continue }
            let tolerance = options.depthTolerance + 0.01 * projection.depth
            if let nearest = nearestDepth(raster, around: nearestPixel(p), radius: options.occlusionMargin),
               projection.depth > nearest + tolerance { continue }
            if let depth = view.depth, let toDepth = depthWorldToCamera,
               let measured = depth.intrinsics.project(toDepth.apply(centre)) {
                let pixel = nearestPixel(measured.pixel)
                if depth.intrinsics.contains(pixel) {
                    let value = depth.depth[pixel.y * depth.width + pixel.x]
                    if value.isFinite, value > 0, measured.depth > value + tolerance + 0.02 * measured.depth { continue }
                }
            }
            triangles.append(Int32(t))
            pixels.append(p)
        }
        return (triangles, pixels)
    }

    /// A mask value at a point between pixel centres, bilinear (an edge counts half); `value` gets
    /// the pixel's index, the picture's edge repeats.
    @inline(__always)
    static func bilinear(_ p: SIMD2<Float>, width: Int, height: Int, _ value: (Int) -> Float) -> Float {
        let x0 = p.x.rounded(.down), y0 = p.y.rounded(.down)
        let fx = p.x - x0, fy = p.y - y0
        let ix = Int(x0), iy = Int(y0)
        @inline(__always) func at(_ x: Int, _ y: Int) -> Float {
            value(min(max(y, 0), height - 1) * width + min(max(x, 0), width - 1))
        }
        let top = at(ix, iy) * (1 - fx) + at(ix + 1, iy) * fx
        let bottom = at(ix, iy + 1) * (1 - fx) + at(ix + 1, iy + 1) * fx
        return top * (1 - fy) + bottom * fy
    }

    /// How much a point is inside some instance that is not a person (bilinear).
    @inline(__always)
    static func insideAnyInstance(_ mask: ObjectMask, people: [UInt8]?, at p: SIMD2<Float>) -> Float {
        bilinear(p, width: mask.width, height: mask.height) { index in
            guard mask.instances[index] != 0 else { return 0 }
            if let people, people[index] >= 128 { return 0 }
            return 1
        }
    }

    /// The nearest surface within `radius` pixels of a pixel, or nil when there is none.
    @inline(__always)
    static func nearestDepth(_ raster: MeshRaster, around pixel: SIMD2<Int>, radius: Int) -> Float? {
        var nearest = Float.infinity
        for y in max(0, pixel.y - radius)...max(0, min(raster.height - 1, pixel.y + radius)) {
            for x in max(0, pixel.x - radius)...max(0, min(raster.width - 1, pixel.x + radius)) {
                let value = raster.depth[y * raster.width + x]
                if value > 0 && value < nearest { nearest = value }
            }
        }
        return nearest.isFinite ? nearest : nil
    }

    /// The label at a pixel, else the nearest non-background label within `radius` pixels, else 0.
    static func nearestLabel(in mask: ObjectMask, to point: SIMD2<Float>, radius: Float) -> UInt8 {
        let centre = nearestPixel(point)
        let direct = mask.label(at: centre)
        if direct != 0 { return direct }
        let r = Int(radius.rounded(.up))
        let x0 = max(0, centre.x - r), x1 = min(mask.width - 1, centre.x + r)
        let y0 = max(0, centre.y - r), y1 = min(mask.height - 1, centre.y + r)
        guard x0 <= x1, y0 <= y1 else { return 0 }
        var best: (distance: Int, label: UInt8) = (Int.max, 0)
        for y in y0...y1 {
            for x in x0...x1 {
                let value = mask.instances[y * mask.width + x]
                guard value != 0 else { continue }
                let dx = x - centre.x, dy = y - centre.y
                let squared = dx * dx + dy * dy
                if squared < best.distance { best = (squared, value) }
            }
        }
        return Float(best.distance) <= radius * radius ? best.label : 0
    }

    // MARK: - Seed, support, pieces

    static func seedTriangles(near point: SIMD3<Float>, geometry: TriangleGeometry, radius: Float) -> [Bool] {
        var seed = [Bool](repeating: false, count: geometry.count)
        var nearest = (index: -1, distance: Float.infinity)
        for t in 0..<geometry.count where geometry.area[t] > 0 {
            let distance = length(geometry.centroid[t] - point)
            if distance <= radius { seed[t] = true }
            if distance < nearest.distance { nearest = (t, distance) }
        }
        if nearest.index >= 0 { seed[nearest.index] = true }
        return seed
    }

    /// The member triangle whose centre is nearest to `point`.
    static func nearestTriangle(to point: SIMD3<Float>, among member: [Bool], geometry: TriangleGeometry) -> Int? {
        var best = (index: -1, distance: Float.infinity)
        for t in 0..<geometry.count where member[t] {
            let distance = length(geometry.centroid[t] - point)
            if distance < best.distance { best = (t, distance) }
        }
        return best.index >= 0 ? best.index : nil
    }

    /// Keeps the target's piece (the one holding most anchors) and the pieces not much smaller than
    /// it or within reach of it (`Options.pieceReach(forSize:)`), unless they are far from it
    /// (`Options.pieceFar(forSize:)`); drops the rest. Counts into `report`.
    static func dropStrayPieces(
        _ keep: inout [Bool], anchors: [Bool], mesh: TriangleMesh, geometry: TriangleGeometry, options: Options, report: inout Report
    ) {
        let count = geometry.count
        let objectPiece = targetPiece(keep: keep, seed: anchors, geometry: geometry)
        let pieces = geometry.components(where: keep)
        var pieceArea = [Float](repeating: 0, count: pieces.count)
        for t in 0..<count where pieces.label[t] >= 0 { pieceArea[Int(pieces.label[t])] += geometry.area[t] }
        let objectArea = objectPiece.map { pieceArea[Int(pieces.label[$0])] } ?? (pieceArea.max() ?? 0)
        var near = [Bool](repeating: false, count: pieces.count)
        var far = [Bool](repeating: false, count: pieces.count)
        if let objectPiece {
            let label = pieces.label[objectPiece]
            let size = boxDiagonal(of: mesh, where: pieces.label.map { $0 == label })
            report.targetSize = size
            near = piecesNear(label, pieces: pieces.label, count: pieces.count, mesh: mesh, reach: options.pieceReach(forSize: size))
            far = piecesFar(label, pieces: pieces.label, count: pieces.count, mesh: mesh, distance: options.pieceFar(forSize: size))
        }
        var dropPiece = [Bool](repeating: false, count: pieces.count)
        var keptNear = 0, droppedFar = 0
        for piece in 0..<pieces.count {
            if far[piece] {
                dropPiece[piece] = true
                droppedFar += 1
            } else if pieceArea[piece] < objectArea * options.minPieceShare {
                if near[piece] { keptNear += 1 } else { dropPiece[piece] = true }
            }
            if dropPiece[piece] { report.piecesRemoved += 1 }
        }
        report.piecesKeptNear = keptNear  // the last pass's
        report.piecesFar = (report.piecesFar ?? 0) + droppedFar
        for t in 0..<count where keep[t] && dropPiece[Int(pieces.label[t])] {
            keep[t] = false
            report.piecesRemovedTriangles += 1
        }
    }

    /// The diagonal of the box around the member triangles' corners (metres); 0 when there are none.
    static func boxDiagonal(of mesh: TriangleMesh, where member: [Bool]) -> Float {
        var low = SIMD3<Float>(repeating: .infinity), high = SIMD3<Float>(repeating: -.infinity)
        for t in 0..<mesh.triangleCount where member[t] {
            for corner in 0..<3 {
                let p = mesh.positions[Int(mesh.indices[t * 3 + corner])]
                low = pointwiseMin(low, p)
                high = pointwiseMax(high, p)
            }
        }
        return low.x <= high.x ? length(high - low) : 0
    }

    /// Per piece: whether its box is farther than `distance` from the box of the piece `target`
    /// (the boxes' gap is never more than the pieces' own, so a piece is called far only when it is).
    static func piecesFar(_ target: Int32, pieces label: [Int32], count: Int, mesh: TriangleMesh, distance: Float) -> [Bool] {
        var low = [SIMD3<Float>](repeating: SIMD3(repeating: .infinity), count: count)
        var high = [SIMD3<Float>](repeating: SIMD3(repeating: -.infinity), count: count)
        for t in 0..<mesh.triangleCount where label[t] >= 0 {
            let piece = Int(label[t])
            for corner in 0..<3 {
                let p = mesh.positions[Int(mesh.indices[t * 3 + corner])]
                low[piece] = pointwiseMin(low[piece], p)
                high[piece] = pointwiseMax(high[piece], p)
            }
        }
        let t = Int(target)
        return (0..<count).map { piece in
            guard piece != t, low[piece].x <= high[piece].x else { return false }
            let gap = pointwiseMax(SIMD3(repeating: 0), pointwiseMax(low[piece] - high[t], low[t] - high[piece]))
            return length(gap) > distance
        }
    }

    /// Per piece: whether a corner of it is within `reach` of a corner of the piece `target`.
    static func piecesNear(_ target: Int32, pieces label: [Int32], count: Int, mesh: TriangleMesh, reach: Float) -> [Bool] {
        var near = [Bool](repeating: false, count: count)
        guard reach > 0 else { return near }
        func cell(_ p: SIMD3<Float>) -> SIMD3<Int32> {
            SIMD3(Int32((p.x / reach).rounded(.down)), Int32((p.y / reach).rounded(.down)), Int32((p.z / reach).rounded(.down)))
        }
        // The target's vertices, each once.
        var grid: [SIMD3<Int32>: [SIMD3<Float>]] = [:]
        var added = [Bool](repeating: false, count: mesh.positions.count)
        for t in 0..<mesh.triangleCount where label[t] == target {
            for corner in 0..<3 {
                let vertex = Int(mesh.indices[t * 3 + corner])
                guard !added[vertex] else { continue }
                added[vertex] = true
                let p = mesh.positions[vertex]
                grid[cell(p), default: []].append(p)
            }
        }
        for t in 0..<mesh.triangleCount where label[t] >= 0 && label[t] != target && !near[Int(label[t])] {
            search: for corner in 0..<3 {
                let p = mesh.positions[Int(mesh.indices[t * 3 + corner])]
                let home = cell(p)
                for dz: Int32 in -1...1 {
                    for dy: Int32 in -1...1 {
                        for dx: Int32 in -1...1 {
                            for q in grid[home &+ SIMD3(dx, dy, dz)] ?? [] where length(q - p) <= reach {
                                near[Int(label[t])] = true
                                break search
                            }
                        }
                    }
                }
            }
        }
        return near
    }

    /// The object's piece: the one holding most of the anchors (the tap, the triangle nearest the
    /// focus), else the largest.
    static func targetPiece(keep: [Bool], seed: [Bool], geometry: TriangleGeometry) -> Int? {
        let pieces = geometry.components(where: keep)
        guard pieces.count > 0 else { return nil }
        var seedCount = [Int](repeating: 0, count: pieces.count)
        var area = [Float](repeating: 0, count: pieces.count)
        var representative = [Int](repeating: -1, count: pieces.count)
        for t in 0..<geometry.count where pieces.label[t] >= 0 {
            let piece = Int(pieces.label[t])
            area[piece] += geometry.area[t]
            if seed[t] { seedCount[piece] += 1 }
            if representative[piece] < 0 { representative[piece] = t }
        }
        let best = (0..<pieces.count).max { (seedCount[$0], area[$0]) < (seedCount[$1], area[$1]) }!
        return representative[best]
    }

    /// Dropped patches enclosed by kept triangles: they touch kept triangles, have no border of their
    /// own (the room's floor does) and are small. A closed floater away from the object touches
    /// nothing and is not a hole.
    static func enclosedHoles(keep: [Bool], geometry: TriangleGeometry, maxShare: Float) -> (member: [Bool], count: Int) {
        let keptArea = (0..<geometry.count).reduce(Float(0)) { keep[$1] ? $0 + geometry.area[$1] : $0 }
        let holes = geometry.components(where: keep.map { !$0 })
        var area = [Float](repeating: 0, count: holes.count)
        var open = [Bool](repeating: false, count: holes.count)
        var touchesKept = [Bool](repeating: false, count: holes.count)
        for t in 0..<geometry.count where holes.label[t] >= 0 {
            let hole = Int(holes.label[t])
            area[hole] += geometry.area[t]
            if geometry.onBorder[t] { open[hole] = true }
            if !touchesKept[hole], geometry.neighbours(of: t).contains(where: { keep[$0] }) { touchesKept[hole] = true }
        }
        let enclosed = (0..<holes.count).map { touchesKept[$0] && !open[$0] && area[$0] <= keptArea * maxShare }
        let member = (0..<geometry.count).map { holes.label[$0] >= 0 && enclosed[Int(holes.label[$0])] }
        return (member, enclosed.filter { $0 }.count)
    }

    /// The horizontal patch at the bottom of what stays, and the triangles of it to drop: the parts of
    /// it that reach what was dropped (the rest of the table) or the scan's border. Parts enclosed by
    /// the object (a vase's inside bottom, a plate's well) stay.
    static func supportPlane(keep: [Bool], geometry: TriangleGeometry, options: Options) -> (height: Float, triangles: [Int])? {
        let minUp = cosf(options.supportMaxTilt)
        var low = Float.infinity, high = -Float.infinity, keptArea: Float = 0
        for t in 0..<geometry.count where keep[t] {
            low = min(low, geometry.centroid[t].y)
            high = max(high, geometry.centroid[t].y)
            keptArea += geometry.area[t]
        }
        guard low < high else { return nil }
        // Area of upward-facing kept triangles by height, 2 mm bins, over the lower 30 %.
        let bin: Float = 0.002
        let top = low + (high - low) * 0.3 + 0.01
        let bins = Int(((top - low) / bin).rounded(.up)) + 1
        var histogram = [Float](repeating: 0, count: bins)
        for t in 0..<geometry.count where keep[t] && geometry.normal[t].y >= minUp {
            let y = geometry.centroid[t].y
            guard y <= top else { continue }
            histogram[min(bins - 1, Int((y - low) / bin))] += geometry.area[t]
        }
        // The lowest patch with some area (the inside bottom of a vase may be larger than what is
        // left of the table around its foot, but it is higher).
        var best = (index: -1, area: Float(0))
        for i in 0..<bins {
            let area = histogram[max(0, i - 1)...min(bins - 1, i + 1)].reduce(0, +)
            if best.index >= 0 && area <= best.area { break }
            if area >= keptArea * 0.001 { best = (i, area) }
        }
        guard best.index >= 0 else { return nil }
        // The plane's height: the area-weighted mean of the triangles in the winning bins.
        let window = (low + Float(best.index - 1) * bin)...(low + Float(best.index + 2) * bin)
        var weighted: Float = 0, weight: Float = 0
        for t in 0..<geometry.count where keep[t] && geometry.normal[t].y >= minUp && window.contains(geometry.centroid[t].y) {
            weighted += geometry.centroid[t].y * geometry.area[t]
            weight += geometry.area[t]
        }
        guard weight > 0 else { return nil }
        let height = weighted / weight

        // Patches of the plane; those that run on into a dropped part of the same plane at least as
        // large as themselves (the rest of the table), or reach the border, are the support. A flat
        // top of a small object (a wallet, a figurine's base) meets only its own dropped sides.
        let level = (0..<geometry.count).map { t in
            geometry.normal[t].y >= minUp && abs(geometry.centroid[t].y - height) <= options.supportTolerance
        }
        let onPlane = (0..<geometry.count).map { keep[$0] && level[$0] }
        let patches = geometry.components(where: onPlane)
        guard patches.count > 0 else { return nil }
        let holes = enclosedHoles(keep: keep, geometry: geometry, maxShare: options.maxHoleShare).member
        let rest = geometry.components(where: (0..<geometry.count).map { !keep[$0] && !holes[$0] && level[$0] })
        var restArea = [Float](repeating: 0, count: rest.count)
        var patchArea = [Float](repeating: 0, count: patches.count)
        for t in 0..<geometry.count {
            if rest.label[t] >= 0 { restArea[Int(rest.label[t])] += geometry.area[t] }
            if patches.label[t] >= 0 { patchArea[Int(patches.label[t])] += geometry.area[t] }
        }
        var outside = [Bool](repeating: false, count: patches.count)
        for t in 0..<geometry.count where patches.label[t] >= 0 {
            let patch = Int(patches.label[t])
            guard !outside[patch] else { continue }
            if geometry.onBorder[t] || geometry.neighbours(of: t).contains(where: { rest.label[$0] >= 0 && restArea[Int(rest.label[$0])] >= patchArea[patch] }) {
                outside[patch] = true
            }
        }
        let dropped = (0..<geometry.count).filter { patches.label[$0] >= 0 && outside[Int(patches.label[$0])] }
        return dropped.isEmpty ? nil : (height, dropped)
    }

    static func determinant3(_ m: [[Double]]) -> Double {
        m[0][0] * (m[1][1] * m[2][2] - m[1][2] * m[2][1])
            - m[0][1] * (m[1][0] * m[2][2] - m[1][2] * m[2][0])
            + m[0][2] * (m[1][0] * m[2][1] - m[1][1] * m[2][0])
    }
}

/// Per-triangle geometry and edge adjacency over positions (copies of a vertex on a UV seam count as
/// one, so a textured model is as connected as its surface).
struct TriangleGeometry: Sendable {
    let count: Int
    let centroid: [SIMD3<Float>]
    let normal: [SIMD3<Float>]
    let area: [Float]
    /// Neighbours sharing an edge: `adjacency[offsets[t]..<offsets[t + 1]]`.
    let offsets: [Int]
    let adjacency: [Int32]
    /// Has an edge no other triangle shares (the surface's border).
    let onBorder: [Bool]

    init(_ mesh: TriangleMesh) {
        count = mesh.triangleCount
        var centroid = [SIMD3<Float>](repeating: .zero, count: count)
        var normal = [SIMD3<Float>](repeating: .zero, count: count)
        var area = [Float](repeating: 0, count: count)
        for t in 0..<count {
            let (a, b, c) = mesh.triangle(t)
            centroid[t] = (a + b + c) / 3
            let crossed = cross(b - a, c - a)
            let doubled = length(crossed)
            area[t] = doubled / 2
            normal[t] = doubled > 0 ? crossed / doubled : .zero
        }
        self.centroid = centroid
        self.normal = normal
        self.area = area

        // One id per distinct position.
        var ids: [SIMD3<UInt32>: Int32] = [:]
        ids.reserveCapacity(mesh.vertexCount)
        let welded = mesh.positions.map { p -> Int32 in
            let key = SIMD3(p.x.bitPattern, p.y.bitPattern, p.z.bitPattern)
            if let id = ids[key] { return id }
            let id = Int32(ids.count)
            ids[key] = id
            return id
        }
        var byEdge: [Int64: (Int32, Int32, Int32)] = [:]  // first, second triangle, count
        byEdge.reserveCapacity(count * 3 / 2)
        for t in 0..<count {
            for corner in 0..<3 {
                let a = Int64(welded[Int(mesh.indices[t * 3 + corner])])
                let b = Int64(welded[Int(mesh.indices[t * 3 + (corner + 1) % 3])])
                guard a != b else { continue }
                let key = min(a, b) << 32 | max(a, b)
                if let entry = byEdge[key] {
                    byEdge[key] = entry.2 == 1 ? (entry.0, Int32(t), 2) : (entry.0, entry.1, entry.2 + 1)
                } else {
                    byEdge[key] = (Int32(t), -1, 1)
                }
            }
        }
        var degree = [Int](repeating: 0, count: count + 1)
        var border = [Bool](repeating: false, count: count)
        for entry in byEdge.values {
            if entry.2 == 1 {
                border[Int(entry.0)] = true
            } else {
                degree[Int(entry.0)] += 1
                degree[Int(entry.1)] += 1
            }
        }
        var offsets = [Int](repeating: 0, count: count + 1)
        for t in 0..<count { offsets[t + 1] = offsets[t] + degree[t] }
        var fill = offsets
        var adjacency = [Int32](repeating: 0, count: offsets[count])
        for entry in byEdge.values where entry.2 >= 2 {
            adjacency[fill[Int(entry.0)]] = entry.1
            fill[Int(entry.0)] += 1
            adjacency[fill[Int(entry.1)]] = entry.0
            fill[Int(entry.1)] += 1
        }
        self.offsets = offsets
        self.adjacency = adjacency
        onBorder = border
    }

    @inline(__always)
    func neighbours(of t: Int) -> LazyMapSequence<ArraySlice<Int32>, Int> {
        adjacency[offsets[t]..<offsets[t + 1]].lazy.map { Int($0) }
    }

    /// Connected pieces of the triangles where `member` is true (through shared edges): a label per
    /// triangle (−1 for non-members) and the number of pieces.
    func components(where member: [Bool]) -> (label: [Int32], count: Int) {
        var label = [Int32](repeating: -1, count: count)
        var pieces: Int32 = 0
        var stack: [Int] = []
        for start in 0..<count where member[start] && label[start] < 0 {
            label[start] = pieces
            stack.append(start)
            while let t = stack.popLast() {
                for neighbour in neighbours(of: t) where member[neighbour] && label[neighbour] < 0 {
                    label[neighbour] = pieces
                    stack.append(neighbour)
                }
            }
            pieces += 1
        }
        return (label, Int(pieces))
    }
}

/// Slots written from `concurrentPerform`, one index per iteration.
private struct SharedSlots<Element>: @unchecked Sendable {
    let base: UnsafeMutablePointer<Element>

    init(_ buffer: UnsafeMutableBufferPointer<Element>) {
        base = buffer.baseAddress!
    }

    subscript(index: Int) -> Element {
        get { base[index] }
        nonmutating set { base[index] = newValue }
    }
}
