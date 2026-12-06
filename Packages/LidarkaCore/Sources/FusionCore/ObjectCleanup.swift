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

/// «Лише об'єкт» (spike S-AI-2): keeps the object of a Quick LiDAR scan and drops the table, the
/// room, people and floaters, from 2D masks of the keyframes.
///
/// 1. **Visibility.** Every keyframe renders the mesh into a z-buffer at the mask's resolution. A
///    triangle is seen there when its centre faces the camera, falls inside the picture (away from the
///    edges) and is no farther than the nearest z-buffer depth around it (`occlusionMargin` pixels) and
///    the LiDAR frame, if given, plus a tolerance.
/// 2. **Target.** The object's instance in each keyframe: under the focus point (or the nearest
///    instance to it) for `.automatic`, the instance most of the tapped triangles fall in for `.point`.
///    Pixels that are a person are not the object unless the object itself is one.
/// 3. **Votes.** A seen triangle votes with the mask (bilinear, so edges count half). It goes when
///    fewer than `keepRatio` of its votes say «object» and stays when they do and add up to
///    `minObjectVotes`; the rest (seen too little) take, layer by layer, the side most of their
///    neighbours took.
/// 4. **Support plane.** The lowest horizontal patch of what stays (the table around the object's
///    base, world +Y up): its pieces that touch what was dropped (or the mesh's border) go; a patch
///    enclosed by the object (the inside bottom of a bowl) stays.
/// 5. **Pieces.** Only the piece at the target and pieces not much smaller than it stay; small
///    dropped patches enclosed by the object come back.
public enum ObjectCleanup {
    public enum Target: Equatable, Sendable {
        /// The instance at the focus point in each keyframe: the «Обмежити» box's centre, else where
        /// the keyframes look (`focus(of:)`); nil computes the latter.
        case automatic(focus: SIMD3<Float>?)
        /// The instance under a point on the model (a tap).
        case point(SIMD3<Float>)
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
        /// Kept pieces with less area than this share of the object's piece are dropped.
        public var minPieceShare: Float
        /// Dropped patches enclosed by kept triangles come back up to this share of the kept area.
        public var maxHoleShare: Float

        public init(
            keepRatio: Float = 0.5, minObjectVotes: Float = 1.5, minViews: Int = 2, minViewCosine: Float = 0.1,
            depthTolerance: Float = 0.006, occlusionMargin: Int = 2, borderMargin: Float = 0.02, focusSearchRadius: Float = 0.15, seedRadius: Float = 0.015,
            removePeople: Bool = true, removeSupportPlane: Bool = true, supportTolerance: Float = 0.006,
            supportMaxTilt: Float = 25 * .pi / 180, minPieceShare: Float = 0.1,
            maxHoleShare: Float = 0.03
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
            self.maxHoleShare = maxHoleShare
        }
    }

    /// What happened, for the lab and the spike's numbers.
    public struct Report: Equatable, Sendable {
        public var triangles = 0
        /// Keyframes that voted, and those without the target (not found, out of the picture).
        public var viewsUsed = 0
        public var viewsSkipped = 0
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
        public var holesFilled = 0
        public var holesFilledTriangles = 0
        public var keptTriangles = 0
        /// Square metres.
        public var keptArea: Float = 0
        public var removedArea: Float = 0
        /// Seconds: visibility and votes, then the rest.
        public var votingSeconds: Double = 0
        public var totalSeconds: Double = 0

        public init() {}
    }

    public struct Result: Sendable {
        /// The kept triangles, unused vertices dropped; attributes and material as in the input.
        public var mesh: TriangleMesh
        /// Per input triangle.
        public var keep: [Bool]
        /// Per input triangle: the share of «object» votes, or −1 when it was seen in fewer than `minViews` keyframes.
        public var ratio: [Float]
        public var report: Report
    }

