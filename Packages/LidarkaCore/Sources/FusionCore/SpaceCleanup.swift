import Foundation
import MeshCore

/// «AI-обробка» for rooms and spaces (spike S-AI-3): a Quick LiDAR scan of a room made cleaner, the
/// result a new model version (the original stays). On-device AI decides what things are; geometry
/// does the rest:
///
/// 1. **Labels** (when the capture recorded ARKit's classified mesh): Apple's on-device model's
///    wall · floor · ceiling · table · seat · window · door, moved onto our mesh (`SceneLabelTransfer`).
/// 2. **Planes.** The structure's planes: walls, floor and ceiling (from the labels, else from the
///    geometry alone: large planes by normal and offset, the lowest facing up is the floor, the highest
///    facing down the ceiling, upright ones at least `minWallHeight` tall walls), each fitted robustly
///    (the histograms' mode, then least squares reweighted by Tukey's biweight). A plane's triangles
///    (facing its way within `regionAngleDegrees`, within twice the snap tolerance τ) split into
///    regions at steps; a region whose mean offset is under τ/2 lies on the plane, one farther is
///    relief (a skirting board, a frame, a door casing) and stays as it is.
/// 3. **People and moving clutter.** Each keyframe's person segmentation (Vision) votes per triangle,
///    as in «Вирізати предмет»; a triangle mostly a person goes. And where a keyframe's LiDAR saw *through*
///    a triangle (the surface was not there then: someone walked away, a chair was moved), it votes
///    «gone»; seen through often enough, it goes. Unseen triangles next to what went follow their
///    neighbours. The structure never goes (on a plane, or ARKit's own face says so).
/// 4. **Flatten.** Vertices of the regions on a plane within τ move onto it; on two planes, onto
///    their line (a corner), on three, onto their point; between τ and 2τ, part of the way.
/// 5. **Holes** bounded by one plane, no larger than `maxHoleArea`, are filled flat (not doorways:
///    their border is on several planes; not windows or doors when the labels say so).
/// 6. **Floaters:** small pieces touching no structure (and not labelled furniture) go.
///
/// The mesh may be textured (vertex copies on UV seams): copies of a position move together.
public enum SpaceCleanup {
    /// Where the structure's labels came from.
    public enum LabelSource: String, Codable, Sendable {
        /// ARKit's classified mesh recorded with the capture.
        case arkit
        /// None: geometry only (scans recorded without it, every scan made before S-AI-3).
        case none
    }

    public enum Outcome: String, Codable, CaseIterable, Sendable {
        case cleaned
        /// No wall, floor or ceiling found: not a space (an object scan goes to «Вирізати предмет»).
        case noStructure = "no_structure"
        /// Planes found, nothing to change.
        case unchanged

        public var explanation: String {
            switch self {
            case .cleaned: "cleaned the space"
            case .noStructure: "no structure: no wall, floor or ceiling plane found (not a space?)"
            case .unchanged: "nothing to change"
            }
        }
    }

    /// Why a triangle went.
    public enum Removal: UInt8, Codable, Sendable {
        case person = 1
        /// The LiDAR saw through it later: it moved or left.
        case transient
        /// Unseen, next to what went.
        case grown
        case floater
    }

    public enum PlaneKind: String, Codable, CaseIterable, Sendable {
        case floor, ceiling, wall

        var surface: SurfaceClass {
            switch self {
            case .floor: .floor
            case .ceiling: .ceiling
            case .wall: .wall
            }
        }
    }

    public struct Options: Codable, Equatable, Sendable {
        /// Use ARKit's labels when the capture has them.
        public var useLabels = true
        public var labels = SceneLabelTransfer.Options()

