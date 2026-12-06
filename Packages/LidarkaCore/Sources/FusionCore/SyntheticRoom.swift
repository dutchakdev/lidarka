import Foundation
import MeshCore

/// A furnished room for the space cleanup (spike S-AI-3), the ground truth on Linux and in the Mac's
/// Vision test: a 3.6 × 3 m room 2.5 m tall with a doorway onto a corridor, a skirting board, a
/// picture frame, a table with a box on it, a sofa and, optionally, a person standing by the doorway.
/// Every triangle knows its part, and the structure (floor, ceiling, four walls) its true plane.
///
/// The LiDAR it renders is not perfect, the way a Quick LiDAR room scan is not: the structure waves
/// by up to `waviness` (a smooth bias, the same from every view, like the LiDAR's systematic error),
/// every pixel has Gaussian `noise`, and discs on the floor, a wall and the ceiling return nothing
/// (a black rug, a glossy panel), so the fused scan has holes there; the «window» on the east wall
/// is a no-return patch too large to be a hole worth filling.
public struct SyntheticRoom: Sendable {
    public enum Part: UInt8, CaseIterable, Sendable {
        case floor, ceiling, wall, skirting, frame, table, box, sofa, corridor, person, floater

        /// The room's shell: what the cleanup flattens.
        public var isStructure: Bool { self == .floor || self == .ceiling || self == .wall }
        /// Real things that must stay: furniture, the relief on the walls, the corridor.
        public var isFurniture: Bool { [.skirting, .frame, .table, .box, .sofa, .corridor].contains(self) }
        /// What ARKit's classification would call it (`ARMeshClassification`): coarse, as ARKit is:
        /// the skirting and the frame are «wall», the box on the table «table».
        public var surfaceClass: SurfaceClass {
            switch self {
            case .floor: .floor
            case .ceiling: .ceiling
            case .wall, .skirting, .frame: .wall
            case .table, .box: .table
            case .sofa: .seat
            case .corridor, .person, .floater: .none
            }
        }
    }

    /// A plane of the room's structure: `dot(normal, p) = offset`, the normal into the room.
    public struct Plane: Equatable, Sendable {
        public var part: Part
        public var normal: SIMD3<Float>
        public var offset: Float

        public func distance(_ p: SIMD3<Float>) -> Float { dot(normal, p) - offset }
    }

    /// A patch the LiDAR gets no return from: a disc of `radius` around `centre` on the plane `normal`.
    public struct NoReturn: Equatable, Sendable {
        public var centre: SIMD3<Float>
        public var normal: SIMD3<Float>
        public var radius: Float
        /// A rectangle (half sizes along the plane's two axes) instead of a disc when set.
        public var halfSize: SIMD2<Float>?

        public var area: Float { halfSize.map { 4 * $0.x * $0.y } ?? .pi * radius * radius }

        func contains(_ p: SIMD3<Float>) -> Bool {
            let offset = p - centre
            guard abs(dot(offset, normal)) < 0.03 else { return false }
            if let halfSize {
                let (u, v) = SyntheticRoom.planeAxes(normal)
                return abs(dot(offset, u)) <= halfSize.x && abs(dot(offset, v)) <= halfSize.y
            }
            return length(offset - dot(offset, normal) * normal) <= radius
        }
    }

    public struct Options: Sendable {
        public var person: Bool
        /// The structure's smooth bias, metres (peak).
        public var waviness: Float
        /// Per-pixel Gaussian noise, metres.
        public var noise: Float
        /// The no-return discs (holes) and the «window».
        public var holes: Bool

        public init(person: Bool = true, waviness: Float = 0.009, noise: Float = 0.004, holes: Bool = true) {
            self.person = person
            self.waviness = waviness
            self.noise = noise
            self.holes = holes
        }
    }

    public static let size = SIMD3<Float>(3.6, 2.5, 3.0)
    public static let doorway = (x: Float(0.4)...Float(1.3), top: Float(2.05))
    /// The skirting board on the west wall: proud of it by this much, this tall.
    public static let skirting = (proud: Float(0.015), height: Float(0.08))
    /// The picture frame on the east wall: proud of it by this much.
    public static let frameProud: Float = 0.025

    public let options: Options
    /// Metres, Y up; with the person when `options.person`.
    public let mesh: TriangleMesh
    /// One per triangle of `mesh`.
    public let parts: [Part]
    /// The room without the person (frames where they are away).
    public let emptyMesh: TriangleMesh
    public let emptyParts: [Part]
    /// Floor, ceiling and the four walls.
    public let planes: [Plane]
    /// Per triangle of `mesh`: its structure plane's index in `planes`, −1 for the rest.
    let planeOf: [Int]
    let emptyPlaneOf: [Int]
    /// The holes the cleanup should fill, then the «window» it should not.
    public let holes: [NoReturn]
    public let window: NoReturn?
    /// Where the person stands (their feet), when there is one.
    public let personPosition: SIMD3<Float>
    let headCentre: SIMD3<Float>

