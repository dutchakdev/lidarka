import Foundation
import MeshCore

/// Builds the surface of a smooth thing from its outlines, where photogrammetry had nothing to hold on to.
///
/// Photogrammetry finds a surface by its texture. A bottle or a cap of one colour has none, and the model
/// sinks in there: dents that no photo shows. The outline of the same thing is sharp in every photo, and
/// with the photos taken all round it the outlines say where the surface is.
///
/// 1. **Samples.** Every point of an outline is a ray that touches the thing. Where along the ray: at
///    the stretch that the other photos also have inside the thing. Places with texture come from
///    photogrammetry's model as they are; its plain places count only where no outline contradicts them,
///    and little. What is hollow so stays hollow: no outline shows the inside of a bowl.
/// 2. **Surface.** The smoothest one through the samples with their normals (a smoothed signed
///    distance on a grid, coarse to fine), kept inside every outline and closed at the bottom.
/// 3. **Mesh.** Marching cubes. The photos give it its texture afterwards (`TextureAtlas`).
///
/// It counts only when it fills the outlines clearly better than photogrammetry's model did
/// (`Report.isBetter`); a thing with texture all over never gets here.
public enum SilhouetteFit {
    /// The thing in one photo.
    public struct View: Sendable {
        /// From the camera to the mesh's space.
        public var cameraToModel: RigidTransform
        /// At the outline's resolution.
        public var intrinsics: CameraIntrinsics
        /// The thing's pixels, rows top first.
        public var inside: [Bool]
        /// The photo's brightness on the same grid.
        public var luma: [UInt8]

        /// nil unless both hold `intrinsics.width * intrinsics.height` values and the camera is one.
        public init?(cameraToModel: RigidTransform, intrinsics: CameraIntrinsics, inside: [Bool], luma: [UInt8]) {
            let count = intrinsics.width * intrinsics.height
            guard count > 0, inside.count == count, luma.count == count, cameraToModel.isUsable, intrinsics.isUsable else { return nil }
            self.cameraToModel = cameraToModel
            self.intrinsics = intrinsics
            self.inside = inside
            self.luma = luma
        }
    }

    public struct Report: Equatable, Sendable {
        /// The photos whose outline was used, by index.
        public var views: [Int] = []
        /// How well the model fills the outlines (intersection over union, the mean of the photos).
        public var before: Float = 0
        public var after: Float = 0
        /// The share of photogrammetry's surface without texture.
        public var plain: Float = 0

        public init(views: [Int] = [], before: Float = 0, after: Float = 0, plain: Float = 0) {
            self.views = views
            self.before = before
            self.after = after
            self.plain = plain
        }

        public var isBetter: Bool { after > before + 0.015 }
    }

    public struct Options: Sendable {
        /// The grid's cells along the thing's longest side.
        public var resolution: Int
        public var targetTriangles: Int
        /// The thing stands on y = 0: the surface is closed there.
        public var isStanding: Bool

        public init(resolution: Int = 112, targetTriangles: Int = 40_000, isStanding: Bool = true) {
            self.resolution = resolution
            self.targetTriangles = targetTriangles
            self.isStanding = isStanding
        }
    }

    static let minViews = 8
    /// A model with less plain surface than this keeps what photogrammetry made of it.
    static let minPlain: Float = 0.15

