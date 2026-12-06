// lidarka-cleanup's space modes: spike S-AI-3's room cleanup (`SpaceCleanup`) on the CPU, timed
// (docs/spikes/s-ai-3-space-cleanup.md, docs/dev/diagnostics.md):
//
//   lidarka-cleanup --lab-run <capture>/ai-lab/<run>-space [<capture-folder>] [--out-dir <dir>] [--no-labels] [--no-depth]
//       [--tolerance <m>]
//   lidarka-cleanup --space <capture-folder> --mesh <in.ply> [--out <out.ply>] [--no-labels] [--no-depth]
//   lidarka-cleanup --space --synthetic [--no-labels] [--no-person] [--walk-away] [--no-masks] [--voxel 0.02]
//       [--triangles 60000] [--per-ring 32] [--mask-size 256x192] [--tolerance <m>] [--out <out.ply>]
//       [--lab-run-out <folder>]
//
// A space lab run (run.json says `"tool": "space"`: `--lab-run` picks this mode by itself): the cleanup
// runs again with the saved person masks, mesh and options, the capture's keyframes (poses,
// intrinsics, LiDAR) and its ARKit mesh (`lidar/scene-mesh.*`, if recorded); prints the device's text
// and the replay's, and writes cleaned.ply, removed.ply, filled.ply and labels.ply (a point per
// triangle coloured by its ARKit class) into `--out-dir` (default `<run>/replay`).
//
// A capture and a mesh in its world axes (PLY): no person masks (Vision is not on Linux), so only
// the LiDAR's see-through votes, the planes, holes and floaters.
//
// Synthetic: `SyntheticRoom` (a 3.6 × 3 m room, 2.5 m high, with a doorway, a window, furniture, a
// skirting board, a frame, three holes and a person) scanned like a phone would, the person's
// perfect masks, ARKit's mesh as it would be; prints the report and the ground truth: what went per
// part, the walls' RMS to their true planes before and after, which holes were filled.
import Foundation
import FusionCore
import MeshCore

enum SpaceCommand {
    static let usage = """
    usage: lidarka-cleanup --lab-run <space-run-folder> [<capture-folder>] [--out-dir <dir>] [--no-labels] [--no-depth] [--tolerance <m>]
           lidarka-cleanup --space <capture-folder> --mesh <in.ply> [--out <out.ply>] [--no-labels] [--no-depth]
           lidarka-cleanup --space --synthetic [--no-labels] [--no-person] [--walk-away] [--no-masks] [--voxel <m>]
             [--triangles <n>] [--per-ring <n>] [--mask-size <W>x<H>] [--tolerance <m>] [--out <out.ply>] [--lab-run-out <folder>]
    """

    /// Whether these arguments are a space mode: `--space`, or `--lab-run` of a space run.
    static func handles(_ arguments: [String]) -> Bool {
        if arguments.contains("--space") { return true }
        if let index = arguments.firstIndex(of: "--lab-run"), index + 1 < arguments.count {
            return SpaceCleanupLabRun.isSpaceRun(URL(fileURLWithPath: arguments[index + 1]))
        }
        return false
    }

    static func fail(_ message: String, code: Int32) -> Never {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        exit(code)
    }

    struct Arguments {
        var folder: String?
        var meshPath: String?
        var outPath: String?
        var outDirectory: String?
        var labRun: String?
        var labRunOut: String?
        var synthetic = false
        var labels = true
        var depth = true
        var person = true
        var walkAway = false
        var masks = true
        var voxel: Float = 0.02
        var triangles = 60_000
        var perRing = 32
        var maskSize = (width: 256, height: 192)
        var tolerance: Float?
    }

