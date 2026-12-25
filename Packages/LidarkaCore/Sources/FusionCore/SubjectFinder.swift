import Foundation
import MeshCore

/// Finds the thing a set of photos was taken of: where it stands and the box it fits in, so the
/// reconstruction builds the thing alone and spends all of its triangles and texture on it.
///
/// Photogrammetry's own masking gives up on a small thing on a full table and models the table. The
/// photos say more: the person walked round the thing, so the cameras' axes meet in it, and Vision cuts
/// it out of every picture.
///
/// 1. **Focus.** The point the cameras look at (`focus(of:)`): photos aimed elsewhere weigh little.
/// 2. **Instance.** In every photo the segment at the focus, or the nearest one to it.
/// 3. **Silhouettes.** Voxels round the focus vote: the thing is where nearly every photo that sees
///    the voxel has it inside the segment. One merged or wrong segment is outvoted.
/// 4. **Strays.** A photo whose segment doesn't fit the volume of the others is left out: the segment took in
///    something else, or the thing was moved after that photo (`Region.strays`).
/// 5. **Support.** What the thing stands on, from the point cloud next to it: the box ends there, for
///    no photo looks from below and the silhouettes go on under the table.
/// 6. **Box.** Upright on that plane, turned to the smallest footprint. Without one, +y is up: the phone notes
///    gravity in every photo and the session goes by it.
public enum SubjectFinder {
    /// One photo that has a place among the others.
    public struct View: Sendable {
        public var cameraToWorld: RigidTransform
        /// At the photo's own resolution; the mask may be smaller (same aspect).
        public var intrinsics: CameraIntrinsics
        public var mask: ObjectMask

        public init(cameraToWorld: RigidTransform, intrinsics: CameraIntrinsics, mask: ObjectMask) {
            self.cameraToWorld = cameraToWorld
            self.intrinsics = intrinsics
            self.mask = mask
        }

        var isUsable: Bool { cameraToWorld.isUsable && intrinsics.isUsable }
    }

    /// The thing's box, upright.
    public struct Region: Equatable, Sendable {
        /// From the photos' world to the thing's own: +y up, the origin under the box's middle at its bottom.
        public var worldToUpright: RigidTransform
        /// The box's size there, in the photos' units (metres when they know the size).
        public var size: SIMD3<Float>
        /// The photos whose segment is the thing alone, by index.
        public var views: [Int]
        /// The photos that show the thing standing differently, by index: they spoil the reconstruction.
        public var strays: [Int]
        /// It stands on something the point cloud shows; the box ends just above it.
        public var hasSupport: Bool

        /// The box's middle in the photos' world.
        public var center: SIMD3<Float> { worldToUpright.inverse.apply(SIMD3(0, size.y / 2, 0)) }
    }

    /// Why there is no region.
    public enum Failure: Error, Equatable, Sendable {
        /// Fewer than `minViews` photos have a place.
        case tooFewViews(Int)
        /// The photos look at no common point: a room, or a wall walked along.
        case noFocus
        /// The thing is in a segment in too few photos.
        case tooFewSegments(Int)
        /// The segments share no volume.
        case noVolume
    }

    static let minViews = 6
    /// The share of the photos whose segment must be at the focus.
    static let minSegmentShare: Float = 0.5
    /// A segment this near the focus is the thing's, as a share of the mask's diagonal.
    static let focusReach: Float = 0.05
    /// A voxel is the thing's when so many of the photos that see it have it inside…
    static let insideShare: Float = 0.8
    /// …and so many of the photos see it.
    static let seenShare: Float = 0.6
    static let grid = 72
    /// Room round the silhouettes, as a share of the longest side.
    static let margin: Float = 0.04