    public init(_ options: Options = Options()) {
        self.options = options
        let w = Self.size.x / 2, h = Self.size.y, d = Self.size.z / 2
        var b = RoomBuilder()
        let planes = [
            Plane(part: .floor, normal: SIMD3(0, 1, 0), offset: 0),
            Plane(part: .ceiling, normal: SIMD3(0, -1, 0), offset: -h),
            Plane(part: .wall, normal: SIMD3(1, 0, 0), offset: -w),  // west, x = −1.8
            Plane(part: .wall, normal: SIMD3(-1, 0, 0), offset: -w),  // east, x = +1.8
            Plane(part: .wall, normal: SIMD3(0, 0, 1), offset: -d),  // north, z = −1.5
            Plane(part: .wall, normal: SIMD3(0, 0, -1), offset: -d),  // south, z = +1.5, the doorway
        ]
        self.planes = planes
        let cell: Float = 0.1
        b.rect(SIMD3(-w, 0, -d), SIMD3(2 * w, 0, 0), SIMD3(0, 0, 2 * d), facing: planes[0].normal, cell: cell, part: .floor, plane: 0)
        b.rect(SIMD3(-w, h, -d), SIMD3(2 * w, 0, 0), SIMD3(0, 0, 2 * d), facing: planes[1].normal, cell: cell, part: .ceiling, plane: 1)
        b.rect(SIMD3(-w, 0, -d), SIMD3(0, h, 0), SIMD3(0, 0, 2 * d), facing: planes[2].normal, cell: cell, part: .wall, plane: 2)
        b.rect(SIMD3(w, 0, -d), SIMD3(0, h, 0), SIMD3(0, 0, 2 * d), facing: planes[3].normal, cell: cell, part: .wall, plane: 3)
        b.rect(SIMD3(-w, 0, -d), SIMD3(2 * w, 0, 0), SIMD3(0, h, 0), facing: planes[4].normal, cell: cell, part: .wall, plane: 4)
        // The south wall around the doorway, its reveals 10 cm deep, the corridor behind.
        let door = Self.doorway
        b.rect(SIMD3(-w, 0, d), SIMD3(door.x.lowerBound + w, 0, 0), SIMD3(0, h, 0), facing: planes[5].normal, cell: cell, part: .wall, plane: 5)
        b.rect(SIMD3(door.x.upperBound, 0, d), SIMD3(w - door.x.upperBound, 0, 0), SIMD3(0, h, 0), facing: planes[5].normal, cell: cell, part: .wall, plane: 5)
        b.rect(SIMD3(door.x.lowerBound, door.top, d), SIMD3(door.x.upperBound - door.x.lowerBound, 0, 0), SIMD3(0, h - door.top, 0), facing: planes[5].normal, cell: cell, part: .wall, plane: 5)
        b.rect(SIMD3(door.x.lowerBound, 0, d), SIMD3(0, door.top, 0), SIMD3(0, 0, 0.1), facing: SIMD3(1, 0, 0), cell: 0.05, part: .corridor)
        b.rect(SIMD3(door.x.upperBound, 0, d), SIMD3(0, door.top, 0), SIMD3(0, 0, 0.1), facing: SIMD3(-1, 0, 0), cell: 0.05, part: .corridor)
        b.rect(SIMD3(door.x.lowerBound, door.top, d), SIMD3(door.x.upperBound - door.x.lowerBound, 0, 0), SIMD3(0, 0, 0.1), facing: SIMD3(0, -1, 0), cell: 0.05, part: .corridor)
        b.rect(SIMD3(door.x.lowerBound, 0, d), SIMD3(door.x.upperBound - door.x.lowerBound, 0, 0), SIMD3(0, 0, 0.1), facing: planes[0].normal, cell: 0.05, part: .floor, plane: 0)  // the threshold
        b.rect(SIMD3(-0.6, 0, d + 0.1), SIMD3(2.6, 0, 0), SIMD3(0, 0, 1.0), facing: SIMD3(0, 1, 0), cell: cell, part: .corridor)
        b.rect(SIMD3(-0.6, 0, d + 1.1), SIMD3(2.6, 0, 0), SIMD3(0, h, 0), facing: SIMD3(0, 0, -1), cell: cell, part: .corridor)
        // The skirting on the west wall: its face and its top.
        let s = Self.skirting
        b.rect(SIMD3(-w + s.proud, 0, -d), SIMD3(0, s.height, 0), SIMD3(0, 0, 2 * d), facing: SIMD3(1, 0, 0), cell: 0.04, part: .skirting)
        b.rect(SIMD3(-w, s.height, -d), SIMD3(s.proud, 0, 0), SIMD3(0, 0, 2 * d), facing: SIMD3(0, 1, 0), cell: 0.04, part: .skirting)
        // The picture frame on the east wall.
        b.box(min: SIMD3(w - Self.frameProud, 1.3, -0.1), max: SIMD3(w, 1.75, 0.5), cell: 0.03, part: .frame, skip: [.positiveX])
        // The table with a box on it; the sofa against the north wall.
        b.box(min: SIMD3(-1.05, 0.71, -0.72), max: SIMD3(0.05, 0.75, -0.08), cell: 0.04, part: .table)
        for (x, z) in [(-1.0, -0.67), (-0.05, -0.67), (-1.0, -0.18), (-0.05, -0.18)] as [(Float, Float)] {
            b.box(min: SIMD3(x - 0.025, 0, z - 0.025), max: SIMD3(x + 0.025, 0.71, z + 0.025), cell: 0.05, part: .table, skip: [.negativeY, .positiveY])
        }
        b.box(min: SIMD3(-0.72, 0.75, -0.5), max: SIMD3(-0.48, 0.91, -0.34), cell: 0.03, part: .box, skip: [.negativeY])
        b.box(min: SIMD3(0.2, 0, -d), max: SIMD3(1.7, 0.45, -0.65), cell: 0.05, part: .sofa, skip: [.negativeY, .negativeZ])
        b.box(min: SIMD3(0.2, 0.45, -d), max: SIMD3(1.7, 0.85, -1.3), cell: 0.05, part: .sofa, skip: [.negativeY, .negativeZ])
        emptyMesh = b.mesh
        emptyParts = b.parts
        emptyPlaneOf = b.planeOf

        // The person, by the doorway, facing the room's middle (−x).
        let feet = SIMD3<Float>(1.1, 0, 0.8)
        personPosition = feet
        headCentre = feet + SIMD3(0, 1.64, 0)
        if options.person {
            b.person(at: feet)
        }
        mesh = b.mesh
        parts = b.parts
        planeOf = b.planeOf

        holes = options.holes ? [
            NoReturn(centre: SIMD3(-0.9, 0, 0.75), normal: SIMD3(0, 1, 0), radius: 0.22),
            NoReturn(centre: SIMD3(-0.9, 1.4, -d), normal: SIMD3(0, 0, 1), radius: 0.14),
            NoReturn(centre: SIMD3(0.3, h, -0.6), normal: SIMD3(0, -1, 0), radius: 0.17),
        ] : []
        window = options.holes ? NoReturn(centre: SIMD3(w, 1.35, -0.95), normal: SIMD3(-1, 0, 0), radius: 0, halfSize: SIMD2(0.45, 0.5)) : nil
    }