        // People and moving clutter.
        public var removePeople = true
        /// A triangle is a person when this share of its votes says so…
        public var personRatio: Float = 0.5
        /// …and they add up to this many (a mask's edge counts half), in at least `minViews` keyframes.
        public var minPersonVotes: Float = 1.5
        public var minViews = 2
        /// Where ARKit's own face says table, seat, window or door, the share must be this high.
        public var furniturePersonRatio: Float = 0.8
        /// A piece of what went (with the unseen triangles that followed it) stays when the masks voted
        /// less than this of it away (m²) and the LiDAR saw through none of it: a person is larger, a
        /// mask's false spot is not.
        public var minPersonPiece: Float = 0.02
        public var removeTransient = true
        /// Seen through in at least this share of the keyframes that see the spot…
        public var transientShare: Float = 0.35
        /// …and in at least this many.
        public var minTransientViews = 2
        /// The LiDAR is past the triangle by more than this (metres) plus `freeSpaceRelative` of the
        /// distance, in all of the 3 × 3 pixels around it (a silhouette's mixed pixels do not count).
        public var freeSpaceTolerance: Float = 0.05
        public var freeSpaceRelative: Float = 0.02
        /// Seen through only when looked at this frontally (cosine): grazing LiDAR is unreliable.
        public var minThroughCosine: Float = 0.3
        /// Visibility, as in `ObjectCleanup.Options`.
        public var minViewCosine: Float = 0.1
        public var depthTolerance: Float = 0.01
        public var occlusionMargin = 2
        public var borderMargin: Float = 0.02
        /// Layers of unseen triangles that follow what went next to them.
        public var growLayers = 6

        // Planes.
        public var flatten = true
        /// The capture's voxel (metres): the planes' histograms use it.
        public var voxelSize: Float = 0.02
        /// τ, metres: vertices within τ of their plane move onto it, those within 2τ part of the way.
        /// 1 cm: about the LiDAR's own error on a wall at room distances, and under the relief rooms
        /// have (skirting boards, door casings, frames stand 1.2–2.5 cm proud). At 1.5 cm the synthetic
        /// room's 15 mm skirting was flattened at 1.5 and 2 cm voxels (the fusion turns its step into a
        /// ramp); at 1 cm it stays at any voxel (docs/spikes/s-ai-3-space-cleanup.md).
        public var snapTolerance: Float = 0.01
        /// Triangles facing within this of a plane's normal find it and fit it (degrees)…
        public var planeAngleDegrees: Float = 20
        /// …and within this make its regions (the noise tilts a fine mesh's triangles more).
        public var regionAngleDegrees: Float = 35
        /// A wall needs this much flat area (m²), a floor or a ceiling `minFloorArea`.
        public var minPlaneArea: Float = 0.5
        public var minFloorArea: Float = 1.0
        /// Within this of horizontal or vertical (degrees), a plane is a floor, a ceiling or a wall.
        public var orientationDegrees: Float = 20
        /// Without labels, an upright plane is a wall when its triangles span this much height (metres):
        /// a sofa's back or a table's side is not.
        public var minWallHeight: Float = 1.0

        // Holes.
        public var fillHoles = true
        /// m² and metres across.
        public var maxHoleArea: Float = 0.25
        public var maxHoleSpan: Float = 0.8

        // Floaters.
        public var removeFloaters = true
        /// m².
        public var maxFloaterArea: Float = 0.05

        public init() {}

        enum CodingKeys: String, CodingKey {
            case useLabels, labels, removePeople, personRatio, minPersonVotes, minViews, furniturePersonRatio, minPersonPiece
            case removeTransient, transientShare
            case minTransientViews, freeSpaceTolerance, freeSpaceRelative, minThroughCosine, minViewCosine, depthTolerance
            case occlusionMargin, borderMargin, growLayers, flatten, voxelSize, snapTolerance, planeAngleDegrees, regionAngleDegrees, minPlaneArea
            case minFloorArea, orientationDegrees, minWallHeight, fillHoles, maxHoleArea, maxHoleSpan, removeFloaters, maxFloaterArea
        }