    public static func locate(_ views: [View], cloud: [SIMD3<Float>]) -> Result<Region, Failure> {
        let cloud = cloud.filter { abs($0.x) < 1e6 && abs($0.y) < 1e6 && abs($0.z) < 1e6 }
        guard views.count >= minViews else { return .failure(.tooFewViews(views.count)) }
        guard let focus = focus(of: views.filter(\.isUsable).map(\.cameraToWorld)) else { return .failure(.noFocus) }

        let first = views.compactMap { Outline($0, at: focus) }
        let needed = max(minViews, Int((minSegmentShare * Float(views.count)).rounded(.up)))
        guard first.count >= needed else { return .failure(.tooFewSegments(first.count)) }
        // As far as most of the segments reach; a segment merged with the thing behind it reaches farther.
        let reach = first.map(\.reach).sorted()[first.count * 2 / 3] * 1.3
        guard reach.isFinite, reach > 0, let rough = Volume(first, center: focus, half: SIMD3(repeating: reach)) else {
            return .failure(.noVolume)
        }
        // Again round what was found, finer, with the segment at the thing's middle in every photo.
        let outlines = views.map { Outline($0, at: rough.middle) }
        guard outlines.count(where: { $0 != nil }) >= needed else { return .failure(.tooFewSegments(outlines.count(where: { $0 != nil }))) }
        let half = (rough.high - rough.low) / 2 + SIMD3(repeating: rough.step * 2)
        guard var volume = Volume(outlines.compactMap(\.self), center: (rough.high + rough.low) / 2, half: half) else {
            return .failure(.noVolume)
        }

        let fits = outlines.map { $0.map { volume.fit(in: $0) } }
        let misses = fits.compactMap { $0.map { 1 - $0.agreement } }.sorted()
        // As far off as the photos usually are, and half as much again.
        let limit = max(0.05, 1.7 * misses[misses.count / 2])
        var good = views.indices.filter { fits[$0].map { 1 - $0.agreement <= limit } ?? false }
        // A segment much larger than the thing is a wrong segment in a good photo.
        var strays = views.indices.filter { index in
            guard let fit = fits[index] else { return volume.isElsewhere(in: views[index]) }
            return 1 - fit.agreement > limit && fit.excess < 0.4
        }
        if good.count >= needed {
            volume = Volume(good.compactMap { outlines[$0] }, center: (rough.high + rough.low) / 2, half: half) ?? volume
        } else {
            good = views.indices.filter { outlines[$0] != nil }
            strays = []
        }
        // So many can't be strays: the thing was moved halfway, and either half is as right as the other.
        if strays.count * 3 > views.count { strays = [] }

        return .success(region(volume, outlines: outlines, good: good, strays: strays, cloud: cloud))
    }

    // MARK: Focus

    /// The point nearest to the cameras' axes, whatever a few stray photos look at: every axis weighs
    /// less the farther it passes. nil when the axes don't meet in front of most cameras.
    static func focus(of poses: [RigidTransform]) -> SIMD3<Float>? {
        guard var point = meeting(of: poses, weights: [Float](repeating: 1, count: poses.count)) else { return nil }
        for _ in 0..<12 {
            let weights = poses.map { pose -> Float in
                let toPoint = point - pose.translation
                let along = dot(toPoint, pose.forward)
                // The angle by which the axis misses; one behind the camera isn't looked at.
                let miss = along > 0 ? length(toPoint - pose.forward * along) / along : 1
                return 1 / (0.03 + miss)
            }
            guard let next = meeting(of: poses, weights: weights) else { return nil }
            point = next
        }
        let isAhead = poses.count { pose in
            let toPoint = point - pose.translation
            // Within some 25° of the axis: in the picture.
            return dot(toPoint, pose.forward) > 0.9 * length(toPoint)
        }
        return isAhead * 2 > poses.count ? point : nil
    }

