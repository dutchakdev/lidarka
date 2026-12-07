#if DEBUG || LIDARKA_INTERNAL
import Foundation
import FusionCore
import MeshCore
import ScanCore

/// The screenshot mode's «AI-обробка» (docs/dev/screenshots.md): «Синій диван», a Quick LiDAR scan of
/// a sofa against a wall, and the version AI cleanup cut out of it, current. Both come from the
/// synthetic room the cleanup's own tests use (`SyntheticTabletop`, `.sofa`): the scan is what its
/// keyframes saw, and the cut-out is the app's own `ObjectCleanup` on it. Only Vision is a stand-in
/// (it does not run in the Simulator): the scene's own instance masks. So the sheet's numbers
/// (`AICleanupSummary`) are that run's, not made up. The library has this scan only on the AI
/// routes (`ScreenshotFixture.Route.showsAICleanup`): the other screens stay as they were.
enum FixtureAICleanup {
    static let sofaID = UUID(uuidString: "5C4E0009-0000-4000-8000-00000000F1A5")!

    static func name(_ language: FixtureLibrary.Language) -> String { language == .uk ? "Синій диван" : "Blue sofa" }

    /// Seconds before `ScreenshotFixture.now`: the scan this afternoon, its AI version minutes ago.
    static let age: TimeInterval = 2 * 3_600 + 40 * 60
    static let aiAge: TimeInterval = 6 * 60
    /// Quick LiDAR's raw data: keyframes and the depth stream (sparse files).
    static let keyframes = 64
    static let keyframeBytes: Int64 = 1_210_000
    static let depthBytes: Int64 = 236_000_000
    /// «Відповідність LiDAR ±6 мм»: Quick LiDAR's own number, kept by the AI version.
    static let lidarMatch: Double = 6
    /// The fabric texture's side.
    static let textureSide = 1024

    /// What the run made: the two models' files and numbers, and the cleanup's report.
    struct Made: Codable {
        var original: Facts
        var cutOut: Facts
        var report: ObjectCleanup.Report
    }

    struct Facts: Codable {
        var triangles: Int
        var dimensions: [Double]
        var textureSize: Int?

        init(_ mesh: TriangleMesh) {
            triangles = mesh.triangleCount
            let size = mesh.bounds?.size ?? .zero
            dimensions = [size.x, size.y, size.z].map { Double($0) * 1_000 }
            textureSize = mesh.material?.baseColorTexture?.maxPixelSide
        }

        var millimetres: Dimensions { Dimensions(x: dimensions[0], y: dimensions[1], z: dimensions[2]) }
    }