    public static func clean(
        _ mesh: TriangleMesh, views: [ObjectCleanupView], target: Target = .automatic(focus: nil), options: Options = Options()
    ) -> Result {
        let started = Date()
        var report = Report()
        let count = mesh.triangleCount
        report.triangles = count
        let geometry = TriangleGeometry(mesh)

        // 1–3. Votes.
        let resolved: Target
        if case .automatic(nil) = target {
            resolved = .automatic(focus: focus(of: views.map(\.cameraToWorld)) ?? centreHit(of: views, mesh: mesh))
        } else {
            resolved = target
        }
        var seen = [Float](repeating: 0, count: count)
        var inside = [Float](repeating: 0, count: count)
        var seed = [Bool](repeating: false, count: count)
        if case .point(let point) = resolved {
            seed = seedTriangles(near: point, geometry: geometry, radius: options.seedRadius)
        }
        let batch = max(1, ProcessInfo.processInfo.activeProcessorCount)
        var outcomes = [ViewVotes?](repeating: nil, count: batch)
        for start in stride(from: 0, to: views.count, by: batch) {
            let end = min(views.count, start + batch)
            outcomes.withUnsafeMutableBufferPointer { buffer in
                let slots = SharedSlots(buffer)
                let seedFlags = seed
                DispatchQueue.concurrentPerform(iterations: end - start) { i in
                    slots[i] = votes(of: views[start + i], mesh: mesh, geometry: geometry, target: resolved, seed: seedFlags, options: options)
                }
            }
            for slot in 0..<(end - start) {
                guard let outcome = outcomes[slot] else { continue }
                if outcome.skipped {
                    report.viewsSkipped += 1
                    continue
                }
                report.viewsUsed += 1
                if outcome.personTarget { report.personViews += 1 }
                for (triangle, value) in zip(outcome.triangles, outcome.values) {
                    seen[Int(triangle)] += 1
                    inside[Int(triangle)] += value
                }
                outcomes[slot] = nil
            }
        }
        report.votingSeconds = Date().timeIntervalSince(started)

        // Decisions: keep, drop, or unknown (fewer than minViews).
        var ratio = [Float](repeating: -1, count: count)
        var state = [Int8](repeating: 0, count: count)  // 1 keep, −1 drop, 0 unknown
        for t in 0..<count where seen[t] >= Float(options.minViews) && geometry.area[t] > 0 {
            ratio[t] = inside[t] / seen[t]
            report.seenTriangles += 1
            if ratio[t] < options.keepRatio {
                state[t] = -1
            } else if inside[t] >= options.minObjectVotes {
                state[t] = 1
                report.keptByVotes += 1
            }
            // Enough of the votes but too few of them: the neighbours decide.
        }

        // Unseen triangles follow their neighbours, layer by layer.
        while true {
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

        // 4. The support plane.
        if options.removeSupportPlane, let support = supportPlane(keep: keep, geometry: geometry, options: options) {
            report.supportHeight = support.height
            for t in support.triangles {
                keep[t] = false
            }
            report.supportRemoved = support.triangles.count
        }

        // 5. Pieces, then holes.
        var anchors = seed
        if case .automatic(let focus?) = resolved, let nearest = nearestTriangle(to: focus, among: keep, geometry: geometry) {
            anchors[nearest] = true
        }
        let objectPiece = targetPiece(keep: keep, seed: anchors, geometry: geometry)
        let pieces = geometry.components(where: keep)
        var pieceArea = [Float](repeating: 0, count: pieces.count)
        for t in 0..<count where pieces.label[t] >= 0 { pieceArea[Int(pieces.label[t])] += geometry.area[t] }
        let objectArea = objectPiece.map { pieceArea[Int(pieces.label[$0])] } ?? (pieceArea.max() ?? 0)
        for piece in 0..<pieces.count where pieceArea[piece] < objectArea * options.minPieceShare {
            report.piecesRemoved += 1
        }
        for t in 0..<count where keep[t] && pieceArea[Int(pieces.label[t])] < objectArea * options.minPieceShare {
            keep[t] = false
            report.piecesRemovedTriangles += 1
        }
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
        let kept = (try? TriangleMesh(
            positions: mesh.positions, indices: indices, normals: mesh.normals, uvs: mesh.uvs, material: mesh.material
        ))?.compacted() ?? mesh
        report.totalSeconds = Date().timeIntervalSince(started)
        return Result(mesh: kept, keep: keep, ratio: ratio, report: report)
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

    // MARK: - One view

    /// A view's votes: the triangles it sees and how much of each is the object (0…1).
    struct ViewVotes {
        var skipped = false
        var personTarget = false
        var triangles: [Int32] = []
        var values: [Float] = []
    }

    static func votes(
        of view: ObjectCleanupView, mesh: TriangleMesh, geometry: TriangleGeometry, target: Target, seed: [Bool], options: Options
    ) -> ViewVotes {
        let mask = view.mask
        let intrinsics = view.intrinsics.scaled(toWidth: mask.width, height: mask.height)
        let raster = MeshRasterizer.render(mesh, cameraToWorld: view.cameraToWorld, intrinsics: intrinsics)
        let worldToCamera = view.cameraToWorld.inverse
        let eye = view.cameraToWorld.translation
        let margin = options.borderMargin * Float(min(mask.width, mask.height))
        let highX = Float(mask.width - 1) - margin, highY = Float(mask.height - 1) - margin
        let depthWorldToCamera = view.depth.map { $0.cameraToWorld.inverse }

        // Seen triangles and where their centres fall.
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

        // The target's label here.
        var label: UInt8 = 0
        switch target {
        case .automatic(let focus):
            guard let focus, let projection = intrinsics.project(worldToCamera.apply(focus)) else { return ViewVotes(skipped: true) }
            label = nearestLabel(in: mask, to: projection.pixel, radius: options.focusSearchRadius * Float(mask.width + mask.height) * 0.7071)
        case .point:
            var tally: [UInt8: Int] = [:]
            for (t, p) in zip(triangles, pixels) where seed[Int(t)] {
                let value = mask.label(at: nearestPixel(p))
                if value != 0 { tally[value, default: 0] += 1 }
            }
            label = tally.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key ?? 0
        }
        guard label != 0 else { return ViewVotes(skipped: true) }

        // Object pixels: the label, minus people unless the label is mostly a person.
        var people = options.removePeople ? mask.people : nil
        var personTarget = false
        if let channel = people {
            var area = 0, personArea = 0
            for i in 0..<mask.instances.count where mask.instances[i] == label {
                area += 1
                if channel[i] >= 128 { personArea += 1 }
            }
            if personArea * 2 > area {
                personTarget = true
                people = nil
            }
        }
        @inline(__always) func objectness(_ x: Int, _ y: Int) -> Float {
            let x = min(max(x, 0), mask.width - 1), y = min(max(y, 0), mask.height - 1)
            let index = y * mask.width + x
            guard mask.instances[index] == label else { return 0 }
            if let people, people[index] >= 128 { return 0 }
            return 1
        }
        var values = [Float](repeating: 0, count: triangles.count)
        for (i, p) in pixels.enumerated() {
            let x0 = p.x.rounded(.down), y0 = p.y.rounded(.down)
            let fx = p.x - x0, fy = p.y - y0
            let ix = Int(x0), iy = Int(y0)
            let top = objectness(ix, iy) * (1 - fx) + objectness(ix + 1, iy) * fx
            let bottom = objectness(ix, iy + 1) * (1 - fx) + objectness(ix + 1, iy + 1) * fx
            values[i] = top * (1 - fy) + bottom * fy
        }
        return ViewVotes(skipped: false, personTarget: personTarget, triangles: triangles, values: values)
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

        // Patches of the plane; those touching the outside (what was dropped, holes aside, or the
        // border) are the support.
        let onPlane = (0..<geometry.count).map { t in
            keep[t] && geometry.normal[t].y >= minUp && abs(geometry.centroid[t].y - height) <= options.supportTolerance
        }
        let patches = geometry.components(where: onPlane)
        guard patches.count > 0 else { return nil }
        let holes = enclosedHoles(keep: keep, geometry: geometry, maxShare: options.maxHoleShare).member
        var outside = [Bool](repeating: false, count: patches.count)
        for t in 0..<geometry.count where patches.label[t] >= 0 {
            let patch = Int(patches.label[t])
            guard !outside[patch] else { continue }
            if geometry.onBorder[t] || geometry.neighbours(of: t).contains(where: { !keep[$0] && !holes[$0] }) {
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
