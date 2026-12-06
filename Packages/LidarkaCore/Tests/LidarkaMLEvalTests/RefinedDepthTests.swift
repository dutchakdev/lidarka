import Foundation
import FusionCore
import MeshCore
import Testing
@testable import LidarkaMLEval

/// A synthetic capture (LiDAR frames 256×192, keyframes every third frame) and refined depth for its
/// keyframes at 336×252, both rendered from the same analytic scene: what refine.py would write if the
/// model were perfect.
struct SyntheticRefinedCapture {
    // A ball on a table top (finite, so the far floor does not fill the volume).
    static let scene = SyntheticScene([.sphere(center: SIMD3(0, 1, 0), radius: 0.2), .box(min: SIMD3(-0.5, 0.7, -0.5), max: SIMD3(0.5, 0.78, 0.5))])
    static let refinedWidth = 336, refinedHeight = 252

    let capture: URL
    let refined: URL
    let reader: LidarCaptureReader

    init(frames: Int = 9, intrinsics: ((CameraIntrinsics) -> [Float])? = nil) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("lidarka-ml-eval-\(UUID().uuidString)", isDirectory: true)
        capture = root.appendingPathComponent("capture", isDirectory: true)
        refined = root.appendingPathComponent("refined", isDirectory: true)
        try FileManager.default.createDirectory(at: refined.appendingPathComponent("depth"), withIntermediateDirectories: true)
        let info = LidarSessionInfo(depthWidth: 256, depthHeight: 192, imageWidth: 1920, imageHeight: 1440, voxelSize: 0.01, detail: .normal)
        let writer = try LidarCaptureWriter(captureDirectory: capture, info: info)
        var entries: [RefinedDepthManifest.Frame] = []
        let poses = SyntheticScene.orbit(target: SIMD3(0, 1, 0), radius: 0.8, height: 0.3, count: frames)
        for (i, pose) in poses.enumerated() {
            let frame = Self.scene.depthFrame(intrinsics: .lidarDepth, cameraToWorld: pose, timestamp: Double(i) * 0.1)
            let name: String? = i % 3 == 0 ? writer.nextKeyframeName : nil
            let record = try writer.append(frame, colorIntrinsics: .wideColor, keyframeImage: name)
            guard let name else { continue }
            let scaled = CameraIntrinsics.wideColor.scaled(toWidth: Self.refinedWidth, height: Self.refinedHeight)
            let depth = Self.scene.depthFrame(intrinsics: scaled, cameraToWorld: pose)
            let file = "depth/" + name.replacingOccurrences(of: ".jpg", with: ".bin")
            try LidarCaptureFormat.encodeDepth(depth).write(to: refined.appendingPathComponent(file))
            entries.append(.init(
                index: record.index, keyframe: "images/" + name, depthFile: file, pose: record.pose,
                intrinsics: intrinsics?(scaled) ?? [scaled.fx, scaled.fy, scaled.cx, scaled.cy],
                seconds: 0.5, agreement: .init(medianSignedCm: 2)))
        }
        writer.close()
        let manifest = RefinedDepthManifest(width: Self.refinedWidth, height: Self.refinedHeight, model: .init(name: "synthetic"), frames: entries)
        try JSONEncoder().encode(manifest).write(to: refined.appendingPathComponent(RefinedDepthManifest.fileName))
        reader = try LidarCaptureReader(captureDirectory: capture)
    }
}

@Suite("S-AI-1 evaluation: refined depth input")
struct RefinedDepthTests {
    @Test func aRefinedSetReadsBackAndMatchesItsCapture() throws {
        let synthetic = try SyntheticRefinedCapture()
        let set = try RefinedDepthSet(directory: synthetic.refined)
        #expect(set.frames.count == 3)
        #expect(set.frames.map(\.name) == ["kf-000001", "kf-000002", "kf-000003"])
        try set.validate(against: synthetic.reader)

        let entry = set.frames[1]
        let frame = try set.depthFrame(entry)
        let record = try #require(synthetic.reader.records.first { $0.index == entry.index })
        #expect(frame.width == 336 && frame.height == 252)
        #expect(frame.intrinsics == set.expectedIntrinsics(for: record, info: synthetic.reader.info))
        #expect(frame.cameraToWorld == record.cameraToWorld)
        let truth = SyntheticRefinedCapture.scene.depthFrame(intrinsics: frame.intrinsics, cameraToWorld: frame.cameraToWorld)
        for i in stride(from: 0, to: frame.depth.count, by: 97) where truth.depth[i] > 0 && truth.depth[i] < 60 {
            #expect(abs(frame.depth[i] - truth.depth[i]) <= 0.0006)
        }
        #expect(frame.confidence?.allSatisfy { $0 == DepthFrame.Confidence.high } == true)
    }