    // MARK: Cameras

    /// A room scan: the camera walks a circle of `radius` around the room's middle at eye height,
    /// looking across the room, once per pitch (down at the floor, level, up at the ceiling).
    public static func walk(count perRing: Int = 32, radius: Float = 0.6, eye: Float = 1.5, pitches: [Float] = [-0.75, -0.15, 0.45]) -> [RigidTransform] {
        pitches.enumerated().flatMap { ring, pitch in
            (0..<perRing).map { i -> RigidTransform in
                let angle = 2 * Float.pi * (Float(i) + 0.37 * Float(ring)) / Float(perRing)
                let position = SIMD3(radius * cosf(angle), eye, radius * sinf(angle))
                // Across the room: toward the far side, turned a little so the corners come into view.
                let yaw = angle + .pi + 0.35 * sinf(3 * angle)
                let direction = SIMD3(cosf(pitch) * cosf(yaw), sinf(pitch), cosf(pitch) * sinf(yaw))
                return RigidTransform.lookAt(eye: position, target: position + direction)
            }
        }
    }

    // MARK: Pictures

    /// The structure's bias at a point (metres along the plane's normal, into the room).
    public func bias(at p: SIMD3<Float>) -> Float {
        options.waviness * sinf(7.6 * p.x + 3.1 * p.y + 0.7) * sinf(5.6 * p.z + 2.3 * p.y + 1.3)
    }