    /// The surface without texture, or nil when photogrammetry's model is the better one. `mesh` stands
    /// upright on y = 0.
    public static func fit(
        _ mesh: TriangleMesh, to views: [View], options: Options = Options(), isCancelled: () -> Bool = { false }
    ) -> (mesh: TriangleMesh, report: Report)? {
        guard let bounds = mesh.bounds, mesh.triangleCount > 0 else { return nil }
        let size = max(bounds.size.x, bounds.size.y, bounds.size.z)
        guard size > 0, size.isFinite, views.count >= minViews, options.resolution >= 8, !isCancelled() else { return nil }
        let before = views.map { Self.agreement(of: mesh, with: $0) }
        // Even a perfect surface wouldn't be clearly better.
        guard mean(before) < 0.97 else { return nil }
        var surface = Surface(mesh)
        surface.measureTexture(in: views, size: size)
        let plain = mean(surface.plainness)
        guard plain >= minPlain, !isCancelled() else { return nil }

        var used = Array(views.indices)
        guard var fitted = solid(surface, to: views, bounds: bounds, size: size, options: options, isCancelled: isCancelled) else { return nil }
        var after = views.map { Self.agreement(of: fitted, with: $0) }
        // Once more without the photos that stand out: an outline with something small stuck to it.
        let misses = after.map { 1 - $0 }.sorted()
        let limit = max(0.04, 1.8 * misses[misses.count / 2])
        let good = used.filter { 1 - after[$0] <= limit }
        if good.count < used.count, good.count >= minViews,
           let again = solid(surface, to: good.map { views[$0] }, bounds: bounds, size: size, options: options, isCancelled: isCancelled) {
            fitted = again
            used = good
            after = views.map { Self.agreement(of: again, with: $0) }
        }
        let report = Report(views: used, before: mean(used.map { before[$0] }), after: mean(used.map { after[$0] }), plain: plain)
        return report.isBetter && !isCancelled() ? (fitted, report) : nil
    }

    /// The surface through the outlines and photogrammetry's own points.
    private static func solid(
        _ surface: Surface, to views: [View], bounds: BoundingBox, size: Float, options: Options, isCancelled: () -> Bool
    ) -> TriangleMesh? {
        let outlines = views.flatMap { isCancelled() ? [] : touches($0, among: views, bounds: bounds, size: size) }
        guard outlines.count >= 200, !isCancelled() else { return nil }
        var samples = outlines + surface.samples(besides: outlines, size: size)
        var low = bounds.min, high = bounds.max
        for touch in outlines {
            low = SIMD3(min(low.x, touch.position.x), min(low.y, touch.position.y), min(low.z, touch.position.z))
            high = SIMD3(max(high.x, touch.position.x), max(high.y, touch.position.y), max(high.z, touch.position.z))
        }
        if options.isStanding { low.y = 0 }
        let step = size / Float(options.resolution)
        if options.isStanding { samples += foot(low: low, high: high, step: step, views: views) }
        guard let field = SmoothField.solve(
            samples, low: low - SIMD3(repeating: 4 * step), high: high + SIMD3(repeating: 4 * step), step: step,
            isAllowed: { point in (!options.isStanding || point.y > 0) && isInside(point, views, share: 0.85) },
            isCancelled: isCancelled),
            let mesh = field.mesh(), mesh.triangleCount > 100, !isCancelled()
        else { return nil }
        return MeshSimplifier.simplify(largestPiece(of: mesh), targetTriangles: options.targetTriangles).mesh.withComputedNormals()
    }

    private static func mean(_ values: [Float]) -> Float {
        values.isEmpty ? 0 : values.reduce(0, +) / Float(values.count)
    }

    /// Intersection over union of the model's picture and the thing's.
    static func agreement(of mesh: TriangleMesh, with view: View) -> Float {
        let raster = MeshRasterizer.render(mesh, cameraToWorld: view.cameraToModel, intrinsics: view.intrinsics, near: 0.001)
        var both = 0, either = 0
        for index in raster.triangle.indices {
            let isModel = raster.triangle[index] >= 0, isThing = view.inside[index]
            if isModel && isThing { both += 1 }
            if isModel || isThing { either += 1 }
        }
        return either > 0 ? Float(both) / Float(either) : 0
    }