    /// A refined pixel and the LiDAR pixel at the same spot see the same point: the half-pixel shift
    /// of `CameraIntrinsics.scaled` is what makes the two grids line up.
    @Test func refinedAndLidarPixelsSeeTheSamePoints() throws {
        let synthetic = try SyntheticRefinedCapture()
        let set = try RefinedDepthSet(directory: synthetic.refined)
        let handle = try FileHandle(forReadingFrom: synthetic.reader.lidarDirectory.appendingPathComponent(LidarCaptureFormat.depthFile))
        defer { try? handle.close() }
        var checked = 0
        for entry in set.frames {
            let record = try #require(synthetic.reader.records.first { $0.index == entry.index })
            let lidar = try #require(synthetic.reader.depthFrame(record, handle: handle))
            let refined = try set.depthFrame(entry)
            for v in stride(from: 4, to: 192, by: 23) {
                for u in stride(from: 4, to: 256, by: 31) {
                    let depth = lidar.depth[v * 256 + u]
                    guard depth > 0.2, depth < 3 else { continue }
                    let world = lidar.cameraToWorld.apply(lidar.intrinsics.unproject(u: Float(u), v: Float(v), depth: depth))
                    let projected = try #require(refined.intrinsics.project(refined.cameraToWorld.inverse.apply(world)))
                    // The LiDAR pixel centre lands on a refined pixel centre's grid position, not between.
                    let expected = SIMD2<Float>((Float(u) + 0.5) * 336 / 256 - 0.5, (Float(v) + 0.5) * 252 / 192 - 0.5)
                    #expect(abs(projected.pixel.x - expected.x) < 0.01 && abs(projected.pixel.y - expected.y) < 0.01)
                    #expect(abs(projected.depth - depth) < 0.0006)
                    checked += 1
                }
            }
        }
        #expect(checked > 50)
    }