    /// LiDAR-like depth: the structure biased, noise, no return from the discs (and nothing past 5 m).
    /// `person` says whether the person is there in this frame.
    public func depthFrame(
        intrinsics: CameraIntrinsics = .lidarDepth, cameraToWorld pose: RigidTransform, person: Bool = true, seed: UInt64 = 1,
        timestamp: Double = 0
    ) -> DepthFrame {
        let withPerson = person && options.person
        let scene = withPerson ? mesh : emptyMesh
        let planeOf = withPerson ? self.planeOf : emptyPlaneOf
        let raster = MeshRasterizer.render(scene, cameraToWorld: pose, intrinsics: intrinsics)
        var random = SplitMix64(seed: seed &* 0x9E37_79B9 &+ 17)
        var depth = raster.depth
        let forward = pose.forward
        for i in 0..<depth.count where depth[i] > 0 {
            let x = Float(i % intrinsics.width), y = Float(i / intrinsics.width)
            let local = intrinsics.unproject(u: x, v: y, depth: depth[i])
            let point = pose.apply(local)
            if holes.contains(where: { $0.contains(point) }) || window?.contains(point) == true || depth[i] > 5 {
                depth[i] = 0
                continue
            }
            var z = depth[i]
            let plane = planeOf[Int(raster.triangle[i])]
            if plane >= 0 {
                // The biased surface along the ray: t = t₀ − w / |n·d|.
                let direction = normalized(pose.rotate(local))
                let along = depth[i] / max(1e-4, dot(direction, forward))
                let facing = max(0.25, abs(dot(planes[plane].normal, direction)))
                z *= (along - bias(at: point) / facing) / along
            }
            if options.noise > 0 { z += options.noise * random.gaussian() }
            depth[i] = max(0, z)
        }
        return DepthFrame(
            intrinsics: intrinsics, cameraToWorld: pose, depth: depth,
            confidence: [UInt8](repeating: DepthFrame.Confidence.high, count: depth.count), timestamp: timestamp)
    }

    /// A perfect person segmentation (`ObjectMask.people`; no instances): 255 where the person is.
    public func personMask(intrinsics: CameraIntrinsics, cameraToWorld pose: RigidTransform, person: Bool = true) -> ObjectMask {
        let withPerson = person && options.person
        let raster = MeshRasterizer.render(withPerson ? mesh : emptyMesh, cameraToWorld: pose, intrinsics: intrinsics)
        let partList = withPerson ? parts : emptyParts
        let people = raster.triangle.map { $0 >= 0 && partList[Int($0)] == .person ? UInt8(255) : 0 }
        return ObjectMask(width: intrinsics.width, height: intrinsics.height, instances: [UInt8](repeating: 0, count: people.count), people: people)!
    }

    /// A shaded colour picture for Vision: wooden table and floor, a grey sofa, off-white walls, a
    /// person in a blue shirt and dark trousers with skin and hair.
    public func colorImage(intrinsics: CameraIntrinsics, cameraToWorld pose: RigidTransform, person: Bool = true) -> RGBAImage {
        let withPerson = person && options.person
        let scene = withPerson ? mesh : emptyMesh
        let partList = withPerson ? parts : emptyParts
        let raster = MeshRasterizer.render(scene, cameraToWorld: pose, intrinsics: intrinsics)
        var image = RGBAImage(width: intrinsics.width, height: intrinsics.height, fill: SIMD3(40, 40, 44))
        let light = normalized(SIMD3<Float>(0.3, 1, 0.45))
        for y in 0..<intrinsics.height {
            for x in 0..<intrinsics.width {
                let index = y * intrinsics.width + x
                let triangle = Int(raster.triangle[index])
                guard triangle >= 0 else { continue }
                let (a, b, c) = scene.triangle(triangle)
                let normal = normalized(cross(b - a, c - a))
                let point = pose.apply(intrinsics.unproject(u: Float(x), v: Float(y), depth: raster.depth[index]))
                var base: SIMD3<Float>
                switch partList[triangle] {
                case .floor:
                    let grain = 0.9 + 0.1 * sinf(point.x * 40 + sinf(point.z * 7) * 2)
                    base = SIMD3<Float>(168, 128, 88) * grain
                case .ceiling: base = SIMD3(236, 236, 232)
                case .wall: base = SIMD3(222, 214, 198)
                case .skirting: base = SIMD3(245, 245, 240)
                case .frame: base = abs(normal.x) > 0.9 ? SIMD3(70, 110, 150) : SIMD3(40, 30, 24)
                case .table:
                    let grain = 0.88 + 0.12 * sinf(point.x * 95 + sinf(point.z * 11) * 2.5)
                    base = SIMD3<Float>(120, 80, 50) * grain
                case .box: base = SIMD3(190, 60, 50)
                case .sofa: base = SIMD3(96, 104, 112)
                case .corridor: base = SIMD3(180, 176, 168)
                case .floater: base = SIMD3(128, 128, 128)
                case .person:
                    if point.y > headCentre.y + 0.035 {
                        base = SIMD3(58, 40, 30)  // hair
                    } else if point.y > 1.45 || (point.y < 0.86 && point.y > 0.74) {
                        base = SIMD3(222, 176, 146)  // face, neck, hands
                    } else if point.y > 0.9 {
                        base = SIMD3(52, 86, 150)  // shirt
                    } else if point.y > 0.07 {
                        base = SIMD3(46, 46, 56)  // trousers
                    } else {
                        base = SIMD3(30, 30, 30)  // shoes
                    }
                }
                let lit = 0.45 + 0.55 * abs(dot(normal, light))
                let colour = pointwiseMin(base * lit, SIMD3(repeating: 255))
                image.setTexel(x, y, SIMD3(UInt8(colour.x), UInt8(colour.y), UInt8(colour.z)))
            }
        }
        return image
    }

