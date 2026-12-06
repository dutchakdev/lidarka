import Foundation
import MeshCore

/// A room with one thing to scan: the ground truth of «Вирізати предмет» (spikes S-AI-2, S-AI-2b).
/// By default a glazed vase (`DemoModel.vase`) on a low cabinet in the corner of a room, optionally
/// with a book beside it, a bottle in front of it and a hand resting on it. `Subject` swaps the vase
/// for small things on the cabinet (a ring box, a wallet, a cup, a figurine) or large ones on the
/// floor (a chair in the open, a sofa against the wall; the cabinet then stands aside). Every triangle
/// knows its part, so the scene renders LiDAR-like depth, perfect instance masks and shaded colour
/// pictures (for Vision on Apple platforms) from any camera.
public struct SyntheticTabletop: Sendable {
    public enum Part: UInt8, CaseIterable, Sendable {
        case object, book, bottle, hand, sheet, table, room
    }

    /// What the scan is of (`Part.object`).
    public enum Subject: String, CaseIterable, Sendable {
        /// A ring box, 6 × 4 × 5 cm, on the cabinet.
        case ringBox = "ring_box"
        /// A wallet lying flat, 11 × 2 × 9 cm, on the cabinet: the support plane must leave its top.
        case wallet
        /// A cup 8 cm across and 9.5 cm tall, open, on the cabinet.
        case cup
        /// A figurine 8 cm tall (a base, a body, a head) on the cabinet.
        case figurine
        /// The glazed vase, 14 cm across and 25 cm tall, on the cabinet.
        case vase
        /// A chair 46 × 92 × 46 cm on the floor in the open.
        case chair
        /// A sofa 2 × 0.85 × 0.9 m on short feet, its back 5 cm from the wall.
        case sofa

        public enum Size: String, CaseIterable, Sendable {
            /// 3–10 cm, scanned from 20–40 cm.
            case small
            /// 10–80 cm (a vase, a shoe, a backpack), from 0.4–0.8 m.
            case medium
            /// 0.8–2 m (a chair, a sofa, a bike), from 1–2 m, often filling the picture.
            case large
        }

        public var size: Size {
            switch self {
            case .ringBox, .wallet, .cup, .figurine: .small
            case .vase: .medium
            case .chair, .sofa: .large
            }
        }

        public static func of(_ size: Size) -> [Subject] { allCases.filter { $0.size == size } }
    }

    public struct Options: Sendable {
        public var subject: Subject
        public var book: Bool
        /// A bottle 25 cm tall in front of the vase: hides part of it from some keyframes.
        public var bottle: Bool
        /// A fist resting on the vase's shoulder (a person touching the object).
        public var hand: Bool
        /// A strip of card 50 × 12 cm held up 12 cm in front of the vase, hiding its lower half from the front.
        public var sheet: Bool

        public init(subject: Subject = .vase, book: Bool = true, bottle: Bool = false, hand: Bool = false, sheet: Bool = false) {
            self.subject = subject
            self.book = book
            self.bottle = bottle
            self.hand = hand
            self.sheet = sheet
        }
    }

    public let subject: Subject
    /// Metres, Y up; normals everywhere, UVs on the vase (zero elsewhere).
    public let mesh: TriangleMesh
    /// One per triangle.
    public let parts: [Part]
    /// The subject's middle (the cameras' target).
    public let objectCenter: SIMD3<Float>
    /// The subject's box.
    public let objectBounds: BoundingBox
    /// The cabinet's top (world Y).
    public let tableHeight: Float
    /// What the subject stands on (world Y): the cabinet's top, or the floor (0) for large subjects.
    public let supportHeight: Float
    let glaze: RGBAImage
    /// Per triangle: the mean of its vertex normals and its centre's UV (for the pictures).
    let shadingNormals: [SIMD3<Float>]
    let centreUVs: [SIMD2<Float>]