    /// Weighted least squares: Σ w (I − d dᵀ) p = Σ w (I − d dᵀ) o.
    private static func meeting(of poses: [RigidTransform], weights: [Float]) -> SIMD3<Float>? {
        var rows = (SIMD3<Double>.zero, SIMD3<Double>.zero, SIMD3<Double>.zero)
        var right = SIMD3<Double>.zero
        var total = 0.0
        for (pose, weight) in zip(poses, weights) {
            let d = SIMD3<Double>(pose.forward), o = SIMD3<Double>(pose.translation), w = Double(weight)
            let along = (d * o).sum()
            rows.0 += w * (SIMD3(1, 0, 0) - d.x * d)
            rows.1 += w * (SIMD3(0, 1, 0) - d.y * d)
            rows.2 += w * (SIMD3(0, 0, 1) - d.z * d)
            right += w * (o - along * d)
            total += w
        }
        func cross(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> SIMD3<Double> {
            SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
        }
        // The matrix is symmetric: its rows are its columns.
        let bc = cross(rows.1, rows.2), ca = cross(rows.2, rows.0), ab = cross(rows.0, rows.1)
        let determinant = (rows.0 * bc).sum()
        guard total > 0, abs(determinant) > 1e-4 * total * total * total else { return nil }
        let point = (bc * right.x + ca * right.y + ab * right.z) / determinant
        return SIMD3<Float>(point)
    }

    // MARK: Silhouettes

    /// The thing's segment in one photo.
    struct Outline {
        let worldToCamera: RigidTransform
        let camera: CameraIntrinsics
        let inside: [Bool]
        /// How far the segment reaches from the focus, at the focus's distance.
        let reach: Float

        /// nil when there is no segment at the focus.
        init?(_ view: View, at focus: SIMD3<Float>) {
            let mask = view.mask
            guard view.isUsable else { return nil }
            worldToCamera = view.cameraToWorld.inverse
            camera = view.intrinsics.scaled(toWidth: mask.width, height: mask.height)
            guard let (pixel, depth) = camera.project(worldToCamera.apply(focus)) else { return nil }
            let limit = SubjectFinder.focusReach * Float(mask.width * mask.width + mask.height * mask.height).squareRoot()
            guard let label = Self.label(in: mask, at: pixel, within: limit) else { return nil }
            var inside = [Bool](repeating: false, count: mask.instances.count)
            var far: Float = 0
            for y in 0..<mask.height {
                for x in 0..<mask.width where mask.instances[y * mask.width + x] == label {
                    inside[y * mask.width + x] = true
                    let offset = SIMD2(Float(x), Float(y)) - pixel
                    far = max(far, (offset * offset).sum())
                }
            }
            self.inside = inside
            reach = far.squareRoot() / camera.fx * depth
        }

        /// The label at a pixel, or the nearest one within `limit`.
        private static func label(in mask: ObjectMask, at pixel: SIMD2<Float>, within limit: Float) -> UInt8? {
            let center = nearestPixel(pixel)
            let own = mask.label(at: center)
            if own != 0 { return own }
            let reach = Int(limit.rounded(.up))
            var best: (distance: Float, label: UInt8)?
            for y in (center.y - reach)...(center.y + reach) {
                for x in (center.x - reach)...(center.x + reach) {
                    let label = mask.label(at: SIMD2(x, y))
                    guard label != 0 else { continue }
                    let offset = SIMD2(Float(x), Float(y)) - pixel
                    let distance = (offset * offset).sum().squareRoot()
                    if distance <= limit, distance < best?.distance ?? .infinity { best = (distance, label) }
                }
            }
            return best?.label
        }

        /// Whether a point is in the segment; nil when it is out of the picture.
        @inline(__always)
        func has(_ point: SIMD3<Float>) -> Bool? {
            guard let projected = camera.project(worldToCamera.apply(point)) else { return nil }
            let pixel = nearestPixel(projected.pixel)
            guard camera.contains(pixel) else { return nil }
            return inside[pixel.y * camera.width + pixel.x]
        }
    }

    /// The thing's pixels in a photo, on the mask's grid: the segment at `point`, a point inside the thing in the
    /// view's world. nil when no segment is there.
    public static func outline(of point: SIMD3<Float>, in view: View) -> [Bool]? {
        Outline(view, at: point)?.inside
    }

    /// Whether most photos that see a point have it in the thing's segment.
    static func isInside(_ point: SIMD3<Float>, _ outlines: [Outline]) -> Bool {
        var seen = 0, inside = 0
        for outline in outlines {
            guard let has = outline.has(point) else { continue }
            seen += 1
            if has { inside += 1 }
        }
        return Float(seen) >= seenShare * Float(outlines.count) && Float(inside) >= insideShare * Float(seen)
    }

    /// The voxels inside the silhouettes: their largest connected piece.
    struct Volume {
        var points: [SIMD3<Float>]
        var low: SIMD3<Float>
        var high: SIMD3<Float>
        /// The mean of the voxels: inside a compact thing.
        var middle: SIMD3<Float>
        var step: Float

        init?(_ outlines: [Outline], center: SIMD3<Float>, half: SIMD3<Float>) {
            let step = 2 * max(half.x, half.y, half.z) / Float(SubjectFinder.grid)
            guard step > 0, step.isFinite else { return nil }
            let count = SIMD3(
                max(1, Int((2 * half.x / step).rounded(.up))), max(1, Int((2 * half.y / step).rounded(.up))),
                max(1, Int((2 * half.z / step).rounded(.up))))
            let origin = center - half + SIMD3(repeating: step / 2)
            func position(_ x: Int, _ y: Int, _ z: Int) -> SIMD3<Float> { origin + SIMD3(Float(x), Float(y), Float(z)) * step }
            var isFull = [Bool](repeating: false, count: count.x * count.y * count.z)
            for z in 0..<count.z {
                for y in 0..<count.y {
                    for x in 0..<count.x {
                        isFull[(z * count.y + y) * count.x + x] = SubjectFinder.isInside(position(x, y, z), outlines)
                    }
                }
            }
            // The largest piece, walked face to face.
            var best: [Int] = []
            for start in isFull.indices where isFull[start] {
                var piece = [start]
                isFull[start] = false
                var next = 0
                while next < piece.count {
                    let cell = piece[next]
                    next += 1
                    let x = cell % count.x, y = cell / count.x % count.y, z = cell / (count.x * count.y)
                    func visit(_ isValid: Bool, _ neighbour: Int) {
                        guard isValid, isFull[neighbour] else { return }
                        isFull[neighbour] = false
                        piece.append(neighbour)
                    }
                    visit(x > 0, cell - 1)
                    visit(x + 1 < count.x, cell + 1)
                    visit(y > 0, cell - count.x)
                    visit(y + 1 < count.y, cell + count.x)
                    visit(z > 0, cell - count.x * count.y)
                    visit(z + 1 < count.z, cell + count.x * count.y)
                }
                if piece.count > best.count { best = piece }
            }
            guard best.count >= 8 else { return nil }
            points = best.map { position($0 % count.x, $0 / count.x % count.y, $0 / (count.x * count.y)) }
            var low = points[0], high = points[0], sum = SIMD3<Float>.zero
            for point in points {
                low = pointwiseMin(low, point)
                high = pointwiseMax(high, point)
                sum += point
            }
            self.low = low - SIMD3(repeating: step / 2)
            self.high = high + SIMD3(repeating: step / 2)
            middle = sum / Float(points.count)
            self.step = step
        }

        /// The pixels the voxels cover in a photo, and the share of the voxels that are in the picture.
        private func picture(in camera: CameraIntrinsics, _ worldToCamera: RigidTransform) -> (isCovered: [Bool], inView: Float) {
            let width = camera.width, height = camera.height
            var isCovered = [Bool](repeating: false, count: width * height)
            var seen = 0
            for point in points {
                guard let (pixel, depth) = camera.project(worldToCamera.apply(point)) else { continue }
                if camera.contains(nearestPixel(pixel)) { seen += 1 }
                let radius = 0.6 * step / depth * camera.fx
                // Beside the camera a pixel can be past what an `Int` holds.
                let from = (x: max(0, (pixel.x - radius).rounded(.up)), y: max(0, (pixel.y - radius).rounded(.up)))
                let to = (x: min(Float(width - 1), (pixel.x + radius).rounded(.down)), y: min(Float(height - 1), (pixel.y + radius).rounded(.down)))
                guard from.x <= to.x, from.y <= to.y else { continue }
                let x0 = Int(from.x), x1 = Int(to.x), y0 = Int(from.y), y1 = Int(to.y)
                for y in y0...y1 { for x in x0...x1 { isCovered[y * width + x] = true } }
            }
            return (isCovered, Float(seen) / Float(points.count))
        }

        /// A photo without a segment where the thing should be, and with one of its size at another place: the
        /// thing was moved far.
        func isElsewhere(in view: View) -> Bool {
            guard view.isUsable else { return false }
            let mask = view.mask
            let camera = view.intrinsics.scaled(toWidth: mask.width, height: mask.height)
            let (isCovered, inView) = picture(in: camera, view.cameraToWorld.inverse)
            guard inView > 0.9 else { return false }
            let size = isCovered.count { $0 }
            // Something is where the thing should be, only not at its very middle (a ring, a handle): it wasn't moved.
            var overlaps: [UInt8: Int] = [:]
            for index in isCovered.indices where isCovered[index] && mask.instances[index] != 0 { overlaps[mask.instances[index], default: 0] += 1 }
            guard overlaps.values.allSatisfy({ $0 * 3 < size }) else { return false }
            // Moved nearer or farther it looks larger or smaller, but not by much.
            return mask.instanceAreas.values.contains { $0 * 2 > size && $0 < size * 2 }
        }

        /// How the voxels' picture and the thing's segment agree in a photo (intersection over union), and how
        /// much of the segment lies outside, against the voxels' picture.
        func fit(in outline: Outline) -> (agreement: Float, excess: Float) {
            let (isCovered, _) = picture(in: outline.camera, outline.worldToCamera)
            var both = 0, covered = 0, thing = 0
            for index in isCovered.indices {
                if isCovered[index] { covered += 1 }
                if outline.inside[index] { thing += 1 }
                if isCovered[index] && outline.inside[index] { both += 1 }
            }
            guard both > 0 else { return (0, .infinity) }
            return (Float(both) / Float(covered + thing - both), Float(thing - both) / Float(covered))
        }
    }

    // MARK: The box

    private static func region(
        _ volume: Volume, outlines all: [Outline?], good: [Int], strays: [Int], cloud: [SIMD3<Float>]
    ) -> Region {
        let outlines = good.compactMap { all[$0] }
        let ground = support(cloud, isInside: { isInside(cloud[$0], outlines) }, volume: volume)
        // What it stands on is level, whatever the photos knew about down.
        let up = ground?.normal ?? SIMD3(0, 1, 0)
        let side = normalized(cross(up, SIMD3(0, 0, 1)))
        let front = cross(side, up)
        let flat = volume.points.map { SIMD3(dot($0, side), dot($0, up), dot($0, front)) }
        // The turn with the smallest footprint; the box's sides then run along the thing's.
        var best = (area: Float.infinity, turn: Float(0), low: SIMD2<Float>.zero, high: SIMD2<Float>.zero)
        for degrees in stride(from: Float(0), to: 90, by: 2) {
            let turn = degrees * .pi / 180, c = cosf(turn), s = sinf(turn)
            var low = SIMD2<Float>(repeating: .infinity), high = SIMD2<Float>(repeating: -.infinity)
            for point in flat {
                let turned = SIMD2(c * point.x + s * point.z, -s * point.x + c * point.z)
                low = SIMD2(min(low.x, turned.x), min(low.y, turned.y))
                high = SIMD2(max(high.x, turned.x), max(high.y, turned.y))
            }
            let area = (high.x - low.x + volume.step) * (high.y - low.y + volume.step)
            if area < best.area * 0.999 { best = (area, turn, low, high) }
        }

        var bottom = flat.map(\.y).min()! - volume.step / 2
        let top = flat.map(\.y).max()! + volume.step / 2
        let width = best.high - best.low + SIMD2(repeating: volume.step)
        let room = margin * max(width.x, width.y, top - bottom)
        if let ground {
            let support = dot(ground.point, up)
            bottom = support + 0.01 * (top - support)
        } else {
            bottom -= room
        }

        let c = cosf(best.turn), s = sinf(best.turn)
        let boxX = c * side + s * front, boxZ = c * front - s * side
        let center = (best.low + best.high) / 2
        let origin = boxX * center.x + boxZ * center.y + up * bottom
        let uprightToWorld = RigidTransform(columns: (boxX, up, boxZ), translation: origin)
        return Region(
            worldToUpright: uprightToWorld.inverse,
            size: SIMD3(width.x + 2 * room, top + room - bottom, width.y + 2 * room), views: good, strays: strays,
            hasSupport: ground != nil)
    }

    /// The plane the thing stands on: the one most of the points next to it lie in, nearly level, at the
    /// thing's foot. nil when they lie in no one plane (it hangs, or was held).
    private static func support(
        _ cloud: [SIMD3<Float>], isInside: (Int) -> Bool, volume: Volume
    ) -> (normal: SIMD3<Float>, point: SIMD3<Float>)? {
        let height = volume.high.y - volume.low.y, radius = max(volume.high.x - volume.low.x, volume.high.z - volume.low.z)
        guard height > 0 else { return nil }
        let near = cloud.indices.filter { index in
            let point = cloud[index], offset = SIMD2(point.x, point.z) - SIMD2(volume.middle.x, volume.middle.z)
            return (offset * offset).sum() < 6.25 * radius * radius && point.y > volume.low.y - 0.3 * height
                && point.y < volume.low.y + 0.6 * height && !isInside(index)
        }.map { cloud[$0] }
        guard near.count >= 20 else { return nil }
        let band = 0.015 * height
        // Three points make a plane; the one with the most points in it, tried on some of them.
        let some = stride(from: 0, to: near.count, by: max(1, near.count / 1500)).map { near[$0] }
        var random: UInt64 = 0x9E37_79B9_7F4A_7C15
        func pick() -> SIMD3<Float> {
            random = random &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return some[Int((random >> 33) % UInt64(some.count))]
        }
        var best: (count: Int, normal: SIMD3<Float>, point: SIMD3<Float>)?
        for _ in 0..<400 {
            let a = pick(), across = cross(pick() - a, pick() - a), size = length(across)
            guard size > 0, abs(across.y) > steepest * size else { continue }
            let normal = across / (across.y > 0 ? size : -size)
            let count = some.count { abs(dot($0 - a, normal)) <= band }
            if count > best?.count ?? 0 { best = (count, normal, a) }
        }
        guard var plane = best, plane.count * 3 >= some.count else { return nil }
        for _ in 0..<3 {
            guard let finer = levelPlane(through: near.filter { abs(dot($0 - plane.point, plane.normal)) <= band }) else { break }
            plane = (plane.count, finer.normal, finer.point)
        }
        guard plane.normal.y > steepest else { return nil }
        // Under the thing itself: the plane may be a little off level.
        let foot = volume.middle - plane.normal * dot(volume.middle - plane.point, plane.normal)
        return (plane.normal, foot)
    }

    /// Tables are nearly level in the photos' world even when the photos knew nothing about down: cos 30°.
    private static let steepest: Float = 0.866

    /// Least squares: y = a x + b z + c.
    private static func levelPlane(through points: [SIMD3<Float>]) -> (normal: SIMD3<Float>, point: SIMD3<Float>)? {
        guard points.count >= 3 else { return nil }
        let middle = points.reduce(.zero, +) / Float(points.count)
        var xx: Float = 0, xz: Float = 0, zz: Float = 0, xy: Float = 0, zy: Float = 0
        for point in points {
            let d = point - middle
            xx += d.x * d.x
            xz += d.x * d.z
            zz += d.z * d.z
            xy += d.x * d.y
            zy += d.z * d.y
        }
        let determinant = xx * zz - xz * xz
        guard determinant > 1e-4 * (xx + zz) * (xx + zz) else { return nil }
        let a = (xy * zz - zy * xz) / determinant, b = (zy * xx - xy * xz) / determinant
        return (normalized(SIMD3(-a, 1, -b)), middle)
    }
}