        /// Missing keys keep their defaults: a run saved before an option existed still replays.
        public init(from decoder: any Decoder) throws {
            self.init()
            let c = try decoder.container(keyedBy: CodingKeys.self)
            func read<Value: Decodable>(_ key: CodingKeys, _ value: inout Value) throws {
                if let decoded = try c.decodeIfPresent(Value.self, forKey: key) { value = decoded }
            }
            try read(.useLabels, &useLabels)
            try read(.labels, &labels)
            try read(.removePeople, &removePeople)
            try read(.personRatio, &personRatio)
            try read(.minPersonVotes, &minPersonVotes)
            try read(.minViews, &minViews)
            try read(.furniturePersonRatio, &furniturePersonRatio)
            try read(.minPersonPiece, &minPersonPiece)
            try read(.removeTransient, &removeTransient)
            try read(.transientShare, &transientShare)
            try read(.minTransientViews, &minTransientViews)
            try read(.freeSpaceTolerance, &freeSpaceTolerance)
            try read(.freeSpaceRelative, &freeSpaceRelative)
            try read(.minThroughCosine, &minThroughCosine)
            try read(.minViewCosine, &minViewCosine)
            try read(.depthTolerance, &depthTolerance)
            try read(.occlusionMargin, &occlusionMargin)
            try read(.borderMargin, &borderMargin)
            try read(.growLayers, &growLayers)
            try read(.flatten, &flatten)
            try read(.voxelSize, &voxelSize)
            try read(.snapTolerance, &snapTolerance)
            try read(.planeAngleDegrees, &planeAngleDegrees)
            try read(.regionAngleDegrees, &regionAngleDegrees)
            try read(.minPlaneArea, &minPlaneArea)
            try read(.minFloorArea, &minFloorArea)
            try read(.orientationDegrees, &orientationDegrees)
            try read(.minWallHeight, &minWallHeight)
            try read(.fillHoles, &fillHoles)
            try read(.maxHoleArea, &maxHoleArea)
            try read(.maxHoleSpan, &maxHoleSpan)
            try read(.removeFloaters, &removeFloaters)
            try read(.maxFloaterArea, &maxFloaterArea)
        }
    }

    /// One plane of the structure and what flattening did to it.
    public struct PlaneReport: Codable, Equatable, Sendable {
        public var kind: PlaneKind
        /// Unit, toward the room; the plane is `dot(normal, p) = offset`.
        public var normal: SIMD3<Float>
        public var offset: Float
        /// m² of its regions on the plane, and of its relief regions kept as they are.
        public var area: Float = 0
        public var reliefRegions = 0
        public var reliefArea: Float = 0
        /// Vertices of its regions on the plane, those within the tolerance (moved), and the RMS
        /// distance of the region's vertices to the plane before and after (metres).
        public var vertices = 0
        public var snapped = 0
        public var rmsBefore: Float = 0
        public var rmsAfter: Float = 0
        /// The share of its vertices within the tolerance before: how well the tolerance fits the scan.
        public var withinTolerance: Float = 0
    }

    public struct Report: Codable, Equatable, Sendable {
        public var triangles = 0
        public var vertices = 0
        public var outcome = Outcome.unchanged
        public var labelSource = LabelSource.none
        public var labels: SceneLabelTransfer.Report?

        // People and moving clutter.
        public var views = 0
        /// Keyframes with a person channel, and those where it found someone.
        public var viewsWithPeopleChannel = 0
        public var viewsWithPeople = 0
        public var viewsWithDepth = 0
        public var personTriangles = 0
        public var personArea: Float = 0
        public var transientTriangles = 0
        public var transientArea: Float = 0
        public var grownTriangles = 0
        /// Person or see-through votes on the structure, ignored.
        public var protectedTriangles = 0
        /// Triangles of pieces with less than `minPersonPiece` of person (and nothing seen through), kept.
        public var personSpeckleTriangles = 0

        // Planes.
        public var snapTolerance: Float = 0
        public var planes: [PlaneReport] = []
        public var snappedVertices = 0
        /// Vertices moved onto a corner line or point.
        public var cornerVertices = 0
        /// Vertices between the tolerance and twice it, moved part of the way.
        public var easedVertices = 0
        public var maxMove: Float = 0