    /// The photo as a source of texture for a fitted surface: a place that lies outside the outline in it, or
    /// behind another one, isn't coloured from it. `photo` is the camera at the photo's own resolution.
    public static func keyframe(_ view: View, of mesh: TriangleMesh, photo: CameraIntrinsics) -> TextureKeyframe {
        // Half the outline's resolution is enough to tell what hides what, and a quarter of the memory.
        let width = max(1, view.intrinsics.width / 2), height = max(1, view.intrinsics.height / 2)
        let small = view.intrinsics.scaled(toWidth: width, height: height)
        let raster = MeshRasterizer.render(mesh, cameraToWorld: view.cameraToModel, intrinsics: small, near: 0.001)
        var depth = raster.depth
        func isInside(_ x: Int, _ y: Int) -> Bool {
            let x = 2 * x, y = 2 * y, row = view.intrinsics.width
            return x >= 0 && y >= 0 && x + 1 < row && y + 1 < view.intrinsics.height
                && view.inside[y * row + x] && view.inside[y * row + x + 1] && view.inside[(y + 1) * row + x] && view.inside[(y + 1) * row + x + 1]
        }
        // A pixel in from the outline: its edge already mixes with what is behind.
        for y in 0..<height {
            for x in 0..<width where !(isInside(x, y) && isInside(x - 1, y) && isInside(x + 1, y) && isInside(x, y - 1) && isInside(x, y + 1)) {
                depth[y * width + x] = 0.0001
            }
        }
        return TextureKeyframe(
            intrinsics: photo, cameraToWorld: view.cameraToModel,
            depth: DepthFrame(intrinsics: small, cameraToWorld: view.cameraToModel, depth: depth))
    }

    /// The atlas for a thing `size` across: tight about what hides what, for the default is made for rooms, and
    /// with as few seams through its sides as can be.
    public static func textureOptions(size: Float) -> TextureAtlas.Options {
        TextureAtlas.Options(atlasSize: 4096, occlusionTolerance: 0.01 * size, seamCost: 0.1 * size)
    }

    // MARK: - Samples

    /// A point of the surface with the way out.
    struct Sample {
        var position: SIMD3<Float>
        var normal: SIMD3<Float>
        var weight: Float
        /// What the normal weighs.
        var slope: Float
    }

    /// Whether so large a share of the photos that see a point have it inside the thing.
    static func isInside(_ point: SIMD3<Float>, _ views: [View], share: Float) -> Bool {
        var seen = 0, inside = 0
        for view in views {
            guard let has = view.has(point) else { continue }
            seen += 1
            if has { inside += 1 }
        }
        return seen > 0 && Float(inside) >= share * Float(seen)
    }