    // MARK: A scan of it

    /// A fused scan of the room, as Quick LiDAR would make it.
    public struct Scan: Sendable {
        public var mesh: TriangleMesh
        /// The keyframes: poses and their LiDAR frames (as recorded, the person there or not).
        public var poses: [RigidTransform]
        public var depth: [DepthFrame]
        /// Per keyframe: whether the person was there.
        public var personPresent: [Bool]
        /// The detached debris added after fusion: triangles from this index on (`floaterArea` m²).
        public var floaterStart: Int
        public var floaterArea: Float
        public var voxelSize: Float
    }

    /// Fuses the room from `poses` (every pose a keyframe) at `voxelSize`, the finalize's cleanup and
    /// simplification to `triangles`, then adds `floaters` small pieces of debris in the air (what a
    /// noisy edge or a ghost leaves; the finalize's own cleanup keeps pieces this large).
    /// `personPresent(i)` says whether the person stands there in frame `i`.
    public func scan(
        poses: [RigidTransform], voxelSize: Float = 0.02, triangles: Int = 60_000, depthIntrinsics: CameraIntrinsics = .lidarDepth,
        floaters: Int = 6, personPresent: (Int) -> Bool = { _ in true }
    ) -> Scan {
        let volume = TSDFVolume(parameters: FusionParameters(voxelSize: voxelSize))
        var frames: [DepthFrame] = []
        var present: [Bool] = []
        for (index, pose) in poses.enumerated() {
            let here = personPresent(index)
            let frame = depthFrame(intrinsics: depthIntrinsics, cameraToWorld: pose, person: here, seed: UInt64(index + 1), timestamp: Double(index) * 0.5)
            volume.integrate(frame)
            frames.append(frame)
            present.append(here && options.person)
        }
        let fused = QuickLidarReconstruction.geometry(from: volume.field, options: .init(targetTriangles: triangles, mirrors: nil)).mesh
        // Debris: small closed boxes in the air, away from everything.
        var positions = fused.positions, normals = fused.normals ?? [SIMD3<Float>](repeating: SIMD3(0, 1, 0), count: fused.vertexCount)
        var indices = fused.indices
        var area: Float = 0
        let spots: [SIMD3<Float>] = [SIMD3(-1.2, 1.9, 0.9), SIMD3(0.6, 2.1, 0.2), SIMD3(-0.2, 1.1, 1.1), SIMD3(1.3, 1.9, -0.6), SIMD3(-1.4, 0.4, 0.2), SIMD3(0.9, 1.2, -0.3), SIMD3(-0.5, 2.2, -1.1), SIMD3(0.0, 0.3, 0.7)]
        var debris = RoomBuilder()
        for (i, spot) in spots.prefix(floaters).enumerated() {
            let side: Float = 0.04 + 0.015 * Float(i % 3)
            debris.box(min: spot, max: spot + SIMD3(side, side * 0.8, side * 1.2), cell: side / 2, part: .floater)
            area += 2 * (side * side * 0.8 + side * side * 1.2 + side * 0.8 * side * 1.2)
        }
        let start = fused.triangleCount
        let base = UInt32(positions.count)
        positions += debris.positions
        normals += debris.normals
        indices += debris.indices.map { $0 + base }
        let mesh = (try? TriangleMesh(positions: positions, indices: indices, normals: normals)) ?? fused
        return Scan(mesh: mesh, poses: poses, depth: frames, personPresent: present, floaterStart: start, floaterArea: area, voxelSize: voxelSize)
    }