    public init(_ options: Options = Options()) {
        var builder = SceneBuilder()
        let top: Float = 0.75
        let subject = options.subject
        // The room: a 4 × 4 m floor and two walls in a corner.
        builder.grid(origin: SIMD3(-2, 0, -2), u: SIMD3(0, 0, 4), v: SIMD3(4, 0, 0), cell: 0.05, part: .room)
        builder.grid(origin: SIMD3(-2, 0, -1.6), u: SIMD3(4, 0, 0), v: SIMD3(0, 2.4, 0), cell: 0.05, part: .room)
        builder.grid(origin: SIMD3(-1.8, 0, -2), u: SIMD3(0, 2.4, 0), v: SIMD3(0, 0, 4), cell: 0.05, part: .room)
        // The cabinet: in the middle under small and medium subjects, against the back wall by the
        // sofa's right arm when a large subject stands on the floor.
        let cabinet = subject.size == .large
            ? BoundingBox(min: SIMD3(1.15, 0, -1.6), max: SIMD3(1.85, top, -1.1))
            : BoundingBox(min: SIMD3(-0.5, 0, -0.35), max: SIMD3(0.5, top, 0.35))
        builder.box(min: cabinet.min, max: cabinet.max, cell: 0.02, part: .table)
        let base = subject.size == .large ? SIMD3<Float>(0, 0, 0) : SIMD3<Float>(0, top, 0)
        let firstObjectTriangle = builder.parts.count
        Self.build(subject, at: base, into: &builder)
        let objectPoints = (firstObjectTriangle..<builder.parts.count).flatMap { t in
            (0..<3).map { builder.positions[Int(builder.indices[t * 3 + $0])] }
        }
        if options.book {
            if subject.size == .large {
                let c = cabinet.center
                builder.box(min: SIMD3(c.x - 0.11, top, c.z - 0.08), max: SIMD3(c.x + 0.11, top + 0.035, c.z + 0.08), cell: 0.01, part: .book)
            } else {
                builder.box(min: SIMD3(0.14, top, -0.02), max: SIMD3(0.36, top + 0.035, 0.14), cell: 0.01, part: .book)
            }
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
        self.subject = subject
        let bounds = BoundingBox(enclosing: objectPoints)!
        objectBounds = bounds
        objectCenter = subject == .vase ? SIMD3(0, top + 0.12, 0) : bounds.center
        tableHeight = top
        supportHeight = base.y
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

    /// The subject standing on `base` (its footprint's centre).
    private static func build(_ subject: Subject, at base: SIMD3<Float>, into builder: inout SceneBuilder) {
        switch subject {
        case .vase:
            builder.append(DemoModel.vase(), offset: base, part: .object)
        case .ringBox:
            builder.box(min: base + SIMD3(-0.03, 0, -0.025), max: base + SIMD3(0.03, 0.04, 0.025), cell: 0.005, part: .object)
        case .wallet:
            builder.box(min: base + SIMD3(-0.055, 0, -0.045), max: base + SIMD3(0.055, 0.02, 0.045), cell: 0.005, part: .object)
        case .cup:
            // Outer wall, rim, inner wall, inside bottom, outside bottom.
            let outer: Float = 0.04, inner: Float = 0.036, height: Float = 0.095, floor: Float = 0.008
            builder.cylinderWall(base: base, radius: outer, from: 0, to: height, cell: 0.005, outward: true, part: .object)
            builder.annulus(center: base + SIMD3(0, height, 0), outer: outer, inner: inner, facingUp: true, part: .object)
            builder.cylinderWall(base: base, radius: inner, from: floor, to: height, cell: 0.005, outward: false, part: .object)
            builder.disc(center: base + SIMD3(0, floor, 0), radius: inner, facingUp: true, part: .object)
            builder.disc(center: base, radius: outer, facingUp: false, part: .object)
        case .figurine:
            // A round base, a body and a head: 8 cm tall.
            builder.cylinderWall(base: base, radius: 0.025, from: 0, to: 0.008, cell: 0.004, outward: true, part: .object)
            builder.disc(center: base + SIMD3(0, 0.008, 0), radius: 0.025, facingUp: true, part: .object)
            builder.disc(center: base, radius: 0.025, facingUp: false, part: .object)
            builder.cylinderWall(base: base, radius: 0.014, from: 0.008, to: 0.053, cell: 0.004, outward: true, part: .object)
            builder.disc(center: base + SIMD3(0, 0.053, 0), radius: 0.014, facingUp: true, part: .object)
            builder.sphere(center: base + SIMD3(0, 0.065, 0), radius: 0.016, part: .object)
        case .chair:
            // Four legs, the seat and a solid back; it faces +Z.
            for x: Float in [-0.23, 0.19] {
                for z: Float in [-0.23, 0.19] {
                    builder.box(min: base + SIMD3(x, 0, z), max: base + SIMD3(x + 0.04, 0.43, z + 0.04), cell: 0.02, part: .object)
                }
            }
            builder.box(min: base + SIMD3(-0.23, 0.43, -0.23), max: base + SIMD3(0.23, 0.48, 0.23), cell: 0.02, part: .object)
            builder.box(min: base + SIMD3(-0.23, 0.48, -0.23), max: base + SIMD3(0.23, 0.92, -0.19), cell: 0.02, part: .object)
        case .sofa:
            // Against the back wall (z = −1.6), 5 cm off it: four feet, the base, the back, two arms.
            let back: Float = -1.55, front: Float = -0.65
            for x: Float in [-0.95, 0.89] {
                for z: Float in [back + 0.05, front - 0.11] {
                    builder.box(min: SIMD3(x, 0, z), max: SIMD3(x + 0.06, 0.1, z + 0.06), cell: 0.03, part: .object)
                }
            }
            builder.box(min: SIMD3(-1, 0.1, back), max: SIMD3(1, 0.45, front), cell: 0.04, part: .object)
            builder.box(min: SIMD3(-1, 0.45, back), max: SIMD3(1, 0.85, back + 0.22), cell: 0.04, part: .object)
            for x: Float in [-1, 0.84] {
                builder.box(min: SIMD3(x, 0.45, back + 0.22), max: SIMD3(x + 0.16, 0.65, front), cell: 0.04, part: .object)
            }
        }
    }

    // MARK: Cameras

    /// Keyframe poses on rings around `target`: `perRing` cameras at `radius` (horizontal) for each
    /// height above it. `portrait` turns each camera a quarter about its axis, as a phone held upright
    /// records (the keyframe's top is then the world's left: `KeyframeOrientation.right`).
    public static func orbit(around target: SIMD3<Float>, radius: Float, heights: [Float], perRing: Int, portrait: Bool = false) -> [RigidTransform] {
        heights.enumerated().flatMap { ring, height in
            SyntheticScene.orbit(target: target, radius: radius, height: height, count: perRing, startAngle: Float(ring) * 0.37)
                .map { portrait ? upright($0) : $0 }
        }
    }

    /// Part of an orbit: `perRing` cameras from angle `from` to `to` (radians; 0 is +X, π/2 is +Z)
    /// for each height, looking at `target`. A sofa against a wall is scanned so, from the front.
    public static func arc(
        around target: SIMD3<Float>, radius: Float, heights: [Float], from: Float, to: Float, perRing: Int, portrait: Bool = false
    ) -> [RigidTransform] {
        heights.flatMap { height in
            (0..<perRing).map { i in
                let angle = from + (to - from) * Float(i) / Float(max(1, perRing - 1))
                let eye = target + SIMD3(radius * cosf(angle), height, radius * sinf(angle))
                let pose = RigidTransform.lookAt(eye: eye, target: target)
                return portrait ? upright(pose) : pose
            }
        }
    }

    /// The camera turned a quarter about its axis (a phone held upright).
    public static func upright(_ pose: RigidTransform) -> RigidTransform {
        let (x, y, z) = pose.columns
        return RigidTransform(columns: (-y, x, z), translation: pose.translation)
    }

    /// How someone scans this subject in Quick LiDAR: three rings 20–40 cm around a small thing,
    /// 0.6 m around the vase, 1.3–1.6 m around the chair; two arcs in front of the sofa, 1.7 m away
    /// (the wall is behind it). `perRing` keyframes a ring.
    public func objectScan(perRing: Int = 12, portrait: Bool = false) -> [RigidTransform] {
        switch subject.size {
        case .small:
            Self.orbit(around: objectCenter, radius: 0.24, heights: [0.06, 0.14, 0.22], perRing: perRing, portrait: portrait)
        case .medium:
            Self.orbit(around: objectCenter, radius: 0.55, heights: [0.12, 0.3, 0.5], perRing: perRing, portrait: portrait)
        case .large where subject == .sofa:
            Self.arc(around: objectCenter, radius: 1.7, heights: [0.35, 0.75], from: 0.45, to: .pi - 0.45, perRing: perRing * 3 / 2, portrait: portrait)
        case .large:
            Self.orbit(around: objectCenter, radius: 1.3, heights: [0.25, 0.55, 0.85], perRing: perRing, portrait: portrait)
        }
    }

    /// Where `objectScan` is fused (as «Обмежити» would crop it): the cabinet's top round a small or
    /// medium subject; a large one on the floor with the floor and the walls near it.
    public var scanBounds: FusionBounds {
        switch subject.size {
        case .small, .medium: FusionBounds(min: SIMD3(-0.3, 0.6, -0.25), max: SIMD3(0.4, 1.1, 0.25))
        case .large where subject == .sofa: FusionBounds(min: SIMD3(-1.5, -0.1, -1.7), max: SIMD3(1.9, 1.3, -0.2))
        case .large: FusionBounds(min: SIMD3(-1, -0.1, -1), max: SIMD3(1, 1.2, 1))
        }
    }

    /// A close pass along the subject's front (+Z) side, 0.6 m from it and 15 cm above its top, each
    /// keyframe looking at the part in front of it: a large subject is then only partly in view.
    public func closeSweep(count: Int) -> [RigidTransform] {
        let front = objectBounds.max.z + 0.6, height = objectBounds.max.y + 0.15
        let inset = min(0.15, objectBounds.size.x / 4)
        let direction = SIMD3(0, objectCenter.y - height, objectCenter.z - front)
        return Self.sweep(
            from: SIMD3(objectBounds.min.x + inset, height, front), to: SIMD3(objectBounds.max.x - inset, height, front),
            looking: direction, count: count)
    }

    /// A room scan from a few steps back: 2.4 m in front of the subject, the camera steps 0.6 m sideways
    /// while it pans ±34° across the wall behind it. The subject stays in view, but always from the front.
    public func wallPan(count: Int) -> [RigidTransform] {
        let c = objectCenter
        return Self.roomWalk(
            from: SIMD3(c.x - 0.3, 1.45, c.z + 2.4), to: SIMD3(c.x + 0.3, 1.45, c.z + 2.4),
            fromYaw: -.pi / 2 - 0.6, toYaw: -.pi / 2 + 0.6, count: count)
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

    /// A room scan on the move: the camera walks from `start` to `end` while it pans from heading
    /// `fromYaw` to `toYaw` (radians; 0 looks along +X, −π/2 at the back wall), `pitch` below the horizon.
    public static func roomWalk(
        from start: SIMD3<Float>, to end: SIMD3<Float>, fromYaw: Float, toYaw: Float, count: Int, pitch: Float = 0.3
    ) -> [RigidTransform] {
        (0..<count).map { i in
            let t = Float(i) / Float(max(1, count - 1))
            let yaw = fromYaw + (toYaw - fromYaw) * t
            let eye = start + (end - start) * t
            let direction = SIMD3(cosf(pitch) * cosf(yaw), -sinf(pitch), cosf(pitch) * sinf(yaw))
            return RigidTransform.lookAt(eye: eye, target: eye + direction)
        }
    }

    /// Writes a Quick LiDAR capture of the scene into `captureDirectory` (`LidarCaptureFormat`): every
    /// pose a keyframe, with its LiDAR depth and the colour camera's intrinsics. The keyframe pictures
    /// are not written (the cleanup's replay reads saved masks, not pictures). For tests and
    /// `lidarka-cleanup --synthetic --lab-run-out`.
    public func writeCapture(poses: [RigidTransform], to captureDirectory: URL, bounds: FusionBounds? = nil, voxelSize: Float = 0.01) throws {
        let depth = CameraIntrinsics.lidarDepth, colour = CameraIntrinsics.wideColor
        let writer = try LidarCaptureWriter(captureDirectory: captureDirectory, info: LidarSessionInfo(
            depthWidth: depth.width, depthHeight: depth.height, imageWidth: colour.width, imageHeight: colour.height,
            voxelSize: voxelSize, detail: .normal, bounds: bounds))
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

    /// A perfect segmentation: each part's instance label (absent parts are background) and the people
    /// channel. `spill` grows the subject's label that many pixels onto whatever is around it, as
    /// Vision's soft edges and contact shadows do.
    public func mask(
        intrinsics: CameraIntrinsics, cameraToWorld pose: RigidTransform,
        labels: [Part: UInt8] = [.object: 1, .book: 2, .bottle: 3, .hand: 1, .sheet: 4], people: Set<Part> = [.hand], spill: Int = 0
    ) -> ObjectMask {
        let raster = MeshRasterizer.render(mesh, cameraToWorld: pose, intrinsics: intrinsics)
        let partOf = raster.triangle.map { $0 >= 0 ? parts[Int($0)] : nil }
        var instances = partOf.map { part in part.flatMap { labels[$0] } ?? 0 }
        if spill > 0, let label = labels[.object] {
            let width = intrinsics.width, height = intrinsics.height
            let object = instances.map { $0 == label }
            for y in 0..<height {
                for x in 0..<width where !object[y * width + x] {
                    search: for dy in -spill...spill {
                        for dx in -spill...spill where dx * dx + dy * dy <= spill * spill {
                            let sx = x + dx, sy = y + dy
                            if sx >= 0, sy >= 0, sx < width, sy < height, object[sy * width + sx] {
                                instances[y * width + x] = label
                                break search
                            }
                        }
                    }
                }
            }
        }
        let person = people.isEmpty ? nil : partOf.map { part -> UInt8 in part.map { people.contains($0) } == true ? 255 : 0 }
        return ObjectMask(width: intrinsics.width, height: intrinsics.height, instances: instances, people: person)!
    }

    /// A shaded colour picture: the subject (the glazed vase; red velvet, black leather, white china
    /// with a blue band, green patina, dark wood, blue fabric), a wooden cabinet, soft contact shadows
    /// around the subject's foot, a blue book, a green bottle, a skin-coloured hand, a grey carpet and
    /// off-white walls.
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
                    base = subjectColour(at: point, triangle: triangle)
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
                    if normal.y > 0.9, subject.size != .large { base *= contactShadow(at: point) }
                case .room:
                    let floor = point.y < 0.001 && normal.y > 0.9
                    base = floor ? SIMD3(146, 146, 140) : SIMD3(226, 222, 212)
                    if floor, subject.size == .large { base *= contactShadow(at: point) }
                }
                let lit = 0.38 + 0.62 * max(0, dot(normal, light))
                let colour = pointwiseMin(base * lit, SIMD3(repeating: 255))
                image.setTexel(x, y, SIMD3(UInt8(colour.x), UInt8(colour.y), UInt8(colour.z)))
            }
        }
        return image
    }