    /// The points where the rays of a photo's outline touch the thing.
    static func touches(_ view: View, among views: [View], bounds: BoundingBox, size: Float) -> [Sample] {
        let width = view.intrinsics.width, height = view.intrinsics.height, camera = view.intrinsics
        let others = views.filter { $0.cameraToModel != view.cameraToModel }
        let toCamera = view.cameraToModel.inverse
        let middle = -toCamera.apply(bounds.center).z
        let half = 0.75 * length(bounds.size)
        // From inside the thing there is no outline to see.
        guard middle > 0.05 * size else { return [] }
        let near = max(0.2 * middle, middle - half), far = middle + half
        let step = size / 160
        func isThing(_ x: Int, _ y: Int) -> Bool { x >= 0 && y >= 0 && x < width && y < height && view.inside[y * width + x] }
        var touches: [Sample] = []
        // As dense as the grid needs, whatever the photo's resolution.
        let stride = max(1, Int(size / 160 / middle * camera.fx))
        let steps = Int((far - near) / step) + 1
        var count = 0
        for y in 3..<max(3, height - 3) {
            for x in 3..<max(3, width - 3) where isThing(x, y) {
                guard !isThing(x - 1, y) || !isThing(x + 1, y) || !isThing(x, y - 1) || !isThing(x, y + 1) else { continue }
                count += 1
                guard count % stride == 0 else { continue }
                // Which way is out, from the pixels around.
                var out = SIMD2<Float>.zero
                for j in -3...3 { for i in -3...3 where !isThing(x + i, y + j) { out += SIMD2(Float(i), Float(j)) } }
                let steep = (out * out).sum().squareRoot()
                // Around a speck or a thread the way out is anybody's guess.
                guard steep > 8 else { continue }
                out /= steep
                let at = SIMD2(Float(x), Float(y)) + out * 0.5
                // Just inside, so that the neighbours' own rounding doesn't put it out.
                let probe = at - out * 1.5
                // The longest stretch of the ray the other photos have inside the thing.
                var best = (from: Float(0), to: Float(0)), from: Float?
                for index in 0...(steps + 1) {
                    let depth = near + Float(index) * step
                    let isIn = index <= steps
                        && isInside(view.cameraToModel.apply(camera.unproject(u: probe.x, v: probe.y, depth: depth)), others, share: 0.9)
                    if isIn {
                        if from == nil { from = depth }
                    } else if let start = from {
                        if depth - start > best.to - best.from { best = (start, depth) }
                        from = nil
                    }
                }
                let run = best.to - best.from
                guard run > 0 else { continue }
                // A long stretch says little about where on it the ray touches.
                let vagueness = run / (0.04 * size)
                let weight = 1 / (1 + vagueness * vagueness)
                guard weight > 0.05 else { continue }
                // The plane through the camera and the outline.
                let toward = -(out.x * at.x + out.y * at.y)
                let plane = SIMD3(camera.fx * out.x, camera.fy * out.y, out.x * camera.cx + out.y * camera.cy + toward)
                let normal = normalized(SIMD3(plane.x, -plane.y, -plane.z))
                let position = view.cameraToModel.apply(camera.unproject(u: at.x, v: at.y, depth: (best.from + best.to) / 2))
                // At an edge every photo has another way out, and the mean of them would round the sides next to it.
                touches.append(Sample(position: position, normal: view.cameraToModel.rotate(normal), weight: weight, slope: 0.2 * weight))
            }
        }
        // The line where the thing meets the table isn't its outline: shadows blur it, and the foot is closed anyway.
        return touches.filter { $0.position.y > bounds.min.y + 0.02 * size }
    }

    /// The bottom of a standing thing, no photo sees it: flat, where the outlines leave room just above it.
    static func foot(low: SIMD3<Float>, high: SIMD3<Float>, step: Float, views: [View]) -> [Sample] {
        var samples: [Sample] = []
        var x = low.x
        while x <= high.x {
            var z = low.z
            while z <= high.z {
                if isInside(SIMD3(x, 2 * step, z), views, share: 0.85) {
                    samples.append(Sample(position: SIMD3(x, 0, z), normal: SIMD3(0, -1, 0), weight: 0.5, slope: 0.5))
                }
                z += step
            }
            x += step
        }
        return samples
    }

    static func largestPiece(of mesh: TriangleMesh) -> TriangleMesh {
        var parent = Array(0..<mesh.vertexCount)
        func root(_ i: Int) -> Int {
            var i = i
            while parent[i] != i {
                parent[i] = parent[parent[i]]
                i = parent[i]
            }
            return i
        }
        for t in 0..<mesh.triangleCount {
            let a = root(Int(mesh.indices[3 * t]))
            for k in 1...2 { parent[root(Int(mesh.indices[3 * t + k]))] = a }
        }
        var sizes: [Int: Int] = [:]
        for t in 0..<mesh.triangleCount { sizes[root(Int(mesh.indices[3 * t])), default: 0] += 1 }
        guard sizes.count > 1, let largest = sizes.max(by: { ($0.value, $1.key) < ($1.value, $0.key) })?.key else { return mesh }
        var indices: [UInt32] = []
        for t in 0..<mesh.triangleCount where root(Int(mesh.indices[3 * t])) == largest { indices += mesh.indices[(3 * t)..<(3 * t + 3)] }
        var renumbered = [UInt32](repeating: .max, count: mesh.vertexCount), positions: [SIMD3<Float>] = []
        for i in indices.indices {
            let old = Int(indices[i])
            if renumbered[old] == .max {
                renumbered[old] = UInt32(positions.count)
                positions.append(mesh.positions[old])
            }
            indices[i] = renumbered[old]
        }
        return (try? TriangleMesh(positions: positions, indices: indices)) ?? mesh
    }

