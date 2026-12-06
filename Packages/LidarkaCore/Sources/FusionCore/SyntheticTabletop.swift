import Foundation
import MeshCore

/// A glazed vase (`DemoModel.vase`) on a low cabinet in the corner of a room, optionally with a book
/// beside it, a bottle in front of it and a hand resting on it: the ground truth of the object
/// cleanup (spike S-AI-2). Every triangle knows its part, so the scene renders LiDAR-like depth,
/// perfect instance masks and shaded colour pictures (for Vision on Apple platforms) from any camera.
public struct SyntheticTabletop: Sendable {
    public enum Part: UInt8, CaseIterable, Sendable {
        case object, book, bottle, hand, sheet, table, room
    }

    public struct Options: Sendable {
        public var book: Bool
        /// A bottle 25 cm tall in front of the vase: hides part of it from some keyframes.
        public var bottle: Bool
        /// A fist resting on the vase's shoulder (a person touching the object).
        public var hand: Bool
        /// A strip of card 50 × 12 cm held up 12 cm in front of the vase, hiding its lower half from the front.
        public var sheet: Bool

        public init(book: Bool = true, bottle: Bool = false, hand: Bool = false, sheet: Bool = false) {
            self.book = book
            self.bottle = bottle
            self.hand = hand
            self.sheet = sheet
        }
    }

    /// Metres, Y up; normals everywhere, UVs on the vase (zero elsewhere).
    public let mesh: TriangleMesh
    /// One per triangle.
    public let parts: [Part]
    /// The vase's middle (the cameras' target).
    public let objectCenter: SIMD3<Float>
    /// The cabinet's top (world Y).
    public let tableHeight: Float
    let glaze: RGBAImage
    /// Per triangle: the mean of its vertex normals and its centre's UV (for the pictures).
    let shadingNormals: [SIMD3<Float>]
    let centreUVs: [SIMD2<Float>]

    public init(_ options: Options = Options()) {
        var builder = SceneBuilder()
        let top: Float = 0.75
        // The room: a 4 × 4 m floor and two walls in a corner.
        builder.grid(origin: SIMD3(-2, 0, -2), u: SIMD3(0, 0, 4), v: SIMD3(4, 0, 0), cell: 0.05, part: .room)
        builder.grid(origin: SIMD3(-2, 0, -1.6), u: SIMD3(4, 0, 0), v: SIMD3(0, 2.4, 0), cell: 0.05, part: .room)
        builder.grid(origin: SIMD3(-1.8, 0, -2), u: SIMD3(0, 2.4, 0), v: SIMD3(0, 0, 4), cell: 0.05, part: .room)
        // The cabinet.
        builder.box(min: SIMD3(-0.5, 0, -0.35), max: SIMD3(0.5, top, 0.35), cell: 0.02, part: .table)
        // The vase, standing on the cabinet's middle.
        let vase = DemoModel.vase()
        builder.append(vase, offset: SIMD3(0, top, 0), part: .object)
        if options.book {
            builder.box(min: SIMD3(0.14, top, -0.02), max: SIMD3(0.36, top + 0.035, 0.14), cell: 0.01, part: .book)
        }
        if options.bottle {
            builder.box(min: SIMD3(-0.03, top, 0.13), max: SIMD3(0.03, top + 0.25, 0.19), cell: 0.01, part: .bottle)
        }
        if options.sheet {
            builder.box(min: SIMD3(-0.25, top + 0.02, 0.12), max: SIMD3(0.25, top + 0.14, 0.125), cell: 0.02, part: .sheet)
        }
        if options.hand {
            builder.sphere(center: SIMD3(0.105, top + 0.115, 0), radius: 0.04, part: .hand)
        }
        mesh = try! TriangleMesh(positions: builder.positions, indices: builder.indices, normals: builder.normals, uvs: builder.uvs)
        parts = builder.parts
        objectCenter = SIMD3(0, top + 0.12, 0)
        tableHeight = top
        glaze = DemoModel.glaze()
        var shadingNormals: [SIMD3<Float>] = [], centreUVs: [SIMD2<Float>] = []
        for t in 0..<builder.parts.count {
            let a = Int(builder.indices[t * 3]), b = Int(builder.indices[t * 3 + 1]), c = Int(builder.indices[t * 3 + 2])
            shadingNormals.append(normalized(builder.normals[a] + builder.normals[b] + builder.normals[c]))
            centreUVs.append((builder.uvs[a] + builder.uvs[b] + builder.uvs[c]) / 3)
        }
        self.shadingNormals = shadingNormals
        self.centreUVs = centreUVs
    }