    func subjectColour(at point: SIMD3<Float>, triangle: Int) -> SIMD3<Float> {
        let height = point.y - supportHeight
        switch subject {
        case .vase: return SIMD3<Float>(glaze.color(atUV: centreUVs[triangle]))
        case .ringBox: return SIMD3(128, 28, 40)
        case .wallet: return SIMD3(40, 38, 42)
        case .cup: return height > 0.045 && height < 0.06 ? SIMD3(40, 84, 170) : SIMD3(236, 234, 228)
        case .figurine: return SIMD3(64, 124, 116)
        case .chair: return SIMD3<Float>(104, 66, 40) * (0.9 + 0.1 * sinf(point.y * 60 + point.x * 20))
        case .sofa: return SIMD3(78, 104, 136)
        }
    }

    /// Darker near the subject's foot on what it stands on: a soft contact shadow.
    func contactShadow(at point: SIMD3<Float>) -> Float {
        let distance: Float
        if subject == .vase {
            distance = (point.x * point.x + point.z * point.z).squareRoot() - 0.04
        } else {
            let dx = max(objectBounds.min.x - point.x, 0, point.x - objectBounds.max.x)
            let dz = max(objectBounds.min.z - point.z, 0, point.z - objectBounds.max.z)
            distance = (dx * dx + dz * dz).squareRoot()
        }
        let reach: Float = subject.size == .large ? 0.08 : 0.035
        return 1 - 0.45 * expf(-max(0, distance) / reach)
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

    /// Per triangle of `mesh`: whether any of `poses` sees it (covers a pixel of a `intrinsics` picture).
    /// The share of the subject a cleanup kept counts these: faces hidden inside the furniture (a
    /// sofa's back resting on its base) were never scanned.
    public func seen(from poses: [RigidTransform], intrinsics: CameraIntrinsics) -> [Bool] {
        var seen = [Bool](repeating: false, count: mesh.triangleCount)
        for pose in poses {
            for t in MeshRasterizer.render(mesh, cameraToWorld: pose, intrinsics: intrinsics).triangle where t >= 0 {
                seen[Int(t)] = true
            }
        }
        return seen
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

    static let segments = 48

    func rim(_ center: SIMD3<Float>, _ radius: Float, _ segment: Int) -> SIMD3<Float> {
        let angle = 2 * Float.pi * Float(segment) / Float(Self.segments)
        return center + SIMD3(radius * cosf(angle), 0, radius * sinf(angle))
    }

    /// A cylinder's side about the vertical through `base`, from height `from` to `to`; its normals
    /// point away from the axis (`outward`) or towards it (a cup's inside).
    mutating func cylinderWall(
        base: SIMD3<Float>, radius: Float, from: Float, to: Float, cell: Float, outward: Bool, part: SyntheticTabletop.Part
    ) {
        let rings = max(1, Int(((to - from) / cell).rounded()))
        let first = UInt32(positions.count)
        for ring in 0...rings {
            let y = from + (to - from) * Float(ring) / Float(rings)
            for segment in 0...Self.segments {
                let point = rim(base + SIMD3(0, y, 0), radius, segment)
                let radial = normalized(SIMD3(point.x - base.x, 0, point.z - base.z))
                positions.append(point)
                normals.append(outward ? radial : -radial)
                uvs.append(.zero)
            }
        }
        let row = UInt32(Self.segments + 1)
        for ring in 0..<UInt32(rings) {
            for segment in 0..<UInt32(Self.segments) {
                let a0 = first + ring * row + segment, b0 = a0 + 1, a1 = a0 + row, b1 = a1 + 1
                // (θ0, y0), (θ0, y1), (θ1, y1) turns counter-clockwise seen from outside.
                indices += outward ? [a0, a1, b1, a0, b1, b0] : [a0, b1, a1, a0, b0, b1]
                parts += [part, part]
            }
        }
    }

    /// A flat disc in the horizontal plane through `center`.
    mutating func disc(center: SIMD3<Float>, radius: Float, facingUp: Bool, part: SyntheticTabletop.Part) {
        let normal = SIMD3<Float>(0, facingUp ? 1 : -1, 0)
        let middle = UInt32(positions.count)
        positions.append(center)
        normals.append(normal)
        uvs.append(.zero)
        for segment in 0...Self.segments {
            positions.append(rim(center, radius, segment))
            normals.append(normal)
            uvs.append(.zero)
        }
        for segment in 0..<UInt32(Self.segments) {
            let p0 = middle + 1 + segment, p1 = p0 + 1
            indices += facingUp ? [middle, p1, p0] : [middle, p0, p1]
            parts.append(part)
        }
    }

    /// A flat ring in the horizontal plane through `center`.
    mutating func annulus(center: SIMD3<Float>, outer: Float, inner: Float, facingUp: Bool, part: SyntheticTabletop.Part) {
        let normal = SIMD3<Float>(0, facingUp ? 1 : -1, 0)
        let first = UInt32(positions.count)
        for segment in 0...Self.segments {
            positions += [rim(center, inner, segment), rim(center, outer, segment)]
            normals += [normal, normal]
            uvs += [.zero, .zero]
        }
        for segment in 0..<UInt32(Self.segments) {
            let in0 = first + 2 * segment, out0 = in0 + 1, in1 = in0 + 2, out1 = in0 + 3
            indices += facingUp ? [in0, out1, out0, in0, in1, out1] : [in0, out0, out1, in0, out1, in1]
            parts += [part, part]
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