        // Holes.
        public var loops = 0
        public var holesFilled = 0
        public var holeTriangles = 0
        public var holeArea: Float = 0
        /// Loops not filled, by reason (`not_planar`, `outer_border`, `too_large`, `window_or_door`, …).
        public var holeSkips: [String: Int] = [:]

        // Floaters.
        public var floaters = 0
        public var floaterTriangles = 0
        public var floaterArea: Float = 0

        public var removedTriangles = 0
        public var removedArea: Float = 0
        public var keptTriangles = 0
        public var addedTriangles = 0
        public var totalArea: Float = 0
        /// The share of the area on the structure's planes: high for a room, low for an object.
        public var structureShare: Float = 0

        /// Seconds per step.
        public var labelsSeconds: Double = 0
        public var planesSeconds: Double = 0
        public var votesSeconds: Double = 0
        public var flattenSeconds: Double = 0
        public var holesSeconds: Double = 0
        public var floatersSeconds: Double = 0
        public var totalSeconds: Double = 0

        public init() {}
    }

    public struct Result: Sendable {
        /// The cleaned mesh: the kept triangles in their order (moved vertices), then the fills.
        public var mesh: TriangleMesh
        /// Per input triangle.
        public var keep: [Bool]
        /// Per input triangle: why it went (nil: kept).
        public var removal: [Removal?]
        /// Per input triangle: ARKit's class, when there were labels.
        public var labels: [SurfaceClass?]
        /// Per input triangle: the structure plane (index into `report.planes`) its region lies on, −1 for none.
        public var plane: [Int]
        /// The fills: the last `addedTriangles` triangles of `mesh`.
        public var addedTriangles: Int
        public var report: Report
    }