    // MARK: Cameras

    /// Keyframe poses on rings around `target`: `perRing` cameras at `radius` (horizontal) for each
    /// height above it. `portrait` turns each camera a quarter about its axis, as a phone held upright
    /// records (the keyframe's top is then the world's left: `KeyframeOrientation.right`).
    public static func orbit(around target: SIMD3<Float>, radius: Float, heights: [Float], perRing: Int, portrait: Bool = false) -> [RigidTransform] {
        heights.enumerated().flatMap { ring, height in
            SyntheticScene.orbit(target: target, radius: radius, height: height, count: perRing, startAngle: Float(ring) * 0.37)
                .map { pose in
                    guard portrait else { return pose }
                    let (x, y, z) = pose.columns
                    return RigidTransform(columns: (-y, x, z), translation: pose.translation)
                }
        }
    }

    /// A sweep past the scene: the camera slides from `start` to `end` looking along `direction`, as
    /// someone walking by records. Its axes are parallel, so they meet nowhere (`ObjectCleanup.focus(of:)` is nil).
    public static func sweep(from start: SIMD3<Float>, to end: SIMD3<Float>, looking direction: SIMD3<Float>, count: Int) -> [RigidTransform] {
        (0..<count).map { i in
            let eye = start + (end - start) * (Float(i) / Float(max(1, count - 1)))
            return RigidTransform.lookAt(eye: eye, target: eye + direction)
        }
    }

    /// A room scan: the camera turns once around at `eye`, `pitch` radians below the horizon. Each
    /// thing in the room is in view for a part of the turn only.
    public static func roomSweep(eye: SIMD3<Float>, count: Int, pitch: Float = 0.35) -> [RigidTransform] {
        (0..<count).map { i in
            let yaw = 2 * Float.pi * Float(i) / Float(count)
            let direction = SIMD3(cosf(pitch) * cosf(yaw), -sinf(pitch), cosf(pitch) * sinf(yaw))
            return RigidTransform.lookAt(eye: eye, target: eye + direction)
        }
    }

    /// Writes a Quick LiDAR capture of the scene into `captureDirectory` (`LidarCaptureFormat`): every
    /// pose a keyframe, with its LiDAR depth and the colour camera's intrinsics. The keyframe pictures
    /// are not written (the cleanup's replay reads saved masks, not pictures). For tests and
    /// `lidarka-cleanup --synthetic --lab-run-out`.
    public func writeCapture(poses: [RigidTransform], to captureDirectory: URL, bounds: FusionBounds? = nil) throws {
        let depth = CameraIntrinsics.lidarDepth, colour = CameraIntrinsics.wideColor
        let writer = try LidarCaptureWriter(captureDirectory: captureDirectory, info: LidarSessionInfo(
            depthWidth: depth.width, depthHeight: depth.height, imageWidth: colour.width, imageHeight: colour.height,
            voxelSize: 0.01, detail: .normal, bounds: bounds))
        defer { writer.close() }
        for (index, pose) in poses.enumerated() {
            var frame = depthFrame(intrinsics: depth, cameraToWorld: pose)
            frame.timestamp = Double(index) * 0.5
            try writer.append(frame, colorIntrinsics: colour, keyframeImage: writer.nextKeyframeName)
        }
    }

    // MARK: Pictures

    /// LiDAR-like depth (exact, high confidence; 0 where nothing).
    public func depthFrame(intrinsics: CameraIntrinsics = .lidarDepth, cameraToWorld pose: RigidTransform) -> DepthFrame {
        let raster = MeshRasterizer.render(mesh, cameraToWorld: pose, intrinsics: intrinsics)
        return DepthFrame(
            intrinsics: intrinsics, cameraToWorld: pose, depth: raster.depth,
            confidence: [UInt8](repeating: DepthFrame.Confidence.high, count: raster.depth.count))
    }