    /// Writes the scan into the library folder `root` and returns the run the sheet shows.
    static func seed(in root: URL, device: CaptureDevice, language: FixtureLibrary.Language) throws -> AICleanupResult {
        let files = try FixtureAssets().cached(["sofa-original.usdz", "sofa-ai.usdz", "sofa.json", "sofa.jpg"]) {
            let run = try clean()
            let made = Made(original: Facts(run.original), cutOut: Facts(run.cutOut), report: run.report)
            let thumbnail = FixtureRenderer.render([part(run.cutOut)], view: thumbnailView, style: .shaded)
            guard let picture = ImageCoding.cgImage(thumbnail), let jpeg = ImageCoding.encode(picture, as: .jpeg, quality: 0.86) else {
                throw CocoaError(.fileWriteUnknown)
            }
            return [
                try USDZWriter.archive(run.original, name: "sofa", baseName: "sofa"),
                try USDZWriter.archive(run.cutOut, name: "sofa", baseName: "sofa"),
                try JSONEncoder().encode(made),
                jpeg,
            ]
        }
        let made = try JSONDecoder().decode(Made.self, from: files[2])

        let now = ScreenshotFixture.now
        let created = now.addingTimeInterval(-age)
        var manifest = ScanManifest(
            id: sofaID, name: name(language), createdAt: created, mode: .quickLidar, device: device, status: .ready,
            capture: CaptureStats(frames: keyframes, passes: 1, durationSeconds: 96))
        let bundle = try ScanBundle.create(in: root, manifest: manifest)

        // The raw data AI cleanup reads (`capture/lidar/session.json`), its keyframes and depth.
        let writer = try LidarCaptureWriter(captureDirectory: bundle.captureURL, info: LidarSessionInfo(
            depthWidth: 256, depthHeight: 192, imageWidth: 1920, imageHeight: 1440,
            voxelSize: QuickLidarPolicy.voxelSize(detail: .normal, distance: 1.7), detail: .normal))
        writer.close()
        try FixtureLibrary.sparseFile(
            at: writer.lidarDirectory.appending(path: LidarCaptureFormat.depthFile), bytes: depthBytes)
        for index in 1...keyframes {
            try FixtureLibrary.sparseFile(
                at: writer.imagesDirectory.appending(path: LidarCaptureFormat.keyframeName(index)), bytes: keyframeBytes)
        }
        try files[3].write(to: bundle.thumbnailURL)

        let original = ModelEntry(
            path: bundle.newModelPath(quality: .onDevice, fileExtension: "usdz", existing: []), quality: .onDevice,
            pipelineVersion: "lidar-tsdf-1", createdAt: created.addingTimeInterval(40), triangles: made.original.triangles,
            dimensionsMillimetres: made.original.millimetres, accuracyMillimetres: lidarMatch,
            textureSize: made.original.textureSize)
        let cutOut = ModelEntry(
            path: bundle.newModelPath(quality: .onDevice, fileExtension: "usdz", existing: [original]), quality: .onDevice,
            pipelineVersion: original.pipelineVersion(after: .aiObject), createdAt: now.addingTimeInterval(-aiAge),
            triangles: made.cutOut.triangles, dimensionsMillimetres: made.cutOut.millimetres,
            accuracyMillimetres: original.accuracyMillimetres, textureSize: made.cutOut.textureSize)
        try files[0].write(to: bundle.url(of: original))
        try files[1].write(to: bundle.url(of: cutOut))
        manifest.models = [original, cutOut]
        manifest.currentModelPath = cutOut.path
        try bundle.write(manifest)

        return AICleanupResult(summary: AICleanupSummary(object: made.report), saved: cutOut)
    }

    // MARK: The run

    /// The scan's keyframes: Quick LiDAR's arcs in front of the sofa (`SyntheticTabletop.objectScan`).
    static func poses(_ scene: SyntheticTabletop) -> [RigidTransform] { scene.objectScan(perRing: 8) }
    /// Vision's masks come at the LiDAR's grid.
    static let maskCamera = CameraIntrinsics.wideColor.scaled(toWidth: 256, height: 192)

    /// The scan (the room as its keyframes saw it) and «Вирізати предмет» on it, as the app runs it
    /// (`ObjectCleanup.clean`, default options), with the scene's instance masks for Vision's.
    static func clean() throws -> (original: TriangleMesh, cutOut: TriangleMesh, report: ObjectCleanup.Report) {
        let scene = SyntheticTabletop(.init(subject: .sofa))
        let cameras = Self.poses(scene)
        let original = try seen(scene, from: cameras)
        let views = cameras.map { pose in
            ObjectCleanupView(cameraToWorld: pose, intrinsics: .wideColor, mask: scene.mask(intrinsics: maskCamera, cameraToWorld: pose))
        }
        let result = ObjectCleanup.clean(original, views: views)
        // As the app's runner decides it: an object, so «Вирізати предмет» is what would have run.
        let route = AIProcessingKind.decide(mesh: original, views: views, result: result).kind
        guard result.report.outcome == .kept, result.mesh.triangleCount > 0, route == .object else {
            ScreenshotFixture.logger.error(
                "screenshots: the sofa's cleanup: \(result.report.outcome.rawValue, privacy: .public), route \(route.rawValue, privacy: .public)")
            throw CocoaError(.fileWriteUnknown)
        }
        return (original, try fabric(result.mesh), result.report)
    }