    // MARK: - Photogrammetry's surface

    /// The mesh as nodes: the points that share a place (a seam of the texture) are one.
    struct Surface {
        private let mesh: TriangleMesh
        private let positions: [SIMD3<Float>]
        private let normals: [SIMD3<Float>]
        /// Neighbours of node i: `neighbours[offsets[i]..<offsets[i + 1]]`.
        private let offsets: [Int32]
        private let neighbours: [Int32]
        /// 0 textured … 1 plain.
        private(set) var plainness: [Float]

        init(_ mesh: TriangleMesh) {
            self.mesh = mesh
            var index: [SIMD3<Float>: Int32] = [:]
            index.reserveCapacity(mesh.vertexCount)
            var positions: [SIMD3<Float>] = []
            let nodeOf = mesh.positions.map { position in
                if let known = index[position] { return known }
                let new = Int32(positions.count)
                index[position] = new
                positions.append(position)
                return new
            }
            var normals = [SIMD3<Float>](repeating: .zero, count: positions.count)
            var edges = Set<UInt64>()
            for t in 0..<mesh.triangleCount {
                let a = Int(nodeOf[Int(mesh.indices[3 * t])]), b = Int(nodeOf[Int(mesh.indices[3 * t + 1])])
                let c = Int(nodeOf[Int(mesh.indices[3 * t + 2])])
                let normal = cross(positions[b] - positions[a], positions[c] - positions[a])
                for (from, to) in [(a, b), (b, c), (c, a)] where from != to {
                    normals[from] += normal
                    edges.insert(UInt64(min(from, to)) << 32 | UInt64(max(from, to)))
                }
            }
            var offsets = [Int32](repeating: 0, count: positions.count + 1)
            for edge in edges {
                offsets[Int(edge >> 32) + 1] += 1
                offsets[Int(edge & 0xFFFF_FFFF) + 1] += 1
            }
            for i in 1..<offsets.count { offsets[i] += offsets[i - 1] }
            var next = offsets
            var neighbours = [Int32](repeating: 0, count: Int(offsets.last ?? 0))
            for edge in edges {
                let a = Int(edge >> 32), b = Int(edge & 0xFFFF_FFFF)
                neighbours[Int(next[a])] = Int32(b)
                next[a] += 1
                neighbours[Int(next[b])] = Int32(a)
                next[b] += 1
            }
            self.positions = positions
            self.normals = normals.map(normalized)
            self.offsets = offsets
            self.neighbours = neighbours
            plainness = [Float](repeating: 1, count: positions.count)
        }

        /// Its points as samples: textured ones in full, plain ones a little, those under an outline not at all.
        func samples(besides outlines: [Sample], size: Float) -> [Sample] {
            let isSunk = sunk(under: outlines, size: size)
            return positions.indices.compactMap { node in
                guard normals[node] != .zero, !isSunk[node] else { return nil }
                let texture = 1 - plainness[node], weight = 0.03 + texture * texture
                return Sample(position: positions[node], normal: normals[node], weight: weight, slope: weight)
            }
        }