    /// A perfect segmentation: each part's instance label (absent parts are background) and the people channel.
    public func mask(
        intrinsics: CameraIntrinsics, cameraToWorld pose: RigidTransform,
        labels: [Part: UInt8] = [.object: 1, .book: 2, .bottle: 3, .hand: 1, .sheet: 4], people: Set<Part> = [.hand]
    ) -> ObjectMask {
        let raster = MeshRasterizer.render(mesh, cameraToWorld: pose, intrinsics: intrinsics)
        let partOf = raster.triangle.map { $0 >= 0 ? parts[Int($0)] : nil }
        let instances = partOf.map { part in part.flatMap { labels[$0] } ?? 0 }
        let person = people.isEmpty ? nil : partOf.map { part -> UInt8 in part.map { people.contains($0) } == true ? 255 : 0 }
        return ObjectMask(width: intrinsics.width, height: intrinsics.height, instances: instances, people: person)!
    }

    /// A shaded colour picture: the glazed vase, a wooden cabinet with a soft contact shadow, a blue
    /// book, a green bottle, a skin-coloured hand, a grey carpet and off-white walls.
    public func colorImage(intrinsics: CameraIntrinsics, cameraToWorld pose: RigidTransform) -> RGBAImage {
        let raster = MeshRasterizer.render(mesh, cameraToWorld: pose, intrinsics: intrinsics)
        var image = RGBAImage(width: intrinsics.width, height: intrinsics.height, fill: SIMD3(58, 58, 62))
        let light = normalized(SIMD3<Float>(0.45, 1, 0.6))
        for y in 0..<intrinsics.height {
            for x in 0..<intrinsics.width {
                let index = y * intrinsics.width + x
                let triangle = Int(raster.triangle[index])
                guard triangle >= 0 else { continue }
                let normal = shadingNormals[triangle]
                let point = pose.apply(intrinsics.unproject(u: Float(x), v: Float(y), depth: raster.depth[index]))
                var base: SIMD3<Float>
                switch parts[triangle] {
                case .object:
                    base = SIMD3<Float>(glaze.color(atUV: centreUVs[triangle]))
                case .book:
                    base = normal.y > 0.5 ? SIMD3(38, 66, 140) : SIMD3(236, 230, 214)
                case .bottle:
                    base = SIMD3(46, 112, 64)
                case .sheet:
                    base = SIMD3(196, 170, 120)
                case .hand:
                    base = SIMD3(224, 178, 148)
                case .table:
                    let grain = 0.88 + 0.12 * sinf(point.x * 95 + sinf(point.z * 11) * 2.5)
                    base = SIMD3<Float>(150, 104, 66) * grain
                    if normal.y > 0.9 {
                        // Contact shadow around the vase's foot.
                        let r = (point.x * point.x + point.z * point.z).squareRoot()
                        base *= 1 - 0.45 * expf(-max(0, r - 0.04) / 0.035)
                    }
                case .room:
                    base = point.y < 0.001 && normal.y > 0.9 ? SIMD3(146, 146, 140) : SIMD3(226, 222, 212)
                }
                let lit = 0.38 + 0.62 * max(0, dot(normal, light))
                let colour = pointwiseMin(base * lit, SIMD3(repeating: 255))
                image.setTexel(x, y, SIMD3(UInt8(colour.x), UInt8(colour.y), UInt8(colour.z)))
            }
        }
        return image
    }

    // MARK: Ground truth

    /// The part nearest to each point (the centres of a fused mesh's triangles, say).
    public func nearestParts(to points: [SIMD3<Float>]) -> [Part] {
        let cell: Float = 0.03
        func key(_ p: SIMD3<Float>) -> SIMD3<Int32> { SIMD3(Int32((p.x / cell).rounded(.down)), Int32((p.y / cell).rounded(.down)), Int32((p.z / cell).rounded(.down))) }
        var grid: [SIMD3<Int32>: [Int32]] = [:]
        var centres: [SIMD3<Float>] = []
        centres.reserveCapacity(mesh.triangleCount)
        for t in 0..<mesh.triangleCount {
            let (a, b, c) = mesh.triangle(t)
            let centre = (a + b + c) / 3
            centres.append(centre)
            grid[key(centre), default: []].append(Int32(t))
        }
        return points.map { point in
            let home = key(point)
            var best = (distance: Float.infinity, part: Part.room)
            for reach: Int32 in 1...3 {
                for dz in -reach...reach {
                    for dy in -reach...reach {
                        for dx in -reach...reach {
                            for t in grid[home &+ SIMD3(dx, dy, dz)] ?? [] {
                                let distance = length(centres[Int(t)] - point)
                                if distance < best.distance { best = (distance, parts[Int(t)]) }
                            }
                        }
                    }
                }
                if best.distance < cell * Float(reach) { break }
            }
            return best.part
        }
    }
}