    /// The space cleanup. `views` are the keyframes with their person segmentation (`mask.people`;
    /// instances are not used) and LiDAR frames; none: no people or clutter step. `sceneMesh` is
    /// ARKit's classified mesh, when the capture has one.
    public static func clean(
        _ mesh: TriangleMesh, views: [ObjectCleanupView] = [], sceneMesh: ClassifiedSceneMesh? = nil, options: Options = Options()
    ) -> Result {
        let clock = ContinuousClock()
        let started = clock.now
        var mark = started
        func lap() -> Double {
            let now = clock.now
            defer { mark = now }
            return seconds(mark.duration(to: now))
        }
        var report = Report()
        let count = mesh.triangleCount
        report.triangles = count
        report.vertices = mesh.vertexCount
        report.views = views.count
        let tolerance = options.snapTolerance
        report.snapTolerance = tolerance
        let geometry = TriangleGeometry(mesh)
        let welded = WeldedMesh(mesh)
        report.totalArea = geometry.area.reduce(0, +)

        // 1. Labels.
        var labels = [Int8](repeating: -1, count: count)
        var direct = [Bool](repeating: false, count: count)
        if options.useLabels, let sceneMesh, sceneMesh.faceCount > 0 {
            let transferred = SceneLabelTransfer.transfer(geometry, from: sceneMesh, options: options.labels)
            labels = transferred.labels
            direct = transferred.direct
            report.labels = transferred.report
            report.labelSource = .arkit
        }
        report.labelsSeconds = lap()

        // 2. The structure's planes and their regions (before anything goes: a person standing on
        // the floor does not hide it).
        let structure = SpacePlanes.find(
            mesh: mesh, geometry: geometry, welded: welded, labels: report.labelSource == .arkit ? labels : nil,
            tolerance: tolerance, options: options)
        var onPlane = structure.regionPlane  // per triangle: plane index of its on-plane region, −1
        report.planesSeconds = lap()

        // 3. People and moving clutter.
        var removal = [Removal?](repeating: nil, count: count)
        if !views.isEmpty, options.removePeople || options.removeTransient {
            // On a structure plane, or ARKit's own face near it says wall, floor or ceiling and the
            // triangle faces the way that class does (a label spread from neighbours does not count:
            // it creeps up a leg standing on the floor; nor does a floor label on a shin).
            let region = cos(options.regionAngleDegrees * .pi / 180)
            let isStructure: (Int) -> Bool = { t in
                if onPlane[t] >= 0 { return true }
                guard direct[t], let surface = SurfaceClass(rawValue: UInt8(labels[t])) else { return false }
                let up = geometry.normal[t].y
                switch surface {
                case .floor: return up >= region
                case .ceiling: return up <= -region
                case .wall: return abs(up) <= (1 - region * region).squareRoot()
                default: return false
                }
            }
            let isFurniture: (Int) -> Bool = { t in
                guard direct[t], let surface = SurfaceClass(rawValue: UInt8(labels[t])) else { return false }
                return surface == .table || surface == .seat || surface == .window || surface == .door
            }
            votes(
                mesh, views: views, geometry: geometry, options: options, isStructure: isStructure, isFurniture: isFurniture,
                removal: &removal, report: &report)
        }
        for t in 0..<count where removal[t] != nil { onPlane[t] = -1 }
        report.votesSeconds = lap()

        // 4. Flatten.
        var positions = mesh.positions
        var normals = mesh.normals
        var planeReports = structure.planes.map(\.report)
        if !structure.planes.isEmpty {
            let moved = SpacePlanes.flatten(
                welded: welded, geometry: geometry, planes: structure.planes, regionPlane: onPlane, tolerance: tolerance,
                reports: &planeReports)
            if options.flatten {
                report.snappedVertices = moved.snapped
                report.cornerVertices = moved.corners
                report.easedVertices = moved.eased
                report.maxMove = moved.maxMove
                for v in 0..<mesh.vertexCount {
                    let id = Int(welded.id[v])
                    guard let target = moved.position[id] else { continue }
                    positions[v] = target
                    if let normal = moved.normal[id] { normals?[v] = normal }
                }
            } else {
                for i in planeReports.indices {
                    planeReports[i].rmsAfter = planeReports[i].rmsBefore
                    planeReports[i].snapped = 0
                }
            }
        }
        report.planes = planeReports
        report.flattenSeconds = lap()

        var keep = removal.map { $0 == nil }

        // 6 before 5: the floaters go first, so a piece of debris is not taken for a hole's rim.
        if options.removeFloaters {
            let pieces = geometry.components(where: keep)
            var area = [Float](repeating: 0, count: pieces.count)
            var structureArea = [Float](repeating: 0, count: pieces.count)
            var furnitureArea = [Float](repeating: 0, count: pieces.count)
            for t in 0..<count where pieces.label[t] >= 0 {
                let piece = Int(pieces.label[t])
                area[piece] += geometry.area[t]
                let surface = labels[t] >= 0 ? SurfaceClass(rawValue: UInt8(labels[t])) : nil
                if onPlane[t] >= 0 || surface?.isStructure == true { structureArea[piece] += geometry.area[t] }
                if let surface, surface != .none, !surface.isStructure { furnitureArea[piece] += geometry.area[t] }
            }
            let floater = (0..<pieces.count).map { p in
                structureArea[p] == 0 && area[p] <= options.maxFloaterArea && furnitureArea[p] < 0.5 * area[p]
            }
            report.floaters = floater.filter { $0 }.count
            for t in 0..<count where pieces.label[t] >= 0 && floater[Int(pieces.label[t])] {
                keep[t] = false
                removal[t] = .floater
                report.floaterTriangles += 1
                report.floaterArea += geometry.area[t]
            }
        }
        report.floatersSeconds = lap()

        // 5. Holes.
        var fills = SpaceHoles.Fills()
        if options.fillHoles, !structure.planes.isEmpty {
            fills = SpaceHoles.fill(
                mesh: mesh, positions: positions, welded: welded, keep: keep, planes: structure.planes,
                snappedPlanes: SpacePlanes.vertexPlanes(welded: welded, regionPlane: onPlane, keep: keep, planeCount: structure.planes.count),
                labels: report.labelSource == .arkit ? labels : nil, options: options)
            report.loops = fills.loops
            report.holesFilled = fills.filled
            report.holeTriangles = fills.indices.count / 3
            report.holeArea = fills.area
            report.holeSkips = fills.skips
        }
        report.holesSeconds = lap()

        // The mesh: kept triangles, then the fills (their own vertices: the plane's normal, one
        // stretch of the texture when it fits, else one texel).
        var indices: [UInt32] = []
        indices.reserveCapacity(mesh.indices.count + fills.indices.count)
        for t in 0..<count where keep[t] {
            indices.append(contentsOf: mesh.indices[(t * 3)..<(t * 3 + 3)])
            report.keptTriangles += 1
        }
        let base = UInt32(positions.count)
        positions += fills.positions
        if normals != nil { normals! += fills.normals }
        var uvs = mesh.uvs
        if uvs != nil { uvs! += fills.uvs }
        indices += fills.indices.map { $0 + base }
        report.addedTriangles = fills.indices.count / 3
        for t in 0..<count where !keep[t] {
            report.removedTriangles += 1
            report.removedArea += geometry.area[t]
        }
        var planeArea: Float = 0
        for t in 0..<count where keep[t] && onPlane[t] >= 0 { planeArea += geometry.area[t] }
        report.structureShare = report.totalArea > 0 ? planeArea / report.totalArea : 0
        report.outcome = if structure.planes.isEmpty {
            .noStructure
        } else if report.removedTriangles > 0 || report.snappedVertices > 0 || report.addedTriangles > 0 {
            .cleaned
        } else {
            .unchanged
        }
        let cleaned = (try? TriangleMesh(positions: positions, indices: indices, normals: normals, uvs: uvs, material: mesh.material))?.compacted() ?? mesh
        report.totalSeconds = seconds(started.duration(to: clock.now))
        return Result(
            mesh: cleaned, keep: keep, removal: removal,
            labels: report.labelSource == .arkit ? labels.map { $0 >= 0 ? SurfaceClass(rawValue: UInt8($0)) : nil } : [],
            plane: onPlane, addedTriangles: fills.indices.count / 3, report: report)
    }