    static func parse(_ list: [String]) -> Arguments {
        var arguments = list
        var parsed = Arguments()
        while !arguments.isEmpty {
            let argument = arguments.removeFirst()
            func value() -> String {
                guard let next = arguments.first else { fail(usage, code: 2) }
                arguments.removeFirst()
                return next
            }
            switch argument {
            case "--space": break
            case "--synthetic": parsed.synthetic = true
            case "--mesh": parsed.meshPath = value()
            case "--out": parsed.outPath = value()
            case "--out-dir": parsed.outDirectory = value()
            case "--lab-run": parsed.labRun = value()
            case "--lab-run-out": parsed.labRunOut = value()
            case "--no-labels": parsed.labels = false
            case "--no-depth": parsed.depth = false
            case "--no-person": parsed.person = false
            case "--walk-away": parsed.walkAway = true
            case "--no-masks": parsed.masks = false
            case "--voxel":
                guard let v = Float(value()), (0.004...0.05).contains(v) else { fail(usage, code: 2) }
                parsed.voxel = v
            case "--triangles":
                guard let v = Int(value()), v >= 1000 else { fail(usage, code: 2) }
                parsed.triangles = v
            case "--per-ring":
                guard let v = Int(value()), (2...200).contains(v) else { fail(usage, code: 2) }
                parsed.perRing = v
            case "--tolerance":
                guard let v = Float(value()), (0.001...0.05).contains(v) else { fail(usage, code: 2) }
                parsed.tolerance = v
            case "--mask-size":
                let sides = value().lowercased().split(separator: "x").compactMap { Int($0) }
                guard sides.count == 2, sides.allSatisfy({ (16...4096).contains($0) }) else { fail(usage, code: 2) }
                parsed.maskSize = (sides[0], sides[1])
            case "-h", "--help":
                print(usage)
                exit(0)
            default:
                guard parsed.folder == nil, !argument.hasPrefix("-") else { fail(usage, code: 2) }
                parsed.folder = argument
            }
        }
        return parsed
    }

    static func run(_ list: [String]) -> Never {
        let arguments = parse(list)
        if let labRun = arguments.labRun { replay(labRun, arguments: arguments) }
        if arguments.synthetic { synthetic(arguments) }
        capture(arguments)
    }

    // MARK: - Output

    static func write(_ mesh: TriangleMesh, to path: String, what: String) {
        let ply = PLYWriter.binary(mesh, comments: ["lidarka-cleanup space" + what, "units metres, ARKit world axes (Y up)"])
        do {
            try ply.write(to: URL(fileURLWithPath: path))
            print("wrote \(path) (\(mesh.triangleCount) triangles)")
        } catch {
            fail("lidarka-cleanup: cannot write \(path): \(error)", code: 1)
        }
    }

    /// The triangles of `mesh` where `pick` is true.
    static func subset(_ mesh: TriangleMesh, _ pick: (Int) -> Bool) -> TriangleMesh {
        var indices: [UInt32] = []
        for t in 0..<mesh.triangleCount where pick(t) { indices.append(contentsOf: mesh.indices[(t * 3)..<(t * 3 + 3)]) }
        return ((try? TriangleMesh(positions: mesh.positions, indices: indices, normals: mesh.normals)) ?? mesh).compacted()
    }

    static let classColours: [SurfaceClass: SIMD3<UInt8>] = [
        .none: SIMD3(128, 128, 128), .wall: SIMD3(230, 200, 120), .floor: SIMD3(120, 80, 40), .ceiling: SIMD3(240, 240, 240),
        .table: SIMD3(200, 60, 60), .seat: SIMD3(60, 120, 200), .window: SIMD3(80, 220, 230), .door: SIMD3(150, 90, 200),
    ]