        /// The places an outline proves wrong: it passes above them. With them goes the plain surface
        /// around, for a dent is deepest where no outline reaches: all of it that looks the same way as the
        /// outline and lies below it. On the sides only: what opens upwards is a bowl, and stays one.
        private func sunk(under outlines: [Sample], size: Float) -> [Bool] {
            let reach = 0.14 * size, cell = reach
            func key(_ p: SIMD3<Float>) -> SIMD3<Int32> {
                SIMD3(Int32((p.x / cell).rounded(.down)), Int32((p.y / cell).rounded(.down)), Int32((p.z / cell).rounded(.down)))
            }
            var near: [SIMD3<Int32>: [Sample]] = [:]
            for sample in outlines { near[key(sample.position), default: []].append(sample) }
            func witness(of node: Int) -> Sample? {
                let place = positions[node], normal = normals[node], home = key(place)
                // Text on a slightly wrong place is still the better witness.
                let depth = (plainness[node] > 0.5 ? 0.008 : 0.025) * size
                for z in -1...1 as ClosedRange<Int32> {
                    for y in -1...1 as ClosedRange<Int32> {
                        for x in -1...1 as ClosedRange<Int32> {
                            for sample in near[home &+ SIMD3(x, y, z)] ?? [] where dot(sample.normal, normal) > 0.3 && sample.weight > 0.15 {
                                let away = sample.position - place
                                let above = dot(away, normal), distance = length(away)
                                // Above it by both normals: next to an edge or on a round side only one says so.
                                if above > depth, above > 0.5 * distance, distance < reach, dot(away, sample.normal) > depth { return sample }
                            }
                        }
                    }
                }
                return nil
            }
            var witnesses = positions.indices.map { normals[$0] == .zero ? nil : witness(of: $0) }
            var isSunk = witnesses.map { $0 != nil }
            var dent = isSunk.indices.filter { isSunk[$0] }, step = 0
            while step < dent.count {
                let node = dent[step]
                step += 1
                guard let sample = witnesses[node], abs(sample.normal.y) < 0.5 else { continue }
                for other in around(node) where !isSunk[other] && plainness[other] > 0.5 {
                    guard dot(normals[other], sample.normal) > 0.5, dot(sample.position - positions[other], sample.normal) > 0.008 * size
                    else { continue }
                    isSunk[other] = true
                    witnesses[other] = sample
                    dent.append(other)
                }
            }
            var left = isSunk.map { $0 ? 0.1 * size : -1 }
            var queue = isSunk.indices.filter { isSunk[$0] }, next = 0
            while next < queue.count {
                let node = queue[next]
                next += 1
                for other in around(node) {
                    let rest = left[node] - length(positions[other] - positions[node])
                    guard rest > 0, rest > left[other] + 0.002 * size, plainness[other] > 0.5 else { continue }
                    left[other] = rest
                    isSunk[other] = true
                    queue.append(other)
                }
            }
            for patch in patches(besides: isSunk) where isAtTheBottom(patch, of: isSunk, size: size) {
                for node in patch { isSunk[node] = true }
            }
            return isSunk
        }

        /// The connected pieces of the surface that isn't sunk.
        private func patches(besides isSunk: [Bool]) -> [[Int]] {
            var isTaken = isSunk, patches: [[Int]] = []
            for start in positions.indices where !isTaken[start] {
                var patch = [start], next = 0
                isTaken[start] = true
                while next < patch.count {
                    for other in around(patch[next]) where !isTaken[other] {
                        isTaken[other] = true
                        patch.append(other)
                    }
                    next += 1
                }
                patches.append(patch)
            }
            return patches
        }

        /// A glint at the bottom of a dent passes for texture, but it has sunk with the rest: the sunk surface
        /// around is higher. A label is the other way round: it stays in place, and what is around it sinks.
        private func isAtTheBottom(_ patch: [Int], of isSunk: [Bool], size: Float) -> Bool {
            let normal = patch.reduce(SIMD3<Float>.zero) { $0 + normals[$1] } / Float(patch.count)
            // More than one side of the thing isn't a patch, and what looks up may be the floor of a bowl.
            guard length(normal) > 0.7, abs(normal.y) < 0.5 * length(normal) else { return false }
            var ring = Set(patch.flatMap { around($0).filter { isSunk[$0] } })
            var edge = ring
            for _ in 0..<4 {
                edge = Set(edge.flatMap { around($0).filter { isSunk[$0] && !ring.contains($0) } })
                ring.formUnion(edge)
            }
            guard !ring.isEmpty else { return false }
            func height(_ nodes: some Collection<Int>) -> Float {
                dot(nodes.reduce(SIMD3<Float>.zero) { $0 + positions[$1] } / Float(nodes.count), normalized(normal))
            }
            return height(ring) > height(patch) + 0.002 * size
        }