    // MARK: - People and moving clutter

    /// One keyframe's evidence: the triangles it sees consistently with its LiDAR and how much of
    /// each is a person (−1 without a person channel), and those it saw through.
    struct ViewEvidence {
        var seen: [Int32] = []
        var person: [Float] = []
        var through: [Int32] = []
        var hasPeople = false
        var anyPerson = false
        var hasDepth = false
    }

    static func votes(
        _ mesh: TriangleMesh, views: [ObjectCleanupView], geometry: TriangleGeometry, options: Options,
        isStructure: (Int) -> Bool, isFurniture: (Int) -> Bool, removal: inout [Removal?], report: inout Report
    ) {
        let count = geometry.count
        var seen = [Float](repeating: 0, count: count)
        var personViews = [Float](repeating: 0, count: count)
        var personVotes = [Float](repeating: 0, count: count)
        var through = [Float](repeating: 0, count: count)
        ObjectCleanup.forEachView(views.count) { i in
            evidence(of: views[i], mesh: mesh, geometry: geometry, options: options)
        } consume: { _, evidence in
            if evidence.hasPeople { report.viewsWithPeopleChannel += 1 }
            if evidence.anyPerson { report.viewsWithPeople += 1 }
            if evidence.hasDepth { report.viewsWithDepth += 1 }
            for (k, t) in evidence.seen.enumerated() {
                seen[Int(t)] += 1
                if evidence.hasPeople {
                    personViews[Int(t)] += 1
                    personVotes[Int(t)] += evidence.person[k]
                }
            }
            for t in evidence.through { through[Int(t)] += 1 }
        }
        for t in 0..<count where geometry.area[t] > 0 {
            if options.removeTransient, through[t] >= Float(options.minTransientViews),
               through[t] >= options.transientShare * (through[t] + seen[t]) {
                // The structure stays whatever the LiDAR says (a pose that drifted sees through walls).
                if isStructure(t) {
                    report.protectedTriangles += 1
                    continue
                }
                removal[t] = .transient
                report.transientTriangles += 1
                report.transientArea += geometry.area[t]
                continue
            }
            let ratio = isFurniture(t) ? options.furniturePersonRatio : options.personRatio
            if options.removePeople, personViews[t] >= Float(options.minViews), personVotes[t] >= options.minPersonVotes,
               personVotes[t] >= ratio * personViews[t] {
                if isStructure(t) {
                    report.protectedTriangles += 1
                } else {
                    removal[t] = .person
                    report.personTriangles += 1
                    report.personArea += geometry.area[t]
                }
            }
        }
        // Unseen triangles next to what went follow their decided neighbours, layer by layer (not
        // into the structure, nor into what ARKit calls furniture).
        let unseen = (0..<count).map { seen[$0] + through[$0] < Float(options.minViews) }
        for _ in 0..<max(0, options.growLayers) {
            var changes: [Int] = []
            for t in 0..<count where removal[t] == nil && unseen[t] && !isStructure(t) && !isFurniture(t) {
                var gone = 0, stays = 0
                for n in geometry.neighbours(of: t) {
                    if removal[n] != nil { gone += 1 } else if !unseen[n] { stays += 1 }
                }
                if gone > 0, gone > stays { changes.append(t) }
            }
            guard !changes.isEmpty else { break }
            for t in changes {
                removal[t] = .grown
                report.grownTriangles += 1
            }
        }
        // A person is one large piece; a mask's false spots (with what followed them) are small.
        let pieces = geometry.components(where: removal.map { $0 != nil })
        var person = [Float](repeating: 0, count: pieces.count), seenThrough = [Bool](repeating: false, count: pieces.count)
        for t in 0..<count where pieces.label[t] >= 0 {
            let piece = Int(pieces.label[t])
            if removal[t] == .person { person[piece] += geometry.area[t] }
            if removal[t] == .transient { seenThrough[piece] = true }
        }
        for t in 0..<count where pieces.label[t] >= 0 {
            let piece = Int(pieces.label[t])
            guard !seenThrough[piece], person[piece] < options.minPersonPiece else { continue }
            switch removal[t] {
            case .person:
                report.personTriangles -= 1
                report.personArea -= geometry.area[t]
            case .grown: report.grownTriangles -= 1
            default: break
            }
            removal[t] = nil
            report.personSpeckleTriangles += 1
        }
    }