    /// Writes a scan as Quick LiDAR's raw capture (every frame a keyframe, no pictures) and, when
    /// given, ARKit's classified mesh as `lidar/scene-mesh.*`.
    public func writeCapture(_ scan: Scan, sceneMesh: ClassifiedSceneMesh?, to captureDirectory: URL) throws {
        let colour = CameraIntrinsics.wideColor
        let depth = scan.depth.first?.intrinsics ?? .lidarDepth
        let writer = try LidarCaptureWriter(captureDirectory: captureDirectory, info: LidarSessionInfo(
            depthWidth: depth.width, depthHeight: depth.height, imageWidth: colour.width, imageHeight: colour.height,
            voxelSize: scan.voxelSize, detail: .normal, bounds: nil))
        defer { writer.close() }
        for frame in scan.depth {
            try writer.append(frame, colorIntrinsics: colour, keyframeImage: writer.nextKeyframeName)
        }
        if let sceneMesh { try SceneMeshFormat.write(sceneMesh, captureDirectory: captureDirectory) }
    }

    // MARK: ARKit's mesh, as it would be

    /// What ARKit's scene reconstruction (`.meshWithClassification`) would hand over for this room:
    /// a coarse mesh (`cell` metres), off by up to `positionNoise`, `labelNoise` of its faces mislabelled,
    /// the person meshed as `none` when there, in anchors of about a metre with their own transforms.
    public func classifiedMesh(cell: Float = 0.08, positionNoise: Float = 0.01, labelNoise: Float = 0.05, person: Bool = true, seed: UInt64 = 7) -> ClassifiedSceneMesh {
        var random = SplitMix64(seed: seed)
        let withPerson = person && options.person
        let source = withPerson ? mesh : emptyMesh
        let partList = withPerson ? parts : emptyParts
        // Re-tessellate coarsely: one ARKit face per scene triangle's cell, by sampling the scene's
        // triangles into a grid of `cell` and keeping one triangle per occupied cell and part.
        var anchors: [String: (faces: [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)], classes: [UInt8])] = [:]
        func jitter() -> SIMD3<Float> {
            SIMD3(random.gaussian(), random.gaussian(), random.gaussian()) * (positionNoise / 2)
        }
        for t in 0..<source.triangleCount {
            let (a, b, c) = source.triangle(t)
            // Split large triangles to about `cell`.
            let longest = max(length(b - a), length(c - b), length(a - c))
            let steps = max(1, Int((longest / cell).rounded(.up)))
            for i in 0..<steps {
                for j in 0..<(steps - i) {
                    let s = Float(steps)
                    let p0 = a + (b - a) * (Float(i) / s) + (c - a) * (Float(j) / s)
                    let p1 = a + (b - a) * (Float(i + 1) / s) + (c - a) * (Float(j) / s)
                    let p2 = a + (b - a) * (Float(i) / s) + (c - a) * (Float(j + 1) / s)
                    var triangles = [(p0, p1, p2)]
                    if j + i + 1 < steps {
                        let p3 = a + (b - a) * (Float(i + 1) / s) + (c - a) * (Float(j + 1) / s)
                        triangles.append((p1, p3, p2))
                    }
                    for (q0, q1, q2) in triangles {
                        let centre = (q0 + q1 + q2) / 3
                        let key = "\(Int((centre.x / 1.0).rounded(.down)))/\(Int((centre.z / 1.0).rounded(.down)))"
                        var label = partList[t].surfaceClass.rawValue
                        if Float(random.next() >> 40) / Float(1 << 24) < labelNoise {
                            label = UInt8(random.next() % 8)
                        }
                        anchors[key, default: ([], [])].faces.append((q0 + jitter(), q1 + jitter(), q2 + jitter()))
                        anchors[key, default: ([], [])].classes.append(label)
                    }
                }
            }
        }
        var result: [ClassifiedSceneMesh.Anchor] = []
        for (index, key) in anchors.keys.sorted().enumerated() {
            let entry = anchors[key]!
            // Each anchor has its own frame: a turn about Y and an origin near its faces.
            var centre = SIMD3<Float>.zero
            for face in entry.faces { centre += (face.0 + face.1 + face.2) / 3 }
            centre /= Float(entry.faces.count)
            let yaw = 0.3 * Float(index % 5)
            let transform = RigidTransform(
                columns: (SIMD3(cosf(yaw), 0, -sinf(yaw)), SIMD3(0, 1, 0), SIMD3(sinf(yaw), 0, cosf(yaw))), translation: centre)
            let toLocal = transform.inverse
            var vertices: [SIMD3<Float>] = []
            var faces: [UInt32] = []
            for face in entry.faces {
                let base = UInt32(vertices.count)
                vertices += [toLocal.apply(face.0), toLocal.apply(face.1), toLocal.apply(face.2)]
                faces += [base, base + 1, base + 2]
            }
            result.append(.init(
                identifier: String(format: "00000000-0000-4000-8000-%012d", index), transform: transform,
                vertices: vertices, faces: faces, classes: entry.classes))
        }
        return ClassifiedSceneMesh(anchors: result, time: 12.5)
    }

    // MARK: Ground truth

    /// The part nearest to each point (the centres of a fused mesh's triangles), from the room with the
    /// person; debris is not in the scene (the caller knows its triangles).
    public func nearestParts(to points: [SIMD3<Float>]) -> [Part] {
        let cell: Float = 0.05
        func key(_ p: SIMD3<Float>) -> SIMD3<Int32> { SIMD3(Int32((p.x / cell).rounded(.down)), Int32((p.y / cell).rounded(.down)), Int32((p.z / cell).rounded(.down))) }
        // Sample every triangle densely enough that its nearest sample is within a few centimetres.
        var grid: [SIMD3<Int32>: [(SIMD3<Float>, Part)]] = [:]
        for t in 0..<mesh.triangleCount {
            let (a, b, c) = mesh.triangle(t)
            let longest = max(length(b - a), length(c - b), length(a - c))
            let steps = max(1, Int((longest / 0.02).rounded(.up)))
            for i in 0...steps {
                for j in 0...(steps - i) {
                    let p = a + (b - a) * (Float(i) / Float(steps)) + (c - a) * (Float(j) / Float(steps))
                    grid[key(p), default: []].append((p, parts[t]))
                }
            }
        }
        return points.map { point in
            let home = key(point)
            var best = (distance: Float.infinity, part: Part.wall)
            for reach: Int32 in 1...3 {
                for dz in -reach...reach {
                    for dy in -reach...reach {
                        for dx in -reach...reach {
                            for (sample, part) in grid[home &+ SIMD3(dx, dy, dz)] ?? [] {
                                let distance = length(sample - point)
                                if distance < best.distance { best = (distance, part) }
                            }
                        }
                    }
                }
                if best.distance < cell * Float(reach) { break }
            }
            return best.part
        }
    }

    /// The structure plane a point of the structure lies on (the nearest of those whose part matches).
    public func plane(near point: SIMD3<Float>) -> Plane {
        planes.min { abs($0.distance(point)) < abs($1.distance(point)) }!
    }

    /// Two unit axes in a plane with this normal.
    static func planeAxes(_ normal: SIMD3<Float>) -> (SIMD3<Float>, SIMD3<Float>) {
        var u = cross(SIMD3<Float>(0, 1, 0), normal)
        if length(u) < 1e-4 { u = cross(SIMD3<Float>(1, 0, 0), normal) }
        u = normalized(u)
        return (u, cross(normal, u))
    }
}