        private func around(_ node: Int) -> some Sequence<Int> {
            neighbours[Int(offsets[node])..<Int(offsets[node + 1])].lazy.map(Int.init)
        }

        /// How much there is to see at every node, in the photos that see it best.
        mutating func measureTexture(in views: [SilhouetteFit.View], size: Float) {
            var contrasts = [[(facing: Float, contrast: Float)]](repeating: [], count: positions.count)
            for view in views {
                let raster = MeshRasterizer.render(mesh, cameraToWorld: view.cameraToModel, intrinsics: view.intrinsics, near: 0.001)
                let toCamera = view.cameraToModel.inverse
                for node in positions.indices {
                    guard let (pixel, depth) = view.intrinsics.project(toCamera.apply(positions[node])) else { continue }
                    let center = nearestPixel(pixel)
                    guard let nearest = raster.depth(at: center), depth < nearest + 0.02 * size else { continue }
                    let facing = dot(normals[node], normalized(view.cameraToModel.translation - positions[node]))
                    guard facing > 0.35 else { continue }
                    // A patch a thirtieth of the thing across.
                    let radius = max(2, Int((size / 60 / depth * view.intrinsics.fx).rounded()))
                    guard let contrast = Self.contrast(view, at: center, radius: radius) else { continue }
                    contrasts[node].append((facing, contrast))
                }
            }
            for node in positions.indices {
                let best = contrasts[node].sorted { $0.facing > $1.facing }.prefix(5).map(\.contrast).sorted()
                // Seen by no photo from the front: as good as plain.
                guard !best.isEmpty else { continue }
                plainness[node] = 1 - min(1, max(0, (best[best.count / 2] - 2.5) / 3.5))
            }
            // Text has plain gaps between its lines: a place is as textured as its surroundings.
            for _ in 0..<3 {
                let old = plainness
                for node in positions.indices {
                    let range = Int(offsets[node])..<Int(offsets[node + 1])
                    guard !range.isEmpty else { continue }
                    let around = neighbours[range].reduce(Float(0)) { $0 + old[Int($1)] } / Float(range.count)
                    plainness[node] = min(old[node], around) * 0.5 + around * 0.5
                }
            }
        }

        /// How the brightness varies in a patch, without its slope (light falling off): grey levels.
        private static func contrast(_ view: SilhouetteFit.View, at center: SIMD2<Int>, radius: Int) -> Float? {
            let width = view.intrinsics.width, height = view.intrinsics.height
            guard center.x >= radius, center.y >= radius, center.x + radius < width, center.y + radius < height else { return nil }
            var sum: Float = 0, squares: Float = 0, alongX: Float = 0, alongY: Float = 0, spread: Float = 0, count: Float = 0
            for y in -radius...radius {
                for x in -radius...radius {
                    let index = (center.y + y) * width + center.x + x
                    // The background isn't the thing's texture.
                    guard view.inside[index] else { return nil }
                    let value = Float(view.luma[index])
                    sum += value
                    squares += value * value
                    alongX += Float(x) * value
                    alongY += Float(y) * value
                    spread += Float(x * x)
                    count += 1
                }
            }
            let variance = squares / count - sum * sum / (count * count) - (alongX * alongX + alongY * alongY) / (spread * count)
            return max(0, variance).squareRoot()
        }
    }
}

extension SilhouetteFit.View {
    /// Whether a point of the model's space is inside the thing in this photo; nil when it is out of the picture.
    @inline(__always)
    func has(_ point: SIMD3<Float>) -> Bool? {
        // The inverse of a rigid transform, without building it for every point.
        let offset = point - cameraToModel.translation
        let columns = cameraToModel.columns
        guard let projected = intrinsics.project(SIMD3(dot(columns.0, offset), dot(columns.1, offset), dot(columns.2, offset))) else { return nil }
        let pixel = nearestPixel(projected.pixel)
        guard intrinsics.contains(pixel) else { return nil }
        return inside[pixel.y * intrinsics.width + pixel.x]
    }
}