    static func evidence(of view: ObjectCleanupView, mesh: TriangleMesh, geometry: TriangleGeometry, options: Options) -> ViewEvidence {
        let mask = view.mask
        let intrinsics = view.intrinsics.scaled(toWidth: mask.width, height: mask.height)
        var result = ViewEvidence()
        let people = options.removePeople ? mask.people : nil
        result.hasPeople = people != nil
        result.anyPerson = people?.contains { $0 >= 128 } ?? false
        result.hasDepth = view.depth != nil
        let raster = MeshRasterizer.render(mesh, cameraToWorld: view.cameraToWorld, intrinsics: intrinsics)
        let worldToCamera = view.cameraToWorld.inverse
        let eye = view.cameraToWorld.translation
        let margin = options.borderMargin * Float(min(mask.width, mask.height))
        let highX = Float(mask.width - 1) - margin, highY = Float(mask.height - 1) - margin
        let depthWorldToCamera = view.depth.map { $0.cameraToWorld.inverse }
        for t in 0..<geometry.count where geometry.area[t] > 0 {
            let centre = geometry.centroid[t]
            let toCamera = eye - centre
            let distance = length(toCamera)
            guard distance > 1e-4 else { continue }
            let cosine = dot(geometry.normal[t], toCamera) / distance
            guard cosine >= options.minViewCosine, let projection = intrinsics.project(worldToCamera.apply(centre)) else { continue }
            let p = projection.pixel
            guard p.x >= margin, p.y >= margin, p.x <= highX, p.y <= highY else { continue }
            let tolerance = options.depthTolerance + 0.01 * projection.depth
            if let nearest = ObjectCleanup.nearestDepth(raster, around: nearestPixel(p), radius: options.occlusionMargin),
               projection.depth > nearest + tolerance { continue }
            if let depth = view.depth, let toDepth = depthWorldToCamera,
               let measured = depth.intrinsics.project(toDepth.apply(centre)) {
                let pixel = nearestPixel(measured.pixel)
                if depth.intrinsics.contains(pixel) {
                    let value = depth.depth[pixel.y * depth.width + pixel.x]
                    // Behind what the LiDAR saw: hidden by something the mesh does not have.
                    if value.isFinite, value > 0, measured.depth > value + tolerance + 0.02 * measured.depth { continue }
                    // In front of what the LiDAR saw, all around: it was not there.
                    if options.removeTransient, cosine >= options.minThroughCosine,
                       let nearest = confidentMinimum(depth, around: pixel),
                       nearest > measured.depth + options.freeSpaceTolerance + options.freeSpaceRelative * measured.depth {
                        result.through.append(Int32(t))
                        continue
                    }
                }
            }
            result.seen.append(Int32(t))
            if let people {
                result.person.append(ObjectCleanup.bilinear(p, width: mask.width, height: mask.height) { Float(people[$0]) / 255 })
            }
        }
        return result
    }