    /// The scene's triangles some keyframe saw: what Quick LiDAR would have of the room.
    static func seen(_ scene: SyntheticTabletop, from poses: [RigidTransform]) throws -> TriangleMesh {
        let seen = scene.seen(from: poses, intrinsics: maskCamera)
        var indices: [UInt32] = []
        for t in 0..<scene.mesh.triangleCount where seen[t] {
            indices += [scene.mesh.indices[t * 3], scene.mesh.indices[t * 3 + 1], scene.mesh.indices[t * 3 + 2]]
        }
        return try TriangleMesh(positions: scene.mesh.positions, indices: indices, normals: scene.mesh.normals).compacted()
    }

    /// The cut-out with a blue fabric texture (the scene's sofa colour), mapped flat onto each face.
    static func fabric(_ mesh: TriangleMesh) throws -> TriangleMesh {
        let bounds = mesh.bounds ?? BoundingBox(min: .zero, max: .one)
        let extent = max(bounds.size.x, bounds.size.y, bounds.size.z, 0.001)
        let normals = mesh.normals ?? [SIMD3<Float>](repeating: SIMD3(0, 1, 0), count: mesh.vertexCount)
        let uvs = zip(mesh.positions, normals).map { position, normal -> SIMD2<Float> in
            let p = (position - bounds.min) / extent
            let n = SIMD3(abs(normal.x), abs(normal.y), abs(normal.z))
            if n.x >= n.y, n.x >= n.z { return SIMD2(p.z, p.y) }
            if n.y >= n.z { return SIMD2(p.x, p.z) }
            return SIMD2(p.x, p.y)
        }
        guard let picture = ImageCoding.cgImage(fabricImage()), let png = ImageCoding.encode(picture, as: .png) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let texture = try MeshTexture(data: png, format: .png, pixelWidth: textureSide, pixelHeight: textureSide)
        return try TriangleMesh(
            positions: mesh.positions, indices: mesh.indices, normals: mesh.normals, uvs: uvs,
            material: MeshMaterial(name: "sofa", baseColorTexture: texture))
    }

    /// A woven blue: the scene's sofa colour with a fine weave and a little grain.
    static func fabricImage() -> RGBAImage {
        let side = textureSide
        var pixels = [UInt8](repeating: 255, count: side * side * 4)
        let base = SIMD3<Float>(78, 104, 136)
        for y in 0..<side {
            for x in 0..<side {
                let weave: Float = ((x / 2 + y / 2) % 2 == 0) ? 1.04 : 0.95
                let column: UInt32 = UInt32(truncatingIfNeeded: x) &* 0x9E37_79B1
                var hash: UInt32 = column ^ (UInt32(truncatingIfNeeded: y) &* 0x85EB_CA77)
                hash ^= hash >> 15
                hash &*= 0xC2B2_AE3D
                hash ^= hash >> 13
                let grain = 0.94 + 0.12 * Float(hash % 1_000) / 1_000
                let colour = pointwiseMin(base * weave * grain, SIMD3(repeating: 255))
                let offset = (y * side + x) * 4
                pixels[offset] = UInt8(colour.x)
                pixels[offset + 1] = UInt8(colour.y)
                pixels[offset + 2] = UInt8(colour.z)
            }
        }
        return RGBAImage(width: side, height: side, pixels: pixels)!  // the size matches by construction
    }

    // MARK: The card

    static let thumbnailView = FixtureRenderer.View(yaw: 28, pitch: 16, height: 0.42, width: 0.8)

    /// The cut-out sofa for the library card, in its colour.
    static func part(_ mesh: TriangleMesh) -> FixturePart {
        var part = FixturePart(material: .clay([0.33, 0.43, 0.56], shine: 0.1))
        part.positions = mesh.positions
        part.normals = mesh.normals ?? []
        part.indices = mesh.indices
        return part
    }
}
#endif