/// Appends the room's pieces into one mesh, a part (and a structure plane) per triangle.
struct RoomBuilder {
    enum Face { case positiveX, negativeX, positiveY, negativeY, positiveZ, negativeZ }

    var positions: [SIMD3<Float>] = []
    var normals: [SIMD3<Float>] = []
    var indices: [UInt32] = []
    var parts: [SyntheticRoom.Part] = []
    var planeOf: [Int] = []

    var mesh: TriangleMesh { try! TriangleMesh(positions: positions, indices: indices, normals: normals) }

    /// A rectangle `origin + s·u + t·v`, split into cells, wound to face `facing`.
    mutating func rect(
        _ origin: SIMD3<Float>, _ u: SIMD3<Float>, _ v: SIMD3<Float>, facing: SIMD3<Float>, cell: Float, part: SyntheticRoom.Part, plane: Int = -1
    ) {
        let (u, v) = dot(cross(u, v), facing) >= 0 ? (u, v) : (v, u)
        let nu = max(1, Int((length(u) / cell).rounded())), nv = max(1, Int((length(v) / cell).rounded()))
        let normal = normalized(cross(u, v))
        let base = UInt32(positions.count)
        for j in 0...nv {
            for i in 0...nu {
                positions.append(origin + u * (Float(i) / Float(nu)) + v * (Float(j) / Float(nv)))
                normals.append(normal)
            }
        }
        let row = UInt32(nu + 1)
        for j in 0..<UInt32(nv) {
            for i in 0..<UInt32(nu) {
                let p00 = base + j * row + i, p10 = p00 + 1, p01 = p00 + row, p11 = p01 + 1
                indices += [p00, p10, p11, p00, p11, p01]
                parts += [part, part]
                planeOf += [plane, plane]
            }
        }
    }