    @Test func intrinsicsScaledWithoutThePixelCentreShiftAreRejected() throws {
        let synthetic = try SyntheticRefinedCapture { scaled in
            let s = Float(336) / 1920
            let color = CameraIntrinsics.wideColor
            return [scaled.fx, scaled.fy, color.cx * s, color.cy * s]
        }
        let set = try RefinedDepthSet(directory: synthetic.refined)
        #expect(throws: RefinedDepthSet.ReadError.intrinsicsMismatch("images/kf-000001.jpg")) {
            try set.validate(against: synthetic.reader)
        }
    }

    @Test func aManifestAsRefinePyWritesItDecodes() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("refined-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let json = """
        {"format": "lidarka-refined-depth", "formatVersion": 1, "width": 1008, "height": 756, "orientation": "sensor",
         "units": "millimetres", "model": {"name": "vits", "repo": "depth-anything/prompt-depth-anything-vits",
         "revision": "bdc8715134ff95362ffd0402748c6f08071bc1e4", "sha256": "51b9", "upstream": "x", "upstreamCommit": "9161547",
         "device": "cpu", "threads": 6, "inputOrientation": "sensor"},
         "capture": {"imageWidth": 1920, "imageHeight": 1440, "depthWidth": 256, "depthHeight": 192},
         "frames": [{"index": 1, "keyframe": "images/kf-000001.jpg", "depthFile": "depth/kf-000001.bin",
           "pose": [1,0,0,0, 0,1,0,0, 0,0,1,0, 0.1,0.2,0.3,1], "intrinsics": [718.6, 718.6, 506.4, 377.8],
           "turns": 0, "seconds": 2.35, "agreement": {"highPixels": 40000, "weakShare": 0.05,
           "medianAbsCm": 1.4, "p90AbsCm": 2.3, "medianSignedCm": 1.39}}]}
        """
        try Data(json.utf8).write(to: folder.appendingPathComponent(RefinedDepthManifest.fileName))
        let set = try RefinedDepthSet(directory: folder)
        #expect(set.manifest.width == 1008 && set.manifest.height == 756)
        #expect(set.manifest.model?.revision == "bdc8715134ff95362ffd0402748c6f08071bc1e4")
        #expect(set.frames.first?.agreement?.medianSignedCm == 1.39)
        #expect(abs(RefinedAlignment.offset.offset(for: set.frames[0]) - 0.0139) < 1e-6)
        #expect(RefinedAlignment.none.offset(for: set.frames[0]) == 0)
        // The record itself is missing: reading its depth fails, not crashes.
        #expect(throws: RefinedDepthSet.ReadError.shortRecord("depth/kf-000001.bin")) { try set.depthFrame(set.frames[0]) }
    }

    @Test func unsafeOrForeignManifestsAreRejected() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("refined-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #expect(throws: RefinedDepthSet.ReadError.missingManifest) { try RefinedDepthSet(directory: folder) }
        var manifest = RefinedDepthManifest(width: 8, height: 6, frames: [
            .init(index: 1, keyframe: "images/kf-000001.jpg", depthFile: "../escape.bin", pose: RigidTransform.identity.columnMajor, intrinsics: [5, 5, 3.5, 2.5]),
        ])
        try JSONEncoder().encode(manifest).write(to: folder.appendingPathComponent(RefinedDepthManifest.fileName))
        #expect(throws: RefinedDepthSet.ReadError.unsafePath("../escape.bin")) { try RefinedDepthSet(directory: folder) }
        manifest.frames = []
        manifest.orientation = "upright"
        try JSONEncoder().encode(manifest).write(to: folder.appendingPathComponent(RefinedDepthManifest.fileName))
        #expect(throws: RefinedDepthSet.ReadError.notSensorOrientation("upright")) { try RefinedDepthSet(directory: folder) }
    }

    @Test func fillKeepsOnlyThePixelsTheLidarLeftWeak() throws {
        let synthetic = try SyntheticRefinedCapture()
        let set = try RefinedDepthSet(directory: synthetic.refined)
        let entry = set.frames[0]
        var frame = try set.depthFrame(entry)
        // The left half of the LiDAR was weak there.
        for v in 0..<frame.height { for u in 0..<(frame.width / 2) { frame.confidence![v * frame.width + u] = DepthFrame.Confidence.low } }
        try LidarCaptureFormat.encodeDepth(frame).write(to: synthetic.refined.appendingPathComponent(entry.depthFile))
        let fill = try set.depthFrame(entry, onlyWeak: true)
        for v in stride(from: 0, to: frame.height, by: 7) {
            for u in stride(from: 0, to: frame.width, by: 5) {
                let i = v * frame.width + u
                #expect(fill.depth[i] == (u < frame.width / 2 ? frame.depth[i] : 0))
            }
        }
    }

    @Test func theOffsetAlignmentMovesRefinedDepthTowardTheCamera() throws {
        let synthetic = try SyntheticRefinedCapture()
        let set = try RefinedDepthSet(directory: synthetic.refined)
        let entry = set.frames[0]
        let plain = try set.depthFrame(entry)
        let aligned = try set.depthFrame(entry, offset: RefinedAlignment.offset.offset(for: entry))
        for i in stride(from: 0, to: plain.depth.count, by: 101) where plain.depth[i] > 0.1 {
            #expect(abs(plain.depth[i] - aligned.depth[i] - 0.02) < 1e-5)
        }
    }
}

@Suite("S-AI-1 evaluation: fusion and metrics")
struct EvaluationTests {
    /// Without a weight the evaluation volume is FusionCore's reference, voxel for voxel.
    @Test func theEvalVolumeMatchesTheReference() throws {
        let parameters = FusionParameters(voxelSize: 0.02)
        let reference = TSDFVolume(parameters: parameters)
        let volume = EvalVolume(parameters: parameters)
        for pose in SyntheticScene.orbit(target: SIMD3(0, 1, 0), radius: 0.8, height: 0.3, count: 4) {
            var frame = SyntheticRefinedCapture.scene.depthFrame(intrinsics: .lidarDepth, cameraToWorld: pose, noise: 0.003)
            for i in stride(from: 0, to: frame.depth.count, by: 5) { frame.confidence![i] = DepthFrame.Confidence.medium }
            reference.integrate(frame)
            volume.integrate(frame)
        }
        #expect(volume.blocks.coordinates == reference.blocks.coordinates)
        #expect(volume.voxels == reference.voxels)
    }

    @Test func aWeightScalesEveryUpdate() throws {
        let parameters = FusionParameters(voxelSize: 0.02)
        let frame = SyntheticRefinedCapture.scene.depthFrame(intrinsics: .lidarDepth, cameraToWorld: .lookAt(eye: SIMD3(0, 1.4, 0.8), target: SIMD3(0, 1, 0)))
        let full = EvalVolume(parameters: parameters), quarter = EvalVolume(parameters: parameters)
        full.integrate(frame)
        quarter.integrate(frame, weight: 0.25)
        #expect(full.voxels.count == quarter.voxels.count)
        for (a, b) in zip(full.voxels, quarter.voxels) {
            #expect(abs(b.weight - a.weight * 0.25) < 1e-6)
            if a.weight > 0 { #expect(abs(a.tsdf - b.tsdf) < 1e-6) }
        }
    }

    /// Refined keyframes alone rebuild the synthetic surface as closely as the LiDAR frames do.
    @Test func refinedKeyframesFuseOntoTheTrueSurface() throws {
        let synthetic = try SyntheticRefinedCapture(frames: 12)
        let evaluation = try Evaluation(capture: synthetic.capture, refined: synthetic.refined)
        for mode in FusionMode.allCases {
            let result = try evaluation.fuse(EvaluationRun(mode: mode, alignment: .none, voxelSize: 0.01, weight: 1))
            let mesh = try #require(result.mesh)
            #expect(mesh.triangleCount > 1000, "\(mode)")
            let errors = mesh.positions.map { abs(SyntheticRefinedCapture.scene.signedDistance($0)) }.sorted()
            #expect(errors[errors.count * 95 / 100] < 0.005, "\(mode): 95th percentile \(errors[errors.count * 95 / 100])")
        }
    }

    @Test func aRenderedQuadHasItsDepthAndHolesAreCounted() throws {
        // A 1 m square 1.5 m in front of the camera, facing it.
        let quad = try TriangleMesh(
            positions: [SIMD3(-0.5, -0.5, -1.5), SIMD3(0.5, -0.5, -1.5), SIMD3(0.5, 0.5, -1.5), SIMD3(-0.5, 0.5, -1.5)],
            indices: [0, 1, 2, 0, 2, 3])
        let view = MeshRenderer.render(quad, cameraToWorld: .identity, intrinsics: .lidarDepth)
        #expect(abs(view.depth[96 * 256 + 128] - 1.5) < 1e-5)
        #expect(view.shade[96 * 256 + 128] > 0.9)
        #expect(view.depth[0] == 0)  // outside the square's footprint at the corner
        var lidar = DepthFrame(intrinsics: .lidarDepth, cameraToWorld: .identity, depth: view.depth.map { $0 > 0 ? $0 : 2 })
        lidar.depth[96 * 256 + 128] = 1.6
        let agreement = ViewAgreement.measure(view, lidar: lidar)
        #expect(agreement.measured == 256 * 192)
        #expect(agreement.missed == view.depth.filter { $0 == 0 }.count)
        #expect(agreement.phantom == 1)

        let stats = SurfaceStats(quad)
        #expect(stats.boundaryEdges == 4)
        #expect(abs(stats.boundaryLength - 4) < 1e-5)
        #expect(abs(stats.area - 1) < 1e-5)
    }

    @Test func aPlaneFitRecoversATiltedPlane() throws {
        var random = SplitMix64(seed: 7)
        let normal = vnormalize(SIMD3<Float>(0.2, 1, -0.3))
        let axes = ReferencePlane(normal: normal, offset: 0, cellSize: 0.05).axes
        let points = (0..<2000).map { _ -> SIMD3<Float> in
            let a = Float(random.next() % 1000) / 1000, b = Float(random.next() % 1000) / 1000
            return axes.0 * a + axes.1 * b + normal * (0.5 + 0.002 * random.gaussian())
        }
        let fit = try #require(PlaneMetrics.fitPlane(points))
        #expect(abs(abs(vdot(fit.normal, normal)) - 1) < 1e-3)
        #expect(abs(vdot(normal, fit.centroid) - 0.5) < 1e-3)
    }
}