    /// The files a run leaves: the cleaned mesh, what went, the fills, the labels as coloured points.
    static func writeOutputs(_ result: SpaceCleanup.Result, input: TriangleMesh, to directory: URL) {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            fail("lidarka-cleanup: cannot create \(directory.path): \(error)", code: 1)
        }
        write(result.mesh, to: directory.appendingPathComponent("cleaned.ply").path, what: " cleaned")
        write(subset(input) { !result.keep[$0] }, to: directory.appendingPathComponent("removed.ply").path, what: " removed")
        let fillStart = result.mesh.triangleCount - result.addedTriangles
        write(subset(result.mesh) { $0 >= fillStart }, to: directory.appendingPathComponent("filled.ply").path, what: " filled")
        guard !result.labels.isEmpty else { return }
        var points: [SIMD3<Float>] = [], colours: [SIMD3<UInt8>] = []
        for t in 0..<input.triangleCount {
            let (a, b, c) = input.triangle(t)
            points.append((a + b + c) / 3)
            colours.append(result.labels[t].flatMap { classColours[$0] } ?? SIMD3(0, 0, 0))
        }
        if let cloud = try? PointCloud(positions: points, colors: colours) {
            let path = directory.appendingPathComponent("labels.ply").path
            do {
                try PLYWriter.binary(cloud, comments: ["lidarka-cleanup space labels: a point per triangle, black unlabelled"])
                    .write(to: URL(fileURLWithPath: path))
                print("wrote \(path) (\(points.count) points)")
            } catch {
                fail("lidarka-cleanup: cannot write \(path): \(error)", code: 1)
            }
        }
    }

    static func readSceneMesh(_ capture: URL) -> ClassifiedSceneMesh? {
        do {
            return try SceneMeshFormat.read(captureDirectory: capture)
        } catch {
            print("the capture's ARKit mesh is unreadable (\(error)): running without labels")
            return nil
        }
    }

    // MARK: - A lab run

    static func replay(_ path: String, arguments: Arguments) -> Never {
        let runURL = URL(fileURLWithPath: path).standardizedFileURL
        let captureURL = arguments.folder.map { URL(fileURLWithPath: $0) } ?? runURL.deletingLastPathComponent().deletingLastPathComponent()
        let loaded: SpaceCleanupLabRun.Loaded
        let views: [ObjectCleanupView]
        do {
            loaded = try SpaceCleanupLabRun.read(runURL)
            let reader = try LidarCaptureReader(captureDirectory: captureURL)
            views = try SpaceCleanupLabRun.views(of: loaded, capture: reader, depth: arguments.depth)
        } catch {
            fail("lidarka-cleanup: cannot read the space lab run \(runURL.path) with the capture \(captureURL.path): \(error)", code: 1)
        }
        let run = loaded.run
        var options = run.cleanup
        if !arguments.labels { options.useLabels = false }
        if let tolerance = arguments.tolerance { options.snapTolerance = tolerance }
        let sceneMesh = options.useLabels ? readSceneMesh(captureURL) : nil
        let result = SpaceCleanup.clean(loaded.mesh, views: views, sceneMesh: sceneMesh, options: options)
        print("""
        lidarka-cleanup: AI space lab run \(runURL.lastPathComponent) (format \(run.format)), made \(run.created)
          device \(run.build.device), iOS \(run.build.system), app \(run.build.version) (\(run.build.build)), commit \(run.build.commit)
          model \(run.model.path) (\(run.model.pipeline)): \(run.model.triangles) triangles; \(views.count) of \(run.keyframes) keyframes, person masks \(run.masks.width)×\(run.masks.height) (\(run.vision.request)); ARKit mesh \(run.labels.sceneMesh ? "\(run.labels.anchors) anchors, \(run.labels.faces) faces" : "none"), labels \(run.labels.source)
        on the device:
        \(run.lines.map { "  " + $0 }.joined(separator: "\n"))
        replay (LiDAR \(arguments.depth ? "on" : "off"), labels \(sceneMesh != nil ? "on" : "off")):
        \(result.report.summaryLines.map { "  " + $0 }.joined(separator: "\n"))
        """)
        if let device = run.report.value {
            let same = device.keptTriangles == result.report.keptTriangles && device.addedTriangles == result.report.addedTriangles
                && device.snappedVertices == result.report.snappedVertices && device.outcome == result.report.outcome
            print("  the device had: kept \(device.keptTriangles), filled +\(device.addedTriangles), flattened \(device.snappedVertices), outcome \(device.outcome.rawValue): \(same ? "the same" : "DIFFERENT")")
        }
        print("per keyframe (index keyframe: person pixels):")
        for view in run.views {
            print("  \(view.index) \(view.keyframe): \(view.people ? "\(view.personPixels) person px" : "no segmentation")")
        }
        writeOutputs(result, input: loaded.mesh, to: URL(fileURLWithPath: arguments.outDirectory ?? runURL.appendingPathComponent("replay").path))
        exit(0)
    }

    // MARK: - A capture

    static func capture(_ arguments: Arguments) -> Never {
        guard let folder = arguments.folder, let meshPath = arguments.meshPath else { fail(usage, code: 2) }
        let captureURL = URL(fileURLWithPath: folder)
        let reader: LidarCaptureReader
        do {
            reader = try LidarCaptureReader(captureDirectory: captureURL)
        } catch {
            fail("lidarka-cleanup: cannot read the capture: \(error)", code: 1)
        }
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: meshPath)), case .mesh(let mesh) = try? PLYReader.read(data) else {
            fail("lidarka-cleanup: cannot read the mesh \(meshPath)", code: 1)
        }
        let keyframes = (try? reader.textureKeyframes()) ?? []
        let empty = ObjectMask(width: 4, height: 3, instances: [UInt8](repeating: 0, count: 12))!
        let views = keyframes.map { keyframe, _ in
            ObjectCleanupView(cameraToWorld: keyframe.cameraToWorld, intrinsics: keyframe.intrinsics, mask: empty, depth: arguments.depth ? keyframe.depth : nil)
        }
        var options = SpaceCleanup.Options()
        options.voxelSize = reader.info.voxelSize
        options.useLabels = arguments.labels
        if let tolerance = arguments.tolerance { options.snapTolerance = tolerance }
        let sceneMesh = arguments.labels ? readSceneMesh(captureURL) : nil
        let result = SpaceCleanup.clean(mesh, views: views, sceneMesh: sceneMesh, options: options)
        print("""
        lidarka-cleanup --space: \(mesh.triangleCount) triangles, \(views.count) keyframes (no person masks), LiDAR \(arguments.depth ? "on" : "off"), voxel \(reader.info.voxelSize) m
        \(result.report.summaryLines.map { "  " + $0 }.joined(separator: "\n"))
        """)
        if let out = arguments.outPath { write(result.mesh, to: out, what: " cleaned") }
        exit(0)
    }

    // MARK: - Synthetic

    static func synthetic(_ arguments: Arguments) -> Never {
        var started = Date()
        let room = SyntheticRoom(SyntheticRoom.Options(person: arguments.person))
        let poses = SyntheticRoom.walk(count: arguments.perRing)
        // Walking away: the person is there for the first ring only.
        let present: (Int) -> Bool = { index in !arguments.walkAway || index < arguments.perRing }
        let scan = room.scan(poses: poses, voxelSize: arguments.voxel, triangles: arguments.triangles, personPresent: present)
        print("synthetic room\(arguments.person ? (arguments.walkAway ? " (the person walks away after the first ring)" : " (the person stands still)") : " (empty)"): \(poses.count) keyframes, fused at \(arguments.voxel) m → \(scan.mesh.triangleCount) triangles with \(scan.mesh.triangleCount - scan.floaterStart) of debris (\(String(format: "%.1f s", Date().timeIntervalSince(started))))")
        started = Date()
        let maskCamera = CameraIntrinsics.wideColor.scaled(toWidth: arguments.maskSize.width, height: arguments.maskSize.height)
        let views = poses.enumerated().map { index, pose in
            let mask = arguments.masks
                ? room.personMask(intrinsics: maskCamera, cameraToWorld: pose, person: scan.personPresent[index])
                : ObjectMask(width: maskCamera.width, height: maskCamera.height, instances: [UInt8](repeating: 0, count: maskCamera.width * maskCamera.height))!
            return ObjectCleanupView(cameraToWorld: pose, intrinsics: .wideColor, mask: mask, depth: scan.depth[index])
        }
        let sceneMesh = arguments.labels ? room.classifiedMesh(person: arguments.person && !arguments.walkAway) : nil
        print("  \(arguments.masks ? "perfect person masks" : "no person masks") \(arguments.maskSize.width)×\(arguments.maskSize.height), ARKit mesh \(sceneMesh.map { "\($0.anchors.count) anchors, \($0.faceCount) faces" } ?? "none") (\(String(format: "%.1f s", Date().timeIntervalSince(started))))")
        var options = SpaceCleanup.Options()
        options.voxelSize = arguments.voxel
        options.useLabels = arguments.labels
        if let tolerance = arguments.tolerance { options.snapTolerance = tolerance }
        let result = SpaceCleanup.clean(scan.mesh, views: views, sceneMesh: sceneMesh, options: options)
        print(result.report.summaryLines.map { "  " + $0 }.joined(separator: "\n"))
        for line in SpaceCleanupTruth.measure(room: room, scan: scan, result: result).lines { print("  truth: " + line) }
        if let out = arguments.outPath { write(result.mesh, to: out, what: " cleaned") }

        if let labRunOut = arguments.labRunOut {
            let capture = URL(fileURLWithPath: labRunOut).appendingPathComponent("capture", isDirectory: true)
            do {
                try room.writeCapture(scan, sceneMesh: sceneMesh, to: capture)
                let reader = try LidarCaptureReader(captureDirectory: capture)
                let keyframes = try reader.textureKeyframes()
                let stored = zip(keyframes, views).map { entry, view in
                    ObjectCleanupView(cameraToWorld: entry.keyframe.cameraToWorld, intrinsics: entry.keyframe.intrinsics, mask: view.mask, depth: entry.keyframe.depth)
                }
                let stores = sceneMesh != nil ? (try SceneMeshFormat.read(captureDirectory: capture)) : nil
                let labResult = SpaceCleanup.clean(scan.mesh, views: stored, sceneMesh: stores, options: options)
                let runViews = zip(keyframes, stored).enumerated().map { index, pair in
                    SpaceCleanupLabRun.View(
                        index: index, keyframe: "images/" + pair.0.image.lastPathComponent,
                        orientation: KeyframeOrientation.thumbnail(poses: poses, index: index).rawValue,
                        people: pair.1.mask.people != nil, personPixels: pair.1.mask.people?.filter { $0 >= 128 }.count ?? 0)
                }
                let now = Date()
                let run = SpaceCleanupLabRun(
                    created: now, build: .init(version: "synthetic", build: "0", commit: "unknown", device: "linux", system: "—"),
                    model: .init(path: "synthetic", pipeline: "lidar-tsdf-1", triangles: scan.mesh.triangleCount, vertices: scan.mesh.vertexCount, readSeconds: 0),
                    cleanup: options, labels: .init(source: labResult.report.labelSource, sceneMesh: stores, readSeconds: 0),
                    vision: .init(request: "perfect masks", keyframesWithPeople: runViews.filter { $0.personPixels > 0 }.count, failedKeyframes: 0, decodeSeconds: 0, peopleSeconds: 0),
                    maskWidth: arguments.maskSize.width, maskHeight: arguments.maskSize.height, keyframes: keyframes.count,
                    depthAgreement: ObjectCleanup.depthAgreement(scan.mesh, views: stored), cleanupSeconds: labResult.report.totalSeconds,
                    totalSeconds: labResult.report.totalSeconds, report: labResult.report, views: runViews, lines: labResult.report.summaryLines, saved: nil)
                let written = try SpaceCleanupLabRun.write(run, masks: stored.map(\.mask), mesh: scan.mesh, captureDirectory: capture, date: now)
                print("wrote a synthetic capture and its space lab run: \(written.path)")
            } catch {
                fail("lidarka-cleanup: cannot write the synthetic space lab run: \(error)", code: 1)
            }
        }
        exit(0)
    }
}