    /// The nearest of the 3 × 3 LiDAR pixels around `pixel`, nil unless all are measured with high
    /// confidence (no return, an edge or a low-confidence pixel is no evidence of free space).
    static func confidentMinimum(_ frame: DepthFrame, around pixel: SIMD2<Int>) -> Float? {
        guard pixel.x >= 1, pixel.y >= 1, pixel.x < frame.width - 1, pixel.y < frame.height - 1 else { return nil }
        var nearest = Float.infinity
        for y in (pixel.y - 1)...(pixel.y + 1) {
            for x in (pixel.x - 1)...(pixel.x + 1) {
                let index = y * frame.width + x
                let value = frame.depth[index]
                guard value.isFinite, value > 0, (frame.confidence?[index] ?? DepthFrame.Confidence.high) >= DepthFrame.Confidence.high
                else { return nil }
                nearest = min(nearest, value)
            }
        }
        return nearest
    }

    static func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) * 1e-18
    }
}

/// A mesh's positions welded (copies on UV seams are one vertex) and the triangles around each.
struct WeldedMesh: Sendable {
    /// Per mesh vertex: its welded id.
    let id: [Int32]
    /// Per welded id.
    let positions: [SIMD3<Float>]
    /// Per triangle, three welded ids.
    let corners: [Int32]
    /// Triangles around each welded vertex: `triangles[starts[v]..<starts[v + 1]]`.
    let starts: [Int32]
    let triangles: [Int32]

    init(_ mesh: TriangleMesh) {
        var ids: [SIMD3<UInt32>: Int32] = [:]
        ids.reserveCapacity(mesh.vertexCount)
        var positions: [SIMD3<Float>] = []
        id = mesh.positions.map { p -> Int32 in
            let key = SIMD3(p.x.bitPattern, p.y.bitPattern, p.z.bitPattern)
            if let existing = ids[key] { return existing }
            let new = Int32(positions.count)
            ids[key] = new
            positions.append(p)
            return new
        }
        self.positions = positions
        let welded = id
        corners = mesh.indices.map { welded[Int($0)] }
        var counts = [Int32](repeating: 0, count: positions.count + 1)
        for corner in corners { counts[Int(corner) + 1] += 1 }
        for v in 0..<positions.count { counts[v + 1] += counts[v] }
        starts = counts
        var fill = counts
        var triangles = [Int32](repeating: 0, count: corners.count)
        for (k, corner) in corners.enumerated() {
            triangles[Int(fill[Int(corner)])] = Int32(k / 3)
            fill[Int(corner)] += 1
        }
        self.triangles = triangles
    }

    var vertexCount: Int { positions.count }

    @inline(__always)
    func triangles(around v: Int) -> ArraySlice<Int32> {
        triangles[Int(starts[v])..<Int(starts[v + 1])]
    }
}