/// Appends parts of the synthetic scene into one mesh.
private struct SceneBuilder {
    var positions: [SIMD3<Float>] = []
    var normals: [SIMD3<Float>] = []
    var uvs: [SIMD2<Float>] = []
    var indices: [UInt32] = []
    var parts: [SyntheticTabletop.Part] = []

    /// A rectangle split into cells, facing `u × v` (counter-clockwise seen from that side).
    mutating func grid(origin: SIMD3<Float>, u: SIMD3<Float>, v: SIMD3<Float>, cell: Float, part: SyntheticTabletop.Part) {
        let nu = max(1, Int((length(u) / cell).rounded())), nv = max(1, Int((length(v) / cell).rounded()))
        let normal = normalized(cross(u, v))
        let base = UInt32(positions.count)
        for j in 0...nv {
            for i in 0...nu {
                positions.append(origin + u * (Float(i) / Float(nu)) + v * (Float(j) / Float(nv)))
                normals.append(normal)
                uvs.append(.zero)
            }
        }
        let row = UInt32(nu + 1)
        for j in 0..<UInt32(nv) {
            for i in 0..<UInt32(nu) {
                let p00 = base + j * row + i, p10 = p00 + 1, p01 = p00 + row, p11 = p01 + 1
                indices += [p00, p10, p11, p00, p11, p01]
                parts += [part, part]
            }
        }
    }

    /// An axis-aligned box, faces outwards.
    mutating func box(min lo: SIMD3<Float>, max hi: SIMD3<Float>, cell: Float, part: SyntheticTabletop.Part) {
        let s = hi - lo
        grid(origin: SIMD3(hi.x, lo.y, lo.z), u: SIMD3(0, s.y, 0), v: SIMD3(0, 0, s.z), cell: cell, part: part)  // +X
        grid(origin: lo, u: SIMD3(0, 0, s.z), v: SIMD3(0, s.y, 0), cell: cell, part: part)  // −X
        grid(origin: SIMD3(lo.x, hi.y, lo.z), u: SIMD3(0, 0, s.z), v: SIMD3(s.x, 0, 0), cell: cell, part: part)  // +Y
        grid(origin: lo, u: SIMD3(s.x, 0, 0), v: SIMD3(0, 0, s.z), cell: cell, part: part)  // −Y
        grid(origin: SIMD3(lo.x, lo.y, hi.z), u: SIMD3(s.x, 0, 0), v: SIMD3(0, s.y, 0), cell: cell, part: part)  // +Z
        grid(origin: lo, u: SIMD3(0, s.y, 0), v: SIMD3(s.x, 0, 0), cell: cell, part: part)  // −Z
    }

    /// A UV sphere, faces outwards.
    mutating func sphere(center: SIMD3<Float>, radius: Float, part: SyntheticTabletop.Part) {
        let rings = 16, segments = 32
        let base = UInt32(positions.count)
        for ring in 0...rings {
            let theta = Float.pi * Float(ring) / Float(rings)
            for segment in 0...segments {
                let phi = 2 * Float.pi * Float(segment) / Float(segments)
                let n = SIMD3(sinf(theta) * cosf(phi), cosf(theta), sinf(theta) * sinf(phi))
                positions.append(center + n * radius)
                normals.append(n)
                uvs.append(.zero)
            }
        }
        let row = UInt32(segments + 1)
        for ring in 0..<UInt32(rings) {
            for segment in 0..<UInt32(segments) {
                let a = base + ring * row + segment, b = a + 1, c = a + row, d = c + 1
                indices += [a, b, d, a, d, c]
                parts += [part, part]
            }
        }
    }

    mutating func append(_ mesh: TriangleMesh, offset: SIMD3<Float>, part: SyntheticTabletop.Part) {
        let base = UInt32(positions.count)
        positions += mesh.positions.map { $0 + offset }
        normals += mesh.normals ?? [SIMD3<Float>](repeating: SIMD3(0, 1, 0), count: mesh.vertexCount)
        uvs += mesh.uvs ?? [SIMD2<Float>](repeating: .zero, count: mesh.vertexCount)
        indices += mesh.indices.map { $0 + base }
        parts += [SyntheticTabletop.Part](repeating: part, count: mesh.triangleCount)
    }
}