    /// An axis-aligned box, faces outwards, without the faces in `skip` (those against something).
    mutating func box(min lo: SIMD3<Float>, max hi: SIMD3<Float>, cell: Float, part: SyntheticRoom.Part, skip: Set<Face> = []) {
        let s = hi - lo
        if !skip.contains(.positiveX) { rect(SIMD3(hi.x, lo.y, lo.z), SIMD3(0, s.y, 0), SIMD3(0, 0, s.z), facing: SIMD3(1, 0, 0), cell: cell, part: part) }
        if !skip.contains(.negativeX) { rect(lo, SIMD3(0, s.y, 0), SIMD3(0, 0, s.z), facing: SIMD3(-1, 0, 0), cell: cell, part: part) }
        if !skip.contains(.positiveY) { rect(SIMD3(lo.x, hi.y, lo.z), SIMD3(s.x, 0, 0), SIMD3(0, 0, s.z), facing: SIMD3(0, 1, 0), cell: cell, part: part) }
        if !skip.contains(.negativeY) { rect(lo, SIMD3(s.x, 0, 0), SIMD3(0, 0, s.z), facing: SIMD3(0, -1, 0), cell: cell, part: part) }
        if !skip.contains(.positiveZ) { rect(SIMD3(lo.x, lo.y, hi.z), SIMD3(s.x, 0, 0), SIMD3(0, s.y, 0), facing: SIMD3(0, 0, 1), cell: cell, part: part) }
        if !skip.contains(.negativeZ) { rect(lo, SIMD3(s.x, 0, 0), SIMD3(0, s.y, 0), facing: SIMD3(0, 0, -1), cell: cell, part: part) }
    }

    /// A UV sphere, faces outwards.
    mutating func sphere(center: SIMD3<Float>, radius: Float, part: SyntheticRoom.Part) {
        let rings = 12, segments = 20
        let base = UInt32(positions.count)
        for ring in 0...rings {
            let theta = Float.pi * Float(ring) / Float(rings)
            for segment in 0...segments {
                let phi = 2 * Float.pi * Float(segment) / Float(segments)
                let n = SIMD3(sinf(theta) * cosf(phi), cosf(theta), sinf(theta) * sinf(phi))
                positions.append(center + n * radius)
                normals.append(n)
            }
        }
        let row = UInt32(segments + 1)
        for ring in 0..<UInt32(rings) {
            for segment in 0..<UInt32(segments) {
                let a = base + ring * row + segment, b = a + 1, c = a + row, d = c + 1
                indices += [a, b, d, a, d, c]
                parts += [part, part]
                planeOf += [-1, -1]
            }
        }
    }

    /// A standing person 1.75 m tall, feet at `feet`, facing −x: legs, hips, torso, arms down, neck, head.
    mutating func person(at feet: SIMD3<Float>) {
        func limb(_ lo: SIMD3<Float>, _ hi: SIMD3<Float>) {
            box(min: feet + lo, max: feet + hi, cell: 0.05, part: .person)
        }
        for side: Float in [-1, 1] {
            let z = side * 0.1
            limb(SIMD3(-0.16, 0, z - 0.05), SIMD3(0.08, 0.07, z + 0.05))  // shoe
            limb(SIMD3(-0.055, 0.07, z - 0.06), SIMD3(0.055, 0.48, z + 0.06))  // shin
            limb(SIMD3(-0.07, 0.48, z - 0.075), SIMD3(0.07, 0.9, z + 0.075))  // thigh
            let arm = side * 0.255
            limb(SIMD3(-0.05, 1.12, arm - 0.045), SIMD3(0.05, 1.44, arm + 0.045))  // upper arm
            limb(SIMD3(-0.045, 0.86, arm - 0.04), SIMD3(0.045, 1.12, arm + 0.04))  // forearm
            sphere(center: feet + SIMD3(0, 0.81, arm), radius: 0.05, part: .person)  // hand
        }
        limb(SIMD3(-0.12, 0.88, -0.19), SIMD3(0.12, 1.02, 0.19))  // hips
        limb(SIMD3(-0.12, 1.0, -0.21), SIMD3(0.12, 1.45, 0.21))  // torso
        limb(SIMD3(-0.05, 1.45, -0.05), SIMD3(0.05, 1.55, 0.05))  // neck
        sphere(center: feet + SIMD3(0, 1.64, 0), radius: 0.11, part: .person)
    }
}
